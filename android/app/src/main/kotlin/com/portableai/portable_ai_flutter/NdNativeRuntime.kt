package com.portableai.portable_ai_flutter

/**
 * Process-wide owner for the JNI llama.cpp instance.
 *
 * The Flutter Activity and Android resident service must never create separate
 * NativeNdEngine wrappers: llama.cpp's model/context is native process state and
 * loading it twice can waste scarce RAM or race an active generation.
 */
object NdNativeRuntime {
    val engine: NativeNdEngine by lazy(LazyThreadSafetyMode.SYNCHRONIZED) {
        NativeNdEngine()
    }

    @Volatile
    var loadedModelPath: String? = null
        private set

    @Synchronized
    fun markLoaded(path: String) {
        loadedModelPath = path
    }

    @Synchronized
    fun clearLoaded() {
        loadedModelPath = null
    }

    @Synchronized
    fun isLoadedFrom(path: String): Boolean = loadedModelPath == path
}
