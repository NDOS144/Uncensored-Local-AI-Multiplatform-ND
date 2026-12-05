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
                                "loadModel" -> {
                                    val modelPath = call.argument<String>("path") ?: ""
                                    val loaded = ndEngine.loadModel(modelPath)
                                    if (loaded == 0) {
                                        getSharedPreferences("nd_resident_ai", MODE_PRIVATE)
                                            .edit().putString("last_model_path", modelPath).apply()
                                        val serviceIntent = android.content.Intent(this, NdResidentAiService::class.java)
                                            .setAction(NdResidentAiService.ACTION_KEEP_RESIDENT)
                                        if (android.os.Build.VERSION.SDK_INT >= 26) startForegroundService(serviceIntent)
                                        else startService(serviceIntent)
                                    }
                                    loaded
                                }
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

    // Do not unload the process-wide native model when the Flutter Activity is
    // destroyed. NdResidentAiService keeps the process alive while resident.
    override fun onDestroy() {
        nativeWorker.shutdown()
        super.onDestroy()
    }
}
