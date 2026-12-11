package com.portableai.portable_ai_flutter

import android.os.Handler
import android.content.pm.PackageManager
import rikka.shizuku.Shizuku
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val channelName = "nd_native_engine"
    private val nativeWorker = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val ndEngine = NdNativeRuntime.engine
    private var nativeTokenSink: EventChannel.EventSink? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nd_background_voice")
            .setMethodCallHandler { call, result ->
                try {
                    val serviceIntent = android.content.Intent(this, NdWakeVoiceService::class.java)
                    when (call.method) {
                        "getWakeDiagnostics" -> result.success(
                            getSharedPreferences(NdWakeVoiceService.PREFS, MODE_PRIVATE)
                                .getString(NdWakeVoiceService.KEY_DIAGNOSTICS, "").orEmpty()
                        )
                        "getPendingChatExchanges" -> {
                            val prefs = getSharedPreferences(NdWakeVoiceService.PREFS, MODE_PRIVATE)
                            val pending = prefs.getString(NdWakeVoiceService.KEY_PENDING_EXCHANGES, "[]").orEmpty()
                            prefs.edit().putString(NdWakeVoiceService.KEY_PENDING_EXCHANGES, "[]").apply()
                            result.success(pending)
                        }
                        "start" -> {
                            serviceIntent.action = NdWakeVoiceService.ACTION_START
                            if (android.os.Build.VERSION.SDK_INT >= 26) startForegroundService(serviceIntent)
                            else startService(serviceIntent)
                            result.success(true)
                        }
                        "stop" -> {
                            serviceIntent.action = NdWakeVoiceService.ACTION_STOP
                            startService(serviceIntent)
                            result.success(true)
                        }
                        "isEnabled" -> result.success(
                            getSharedPreferences(NdWakeVoiceService.PREFS, MODE_PRIVATE)
                                .getBoolean(NdWakeVoiceService.KEY_ENABLED, false)
                        )
                        else -> result.notImplemented()
                    }
                } catch (error: Throwable) {
                    result.error("ND_BACKGROUND_VOICE", error.message, null)
                }
            }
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
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nd_phone_control")
            .setMethodCallHandler { call, result ->
                nativeWorker.execute {
                    try {
                        val value: Any = when (call.method) {
                            "wifi" -> runShizukuToggle("svc", "wifi", if (call.argument<Boolean>("enabled") == true) "enable" else "disable")
                            "bluetooth" -> runShizukuToggle("svc", "bluetooth", if (call.argument<Boolean>("enabled") == true) "enable" else "disable")
                            "mobileData" -> runShizukuToggle("svc", "data", if (call.argument<Boolean>("enabled") == true) "enable" else "disable")
                            "flashlight" -> {
                                val camera = getSystemService(android.content.Context.CAMERA_SERVICE) as android.hardware.camera2.CameraManager
                                val id = camera.cameraIdList.firstOrNull { camera.getCameraCharacteristics(it).get(android.hardware.camera2.CameraCharacteristics.FLASH_INFO_AVAILABLE) == true }
                                    ?: throw IllegalStateException("This phone has no camera flash")
                                camera.setTorchMode(id, call.argument<Boolean>("enabled") == true)
                                "Flashlight command sent"
                            }
                            "volume" -> {
                                val audio = getSystemService(android.content.Context.AUDIO_SERVICE) as android.media.AudioManager
                                val current = audio.getStreamVolume(android.media.AudioManager.STREAM_MUSIC)
                                val max = audio.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC)
                                val adjust = call.argument<String>("adjust")
                                val requested = when (adjust) {
                                    "up" -> current + 1
                                    "down" -> current - 1
                                    else -> call.argument<Int>("level") ?: current
                                }
                                val level = requested.coerceIn(0, max)
                                audio.setStreamVolume(android.media.AudioManager.STREAM_MUSIC, level, 0)
                                "Media volume set to $level of $max"
                            }
                            "brightness" -> {
                                val level = (call.argument<Int>("level") ?: 128).coerceIn(1, 255)
                                if (!android.provider.Settings.System.canWrite(this)) {
                                    val intent = android.content.Intent(android.provider.Settings.ACTION_MANAGE_WRITE_SETTINGS,
                                        android.net.Uri.parse("package:$packageName"))
                                    intent.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                                    startActivity(intent)
                                    "Please grant ND permission to change system brightness, then repeat the command"
                                } else {
                                    android.provider.Settings.System.putInt(contentResolver, android.provider.Settings.System.SCREEN_BRIGHTNESS, level)
                                    "Brightness set to $level of 255"
                                }
                            }
                            "openWifiSettings" -> { startActivity(android.content.Intent(android.provider.Settings.ACTION_WIFI_SETTINGS)); "Opened Wi-Fi settings" }
                            "openBluetoothSettings" -> { startActivity(android.content.Intent(android.provider.Settings.ACTION_BLUETOOTH_SETTINGS)); "Opened Bluetooth settings" }
                            "openSettings" -> { startActivity(android.content.Intent(android.provider.Settings.ACTION_SETTINGS)); "Opened Android settings" }
                            else -> throw IllegalArgumentException("Unknown phone control: ${call.method}")
                        }
                        mainHandler.post { result.success(value) }
                    } catch (error: Throwable) {
                        mainHandler.post { result.error("ND_PHONE_CONTROL", error.message, null) }
                    }
                }
            }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "nd_native_token_stream")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    nativeTokenSink = events
                    android.util.Log.i("ND_NATIVE_STREAM", "Flutter EventChannel listener attached; sinkPresent=" + (events != null))
                }
                override fun onCancel(arguments: Any?) {
                    android.util.Log.i("ND_NATIVE_STREAM", "Flutter EventChannel listener canceled")
                    nativeTokenSink = null
                }
            })
        var forwardedTokenCount = 0
        ndEngine.setTokenListener { token ->
            // EventChannel events must be sent on Flutter's platform/main thread.
            forwardedTokenCount++
            if (forwardedTokenCount == 1 || forwardedTokenCount % 25 == 0) {
                android.util.Log.i("ND_NATIVE_STREAM", "Native listener received token #" + forwardedTokenCount + "; sinkAttached=" + (nativeTokenSink != null))
            }
            mainHandler.post {
                val sink = nativeTokenSink
                if (sink != null) sink.success(token)
                else if (forwardedTokenCount == 1) android.util.Log.w("ND_NATIVE_STREAM", "Dropping token: EventChannel sink is null")
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
                when (call.method) {
                    "initialize", "loadModel", "generate", "primePrompt", "unload",
                    "architecture", "performanceStats", "backgroundGenerate" -> nativeWorker.execute {
                        try {
                            val value: Any? = if (call.method == "backgroundGenerate") {
                            val prompt = call.argument<String>("prompt")?.trim().orEmpty()
                            if (prompt.isBlank()) throw IllegalArgumentException("Background prompt is empty")
                            val serviceIntent = android.content.Intent(this, NdResidentAiService::class.java).apply {
                                action = NdResidentAiService.ACTION_BACKGROUND_GENERATE
                                putExtra(NdResidentAiService.EXTRA_PROMPT, prompt)
                            }
                            if (android.os.Build.VERSION.SDK_INT >= 26) startForegroundService(serviceIntent) else startService(serviceIntent)
                            "Background request accepted by ND resident service"
                        } else NdNativeRuntime.runSerialized { when (call.method) {
                                "initialize" -> ndEngine.initialize()
                                "loadModel" -> {
                                    val modelPath = call.argument<String>("path") ?: ""
                                    val loaded = ndEngine.loadModel(modelPath)
                                    if (loaded == 0) {
                                        NdNativeRuntime.markLoaded(modelPath)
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
                                "unload" -> {
                                    // Explicit unload is a user-requested stop:
                                    // clear boot restoration and stop the resident service.
                                    getSharedPreferences("nd_resident_ai", MODE_PRIVATE)
                                        .edit().remove("last_model_path").apply()
                                    stopService(android.content.Intent(this, NdResidentAiService::class.java))
                                    ndEngine.unload()
                                    NdNativeRuntime.clearLoaded()
                                    true
                                }
                                "architecture" -> ndEngine.architecture()
                                "performanceStats" -> ndEngine.performanceStats()
                                else -> null
                            } }
                            mainHandler.post { result.success(value) }
                        } catch (error: Throwable) {
                            mainHandler.post { result.error("ND_NATIVE_ENGINE", error.message, null) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }


    private fun runShizukuToggle(vararg command: String): String {
        if (!Shizuku.pingBinder()) throw IllegalStateException("Shizuku Next is not running. Start it first.")
        if (Shizuku.checkSelfPermission() != PackageManager.PERMISSION_GRANTED)
            throw SecurityException("ND has not been granted Shizuku permission. Grant it in Shizuku Next settings.")
        // Shizuku API 13 still provides newProcess for simple shell calls; UserService is preferred for future complex work.
        val method = Shizuku::class.java.getDeclaredMethod(
            "newProcess", Array<String>::class.java, Array<String>::class.java, String::class.java
        )
        val process = method.invoke(null, command, null, null)
        val input = process.javaClass.getMethod("getInputStream").invoke(process) as java.io.InputStream
        val error = process.javaClass.getMethod("getErrorStream").invoke(process) as java.io.InputStream
        val outputText = input.bufferedReader().use { it.readText() }
        val errorText = error.bufferedReader().use { it.readText() }
        process.javaClass.getMethod("destroy").invoke(process)
        if (errorText.isNotBlank()) throw IllegalStateException(errorText.trim())
        return outputText.trim().ifEmpty { "System toggle command sent through Shizuku" }
    }

    // Do not unload the process-wide native model when the Flutter Activity is
    // destroyed. NdResidentAiService keeps the process alive while resident.
    override fun onDestroy() {
        nativeWorker.shutdown()
        super.onDestroy()
    }
}
