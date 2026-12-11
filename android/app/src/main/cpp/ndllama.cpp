#include <jni.h>
#include <string>
#include <vector>
#include <mutex>
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <sys/stat.h>
#include <android/log.h>
#include "llama.h"

#define ND_LOGI(...) __android_log_print(ANDROID_LOG_INFO, "ND_PERF", __VA_ARGS__)

static llama_model *g_model = nullptr;
static llama_context *g_context = nullptr;
static std::string g_loaded_model_path;
static std::mutex g_model_mutex;
static std::vector<llama_token> g_cached_tokens;
static int g_prompt_batch_size = 512;
static std::string g_last_perf_stats = "Performance data not available yet.";

static size_t complete_utf8_prefix(const std::string &text) {
    size_t i = 0;
    size_t complete = 0;
    while (i < text.size()) {
        unsigned char c = (unsigned char) text[i];
        size_t width = 1;
        if ((c & 0xE0) == 0xC0) width = 2;
        else if ((c & 0xF0) == 0xE0) width = 3;
        else if ((c & 0xF8) == 0xF0) width = 4;
        if (i + width > text.size()) break;
        i += width;
        complete = i;
    }
    return complete;
}

extern "C"
JNIEXPORT jstring JNICALL
Java_com_portableai_portable_1ai_1flutter_NativeNdEngine_nativeGetModelArchitecture(
        JNIEnv *env, jobject /* thiz */) {
    std::lock_guard<std::mutex> lock(g_model_mutex);
    if (g_model == nullptr) return env->NewStringUTF("unknown");
    char architecture[128] = {};
    int length = llama_model_meta_val_str(g_model, "general.architecture",
            architecture, sizeof(architecture));
    if (length <= 0) return env->NewStringUTF("unknown");
    return env->NewStringUTF(architecture);
}

extern "C"
JNIEXPORT jstring JNICALL
Java_com_portableai_portable_1ai_1flutter_NativeNdEngine_nativeGetLastPerfStats(
        JNIEnv *env, jobject /* thiz */) {
    std::lock_guard<std::mutex> lock(g_model_mutex);
    return env->NewStringUTF(g_last_perf_stats.c_str());
}

extern "C"
JNIEXPORT jint JNICALL
Java_com_portableai_portable_1ai_1flutter_NativeNdEngine_nativeInitialize(
        JNIEnv* /* env */, jobject /* thiz */) {
    llama_backend_init();
    return 0;
}

extern "C"
JNIEXPORT jint JNICALL
Java_com_portableai_portable_1ai_1flutter_NativeNdEngine_nativeLoadModel(
        JNIEnv* env, jobject /* thiz */, jstring modelPath) {
    if (modelPath == nullptr) return -1;
    const char *pathChars = env->GetStringUTFChars(modelPath, nullptr);
    if (pathChars == nullptr) return -2;
    std::string path(pathChars);
    env->ReleaseStringUTFChars(modelPath, pathChars);

    std::lock_guard<std::mutex> lock(g_model_mutex);
    // Service and Flutter UI share the process-wide JNI model. If the service
    // restored this exact GGUF on boot, the UI should reuse it, not reload it.
    if (g_model != nullptr && g_context != nullptr && g_loaded_model_path == path) {
        ND_LOGI("Model already resident; reusing loaded weights");
        return 0;
    }
    if (g_context != nullptr) { llama_free(g_context); g_context = nullptr; }
    if (g_model != nullptr) { llama_model_free(g_model); g_model = nullptr; }
    g_cached_tokens.clear();
    g_loaded_model_path.clear();

    struct stat modelInfo {};
    const bool largeModel = stat(path.c_str(), &modelInfo) == 0 && modelInfo.st_size >= (off_t)(850LL * 1024LL * 1024LL);

    llama_model_params modelParams = llama_model_default_params();
    // Use llama.cpp's non-mapped load mode (replaces the removed use_mmap flag).
    modelParams.load_mode = LLAMA_LOAD_MODE_NONE;
    const auto modelLoadStart = std::chrono::steady_clock::now();
    g_model = llama_model_load_from_file(path.c_str(), modelParams);
    const double modelLoadMs = std::chrono::duration<double, std::milli>(
            std::chrono::steady_clock::now() - modelLoadStart).count();
    ND_LOGI("Saved model file load: elapsed_ms=%.1f", modelLoadMs);
    if (g_model == nullptr) return -3;

    llama_context_params contextParams = llama_context_default_params();
    // Phone-safe context and batch profiles. The 0.5B model's previous 5120-token
    // context and 768-token prompt batch reserved more working memory than this
    // 3-GB-class target needs. Current measured prompts are under 800 tokens, so
    // 2048 context keeps useful headroom while reducing KV and batch pressure.
    // Keep CPU thread counts unchanged for this controlled memory/batch test.
    contextParams.n_ctx = 2048;
    contextParams.n_batch = largeModel ? 128 : 256;
    contextParams.n_threads = largeModel ? 2 : 4;
    contextParams.n_threads_batch = largeModel ? 2 : 3;
    g_prompt_batch_size = largeModel ? 128 : 256;
    ND_LOGI("Model profile: size_mb=%lld large_model=%s context=%u batch=%u threads=%u",
            (long long)(modelInfo.st_size / (1024 * 1024)), largeModel ? "yes" : "no",
            contextParams.n_ctx, contextParams.n_batch, contextParams.n_threads);
    const auto contextStart = std::chrono::steady_clock::now();
    g_context = llama_init_from_model(g_model, contextParams);
    const double contextMs = std::chrono::duration<double, std::milli>(
            std::chrono::steady_clock::now() - contextStart).count();
    ND_LOGI("Context initialization: elapsed_ms=%.1f", contextMs);
    if (g_context == nullptr) {
        llama_model_free(g_model);
        g_model = nullptr;
        return -4;
    }

    // Warm the model weights before the first real chat request. On phones,
    // the first inference can be much slower because mapped model pages are cold.
    // This short private prompt touches every transformer layer, then clears KV state.
    const auto warmupStart = std::chrono::steady_clock::now();
    const char *warmupPrompt = "Hello, I am ND. Ready to help.";
    const llama_vocab *warmupVocab = llama_model_get_vocab(g_model);
    std::vector<llama_token> warmupTokens(64);
    int32_t warmupCount = llama_tokenize(warmupVocab, warmupPrompt,
            (int32_t) std::strlen(warmupPrompt), warmupTokens.data(),
            (int32_t) warmupTokens.size(), true, true);
    bool warmupOk = warmupCount > 0;
    if (warmupOk) {
        warmupTokens.resize((size_t) warmupCount);
        llama_batch warmupBatch = llama_batch_get_one(
                warmupTokens.data(), (int32_t) warmupTokens.size());
        warmupOk = llama_decode(g_context, warmupBatch) == 0;
    }
    llama_memory_clear(llama_get_memory(g_context), true);
    g_cached_tokens.clear();
    const double warmupMs = std::chrono::duration<double, std::milli>(
            std::chrono::steady_clock::now() - warmupStart).count();
    ND_LOGI("Model warmup: ok=%s tokens=%d elapsed_ms=%.1f",
            warmupOk ? "yes" : "no", warmupOk ? warmupCount : 0, warmupMs);
    g_loaded_model_path = path;
    return 0;
}

extern "C"
JNIEXPORT jint JNICALL
Java_com_portableai_portable_1ai_1flutter_NativeNdEngine_nativePrimePrompt(
        JNIEnv *env, jobject /* thiz */, jstring promptText) {
    if (promptText == nullptr) return -1;
    const char *promptChars = env->GetStringUTFChars(promptText, nullptr);
    if (promptChars == nullptr) return -2;
    std::string prompt(promptChars);
    env->ReleaseStringUTFChars(promptText, promptChars);

    std::lock_guard<std::mutex> lock(g_model_mutex);
    if (g_model == nullptr || g_context == nullptr) return -3;

    const llama_vocab *vocab = llama_model_get_vocab(g_model);
    std::vector<llama_token> tokens(prompt.size() + 64);
    int32_t tokenCount = llama_tokenize(vocab, prompt.c_str(),
            (int32_t) prompt.size(), tokens.data(), (int32_t) tokens.size(), true, true);
    if (tokenCount < 0) {
        tokens.resize((size_t)(-tokenCount));
        tokenCount = llama_tokenize(vocab, prompt.c_str(), (int32_t) prompt.size(),
                tokens.data(), (int32_t) tokens.size(), true, true);
    }
    if (tokenCount <= 0) return -4;
    tokens.resize((size_t) tokenCount);

    const int maxContext = (int) llama_n_ctx(g_context);
    if ((int) tokens.size() >= maxContext - 192) return -5;

    llama_memory_clear(llama_get_memory(g_context), true);
    g_cached_tokens.clear();
    const int batchSize = std::max(32, g_prompt_batch_size);
    for (size_t offset = 0; offset < tokens.size(); offset += (size_t) batchSize) {
        int count = (int) std::min((size_t) batchSize, tokens.size() - offset);
        llama_batch batch = llama_batch_get_one(tokens.data() + offset, count);
        if (llama_decode(g_context, batch) != 0) {
            llama_memory_clear(llama_get_memory(g_context), true);
            g_cached_tokens.clear();
            return -6;
        }
    }
    g_cached_tokens = tokens;
    ND_LOGI("Startup prompt primed: tokens=%d batch=%d", tokenCount, batchSize);
    return tokenCount;
}

extern "C"
JNIEXPORT jstring JNICALL
Java_com_portableai_portable_1ai_1flutter_NativeNdEngine_nativeGenerate(
        JNIEnv *env, jobject thiz, jstring promptText, jint requestedMaxNewTokens) {
    if (promptText == nullptr) return env->NewStringUTF("Please enter a message.");
    const char *promptChars = env->GetStringUTFChars(promptText, nullptr);
    if (promptChars == nullptr) return env->NewStringUTF("Could not read the message.");
    std::string prompt(promptChars);
    env->ReleaseStringUTFChars(promptText, promptChars);

    std::lock_guard<std::mutex> lock(g_model_mutex);
    if (g_model == nullptr || g_context == nullptr)
        return env->NewStringUTF("The AI model is not loaded.");

    using PerfClock = std::chrono::steady_clock;
    const auto requestStart = PerfClock::now();
    const llama_vocab *vocab = llama_model_get_vocab(g_model);
    std::vector<llama_token> tokens(prompt.size() + 64);
    int32_t tokenCount = llama_tokenize(vocab, prompt.c_str(),
            (int32_t) prompt.size(), tokens.data(), (int32_t) tokens.size(), true, true);
    if (tokenCount < 0) {
        tokens.resize((size_t)(-tokenCount));
        tokenCount = llama_tokenize(vocab, prompt.c_str(), (int32_t) prompt.size(),
                tokens.data(), (int32_t) tokens.size(), true, true);
    }
    if (tokenCount <= 0) return env->NewStringUTF("I could not process that message.");
    tokens.resize((size_t) tokenCount);
    const auto tokenizedAt = PerfClock::now();

    const int maxContext = (int) llama_n_ctx(g_context);
    if ((int)tokens.size() >= maxContext - 192) {
        tokens.erase(tokens.begin(), tokens.begin() + (tokens.size() - (size_t)(maxContext - 192)));
        g_cached_tokens.clear();
    }

    // Preserve the longest matching KV-cache prefix instead of clearing the entire
    // context whenever dynamic memory or conversation text changes near the end.
    size_t commonPrefix = 0;
    const size_t compareLimit = std::min(g_cached_tokens.size(), tokens.size());
    while (commonPrefix < compareLimit
            && g_cached_tokens[commonPrefix] == tokens[commonPrefix]) {
        ++commonPrefix;
    }

    const size_t previousCacheSize = g_cached_tokens.size();
    bool cacheTrimmed = true;
    if (commonPrefix < previousCacheSize) {
        if (commonPrefix == 0) {
            llama_memory_clear(llama_get_memory(g_context), true);
            g_cached_tokens.clear();
        } else {
            cacheTrimmed = llama_memory_seq_rm(llama_get_memory(g_context), 0,
                    (llama_pos) commonPrefix, -1);
            if (cacheTrimmed) {
                g_cached_tokens.resize(commonPrefix);
            } else {
                llama_memory_clear(llama_get_memory(g_context), true);
                g_cached_tokens.clear();
                commonPrefix = 0;
            }
        }
    }

    const size_t reusedTokenCount = commonPrefix;
    const char *cacheStatus = reusedTokenCount == 0 ? "MISS"
            : (reusedTokenCount == previousCacheSize ? "HIT" : "PARTIAL");
    ND_LOGI("KV cache: status=%s reused=%zu previous=%zu prompt=%zu trim_ok=%s",
            cacheStatus, reusedTokenCount, previousCacheSize, tokens.size(),
            cacheTrimmed ? "yes" : "no");
    const size_t promptStart = reusedTokenCount;
    const int batchSize = g_prompt_batch_size;
    for (size_t offset = promptStart; offset < tokens.size(); offset += batchSize) {
        int count = (int) std::min((size_t)batchSize, tokens.size() - offset);
        llama_batch batch = llama_batch_get_one(tokens.data() + offset, count);
        if (llama_decode(g_context, batch) != 0) {
            llama_memory_clear(llama_get_memory(g_context), true);
            g_cached_tokens.clear();
            return env->NewStringUTF("The model could not process the prompt. Try a shorter message.");
        }
    }
    const auto prefillDone = PerfClock::now();
    const double tokenizeMs = std::chrono::duration<double, std::milli>(tokenizedAt - requestStart).count();
    const double prefillMs = std::chrono::duration<double, std::milli>(prefillDone - tokenizedAt).count();
    g_cached_tokens = tokens;

    llama_sampler *sampler = llama_sampler_chain_init(llama_sampler_chain_default_params());
    llama_sampler_chain_add(sampler, llama_sampler_init_top_k(40));
    llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.80f, 1));
    llama_sampler_chain_add(sampler, llama_sampler_init_temp(0.70f));
    llama_sampler_chain_add(sampler, llama_sampler_init_dist(LLAMA_DEFAULT_SEED));

    std::string answer;
    size_t emittedBytes = 0;
    jclass activityClass = env->GetObjectClass(thiz);
    jmethodID onTokenMethod = activityClass == nullptr ? nullptr
            : env->GetMethodID(activityClass, "onNativeToken", "([B)V");
    if (env->ExceptionCheck()) {
        env->ExceptionClear();
        onTokenMethod = nullptr;
    }

    char piece[512];
    const int maxNewTokens = std::max(16, std::min((int) requestedMaxNewTokens, 96));
    int generatedTokens = 0;
    const auto generationStart = PerfClock::now();
    double firstTokenMs = -1.0;
    for (int i = 0; i < maxNewTokens; ++i) {
        llama_token token = llama_sampler_sample(sampler, g_context, -1);
        llama_sampler_accept(sampler, token);
        if (llama_vocab_is_eog(vocab, token)) break;
        ++generatedTokens;

        int pieceLength = llama_token_to_piece(vocab, token, piece,
                (int32_t)sizeof(piece), 0, true);
        if (pieceLength > 0) {
            std::string tokenPiece(piece, (size_t)pieceLength);
            // Stop on chat-template boundary tokens even if a model emits them
            // as ordinary pieces instead of the vocabulary's EOG token.
            if (tokenPiece.find("<|im_start|>") != std::string::npos
                    || tokenPiece.find("<|im_end|>") != std::string::npos
                    || tokenPiece.find("<|endoftext|>") != std::string::npos
                    || tokenPiece.find("<|user|>") != std::string::npos
                    || tokenPiece.find("<|assistant|>") != std::string::npos
                    || tokenPiece.find("<|system|>") != std::string::npos
                    || tokenPiece.find("<end_of_turn>") != std::string::npos
                    || tokenPiece.find("</s>") != std::string::npos) {
                break;
            }
            if (firstTokenMs < 0.0) firstTokenMs = std::chrono::duration<double, std::milli>(PerfClock::now() - generationStart).count();
            answer.append(piece, (size_t)pieceLength);
            size_t safeEnd = complete_utf8_prefix(answer);
            if (onTokenMethod != nullptr && safeEnd > emittedBytes) {
                jsize chunkLength = (jsize)(safeEnd - emittedBytes);
                jbyteArray chunk = env->NewByteArray(chunkLength);
                if (chunk != nullptr) {
                    env->SetByteArrayRegion(chunk, 0, chunkLength,
                            reinterpret_cast<const jbyte *>(answer.data() + emittedBytes));
                    env->CallVoidMethod(thiz, onTokenMethod, chunk);
                    env->DeleteLocalRef(chunk);
                    if (env->ExceptionCheck()) env->ExceptionClear();
                }
                emittedBytes = safeEnd;
            }
        }

        llama_batch next = llama_batch_get_one(&token, 1);
        if (llama_decode(g_context, next) != 0) break;
        g_cached_tokens.push_back(token);
    }
    llama_sampler_free(sampler);
    const auto requestDone = PerfClock::now();
    const double generationMs = std::chrono::duration<double, std::milli>(requestDone - generationStart).count();
    const double totalMs = std::chrono::duration<double, std::milli>(requestDone - requestStart).count();
    const double tokensPerSecond = generationMs > 0.0 ? generatedTokens * 1000.0 / generationMs : 0.0;
    char perfBuffer[512];
    std::snprintf(perfBuffer, sizeof(perfBuffer),
            "Prompt: %d tokens | Cache: %s (%zu reused) | Limit: %d tokens\nTokenise: %.0f ms | Prompt processing: %.0f ms\nFirst token: %.0f ms | Generation: %.0f ms\nSpeed: %.2f tokens/sec | Generated: %d tokens",
            tokenCount, cacheStatus, reusedTokenCount, maxNewTokens,
            tokenizeMs, prefillMs, firstTokenMs, generationMs, tokensPerSecond, generatedTokens);
    g_last_perf_stats = perfBuffer;
    ND_LOGI("prompt_tokens=%d cache=%s reused_tokens=%zu new_prompt_tokens=%zu tokenize_ms=%.1f prefill_ms=%.1f first_token_ms=%.1f generated_tokens=%d generation_ms=%.1f tok_s=%.2f total_ms=%.1f",
            tokenCount, cacheStatus, reusedTokenCount,
            tokens.size() - promptStart, tokenizeMs, prefillMs, firstTokenMs, generatedTokens,
            generationMs, tokensPerSecond, totalMs);
    if (answer.empty()) answer = "I couldn't produce a response. Please try again.";
    return env->NewStringUTF(answer.c_str());
}

extern "C"
JNIEXPORT void JNICALL
Java_com_portableai_portable_1ai_1flutter_NativeNdEngine_nativeUnloadModel(
        JNIEnv* /* env */, jobject /* thiz */) {
    std::lock_guard<std::mutex> lock(g_model_mutex);
    if (g_context != nullptr) { llama_free(g_context); g_context = nullptr; }
    if (g_model != nullptr) { llama_model_free(g_model); g_model = nullptr; }
    g_cached_tokens.clear();
    g_loaded_model_path.clear();
}
