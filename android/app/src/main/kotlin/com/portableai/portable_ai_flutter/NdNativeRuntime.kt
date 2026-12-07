package com.portableai.portable_ai_flutter

/**
 * Process-wide owner and serialization gate for the JNI llama.cpp instance.
 *
 * Activity, Flutter calls and resident-service work all share one native model.
 * The lock covers complete JNI calls (including generation), preventing load,
 * unload or a second inference from racing the active llama.cpp context.
 */
object NdNativeRuntime {
    val engine: NativeNdEngine by lazy(LazyThreadSafetyMode.SYNCHRONIZED) {
        NativeNdEngine()
    }

    private val nativeLock = Any()

    @Volatile
    var loadedModelPath: String? = null
        private set

    fun <T> runSerialized(block: () -> T): T = synchronized(nativeLock) {
        block()
    }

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
