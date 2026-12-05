package com.portableai.portable_ai_flutter;

import android.util.Log;

/** Thin JNI facade over the original ND llama.cpp runtime. */
public final class NativeNdEngine {
    static {
        System.loadLibrary("ndllama");
    }

    public int initialize() { return nativeInitialize(); }
    public int loadModel(String path) { return nativeLoadModel(path); }
    public String generate(String prompt, int maxTokens) { return nativeGenerate(prompt, maxTokens); }
    public int primePrompt(String prompt) { return nativePrimePrompt(prompt); }
    public String architecture() { return nativeGetModelArchitecture(); }
    public String performanceStats() { return nativeGetLastPerfStats(); }
    public void unload() { nativeUnloadModel(); }

    // Kept for JNI token callbacks. Current Flutter service consumes the final
    // response string; token callback support is available for a later stream bridge.
    public void onNativeToken(byte[] utf8) {
        if (utf8 != null && utf8.length > 0) Log.v("ND_NATIVE_TOKEN", "Native token chunk: " + utf8.length + " bytes");
    }

    private native int nativeInitialize();
    private native int nativeLoadModel(String modelPath);
    private native String nativeGetModelArchitecture();
    private native String nativeGetLastPerfStats();
    private native String nativeGenerate(String prompt, int maxNewTokens);
    private native int nativePrimePrompt(String prompt);
    private native void nativeUnloadModel();
}
