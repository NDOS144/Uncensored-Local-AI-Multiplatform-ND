package com.portableai.portable_ai_flutter;

import android.util.Log;
import java.nio.charset.StandardCharsets;

/** Thin JNI facade over the original ND llama.cpp runtime. */
public final class NativeNdEngine {
    public interface TokenListener { void onToken(String text); }
    private TokenListener tokenListener;

    static { System.loadLibrary("ndllama"); }

    public void setTokenListener(TokenListener listener) { tokenListener = listener; }
    public int initialize() { return nativeInitialize(); }
    public int loadModel(String path) { return nativeLoadModel(path); }
    public String generate(String prompt, int maxTokens) { return nativeGenerate(prompt, maxTokens); }
    public int primePrompt(String prompt) { return nativePrimePrompt(prompt); }
    public String architecture() { return nativeGetModelArchitecture(); }
    public String performanceStats() { return nativeGetLastPerfStats(); }
    public void unload() { nativeUnloadModel(); }

    // JNI calls this on each newly decoded UTF-8 token piece.
    private int nativeTokenCount = 0;

    public void onNativeToken(byte[] utf8) {
        if (utf8 == null || utf8.length == 0) return;
        String text = new String(utf8, StandardCharsets.UTF_8);
        TokenListener listener = tokenListener;
        nativeTokenCount++;
        if (nativeTokenCount == 1 || nativeTokenCount % 25 == 0) {
            Log.i("ND_NATIVE_TOKEN", "JNI token callback count=" + nativeTokenCount
                    + " bytes=" + utf8.length + " listenerAttached=" + (listener != null));
        }
        if (listener != null) listener.onToken(text);
        else Log.w("ND_NATIVE_TOKEN", "Token callback arrived without TokenListener");
    }

    private native int nativeInitialize();
    private native int nativeLoadModel(String modelPath);
    private native String nativeGetModelArchitecture();
    private native String nativeGetLastPerfStats();
    private native String nativeGenerate(String prompt, int maxNewTokens);
    private native int nativePrimePrompt(String prompt);
    private native void nativeUnloadModel();
}
