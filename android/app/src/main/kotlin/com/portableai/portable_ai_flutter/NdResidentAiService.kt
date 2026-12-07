package com.portableai.portable_ai_flutter

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.util.Log
import java.util.concurrent.Executors

/** Keeps the native GGUF model resident in the app process after its UI closes. */
class NdResidentAiService : Service() {
    private val worker = Executors.newSingleThreadExecutor()
    private val engine by lazy { NdNativeRuntime.engine }

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
        startForeground(NdResidentAiService.NOTIFICATION_ID, buildNotification("Keeping your local AI ready"))
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val modelPath = getSharedPreferences(NdResidentAiService.PREFS, Context.MODE_PRIVATE)
            .getString(NdResidentAiService.KEY_MODEL_PATH, null)
        if (!modelPath.isNullOrBlank()) {
            worker.execute {
                try {
                    // If MainActivity already loaded the model in this process, do not load
                    // the same GGUF a second time. Cold boot/process restart still loads it here.
                    val result = if (NdNativeRuntime.isLoadedFrom(modelPath)) {
                        Log.i(NdResidentAiService.TAG, "Reusing process-resident native model")
                        0
                    } else {
                        engine.initialize()
                        val loadResult = engine.loadModel(modelPath)
                        if (loadResult == 0) NdNativeRuntime.markLoaded(modelPath)
                        loadResult
                    }
                    Log.i(NdResidentAiService.TAG, if (result == 0) "Resident model ready" else "Resident model load failed: $result")
                    val manager = getSystemService(NotificationManager::class.java)
                    manager.notify(NdResidentAiService.NOTIFICATION_ID,
                        buildNotification(if (result == 0) "Local model is resident; ready for ND" else "Open ND to load your model"))
                } catch (t: Throwable) {
                    Log.e(NdResidentAiService.TAG, "Could not restore resident model", t)
                }
            }
        }
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(NdResidentAiService.CHANNEL_ID, "ND Local AI", NotificationManager.IMPORTANCE_LOW)
            channel.description = "Keeps the selected local AI model ready in background"
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }

    private fun buildNotification(text: String): Notification {
        val launch = Intent(this, MainActivity::class.java)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        val pending = PendingIntent.getActivity(this, 0, launch, flags)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, NdResidentAiService.CHANNEL_ID).setSmallIcon(android.R.drawable.stat_notify_sync)
                .setContentTitle("ND — Local AI").setContentText(text).setContentIntent(pending)
                .setOngoing(true).setOnlyAlertOnce(true).build()
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this).setSmallIcon(android.R.drawable.stat_notify_sync)
                .setContentTitle("ND — Local AI").setContentText(text).setContentIntent(pending)
                .setOngoing(true).setOnlyAlertOnce(true).build()
        }
    }

    companion object {
        const val PREFS = "nd_resident_ai"
        const val KEY_MODEL_PATH = "last_model_path"
        const val NOTIFICATION_ID = 7401
        const val CHANNEL_ID = "nd_resident_ai"
        const val TAG = "ND_RESIDENT_AI"
    }
}
