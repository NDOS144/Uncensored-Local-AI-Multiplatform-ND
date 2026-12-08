package com.portableai.portable_ai_flutter

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val wakeChannelName = "nd_wake_word"
    private var pendingWakeResult: MethodChannel.Result? = null
    private val wakePermissionRequest = 7311

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, wakeChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                            startWakeService()
                            result.success(true)
                        } else {
                            pendingWakeResult = result
                            requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), wakePermissionRequest)
                        }
                    }
                    "stop" -> {
                        stopService(Intent(this, NDWakeWordService::class.java).setAction(NDWakeWordService.ACTION_STOP))
                        result.success(true)
                    }
                    "isEnabled" -> result.success(
                        getSharedPreferences(NDWakeWordService.PREFS, MODE_PRIVATE)
                            .getBoolean(NDWakeWordService.PREF_ENABLED, false)
                    )
                    else -> result.notImplemented()
                }
            }
    }

    private fun startWakeService() {
        val intent = Intent(this, NDWakeWordService::class.java).setAction(NDWakeWordService.ACTION_START)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(intent)
        else startService(intent)
    }

    @Deprecated("Deprecated in Android API; retained for permission callback compatibility")
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == wakePermissionRequest) {
            val result = pendingWakeResult
            pendingWakeResult = null
            if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                startWakeService()
                result?.success(true)
            } else {
                result?.error("MIC_PERMISSION_DENIED", "Microphone permission is needed for offline wake-word detection.", null)
            }
        }
    }
}
