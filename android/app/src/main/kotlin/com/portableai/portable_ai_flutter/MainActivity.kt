package com.portableai.portable_ai_flutter

import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val channelName = "nd_native_engine"
    private val nativeWorker = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val ndEngine by lazy { NativeNdEngine() }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "initialize", "loadModel", "generate", "primePrompt", "unload",
                    "architecture", "performanceStats" -> nativeWorker.execute {
                        try {
                            val value: Any? = when (call.method) {
                                "initialize" -> ndEngine.initialize()
                                "loadModel" -> ndEngine.loadModel(call.argument<String>("path") ?: "")
                                "generate" -> ndEngine.generate(call.argument<String>("prompt") ?: "", call.argument<Int>("maxTokens") ?: 96)
                                "primePrompt" -> ndEngine.primePrompt(call.argument<String>("prompt") ?: "")
                                "unload" -> { ndEngine.unload(); true }
                                "architecture" -> ndEngine.architecture()
                                "performanceStats" -> ndEngine.performanceStats()
                                else -> null
                            }
                            mainHandler.post { result.success(value) }
                        } catch (error: Throwable) {
                            mainHandler.post { result.error("ND_NATIVE_ENGINE", error.message, null) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        nativeWorker.execute { try { ndEngine.unload() } catch (_: Throwable) {} }
        nativeWorker.shutdown()
        super.onDestroy()
    }
}
