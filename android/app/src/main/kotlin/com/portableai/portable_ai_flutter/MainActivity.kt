package com.portableai.portable_ai_flutter

import android.os.Handler
import android.content.pm.PackageManager
import rikka.shizuku.Shizuku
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
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nd_shizuku")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "status" -> {
                            val managerInstalled = try {
                                packageManager.getPackageInfo("moe.shizuku.privileged.api", 0)
                                true
                            } catch (_: PackageManager.NameNotFoundException) { false }
                            val running = Shizuku.pingBinder()
                            val granted = running && Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED
                            result.success(mapOf(
                                "managerInstalled" to managerInstalled,
                                "running" to running,
                                "permissionGranted" to granted,
                                "uid" to if (running) Shizuku.getUid() else -1
                            ))
                        }
                        "requestPermission" -> {
                            if (Shizuku.pingBinder()) {
                                if (Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED) {
                                    result.success(true)
                                } else {
                                    Shizuku.requestPermission(731)
                                    result.success(false)
                                }
                            } else result.success(false)
                        }
                        "openManager" -> {
                            val launch = packageManager.getLaunchIntentForPackage("moe.shizuku.privileged.api")
                            if (launch != null) { startActivity(launch); result.success(true) }
                            else result.success(false)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Throwable) {
                    result.error("ND_SHIZUKU", error.message, null)
                }
            }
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
