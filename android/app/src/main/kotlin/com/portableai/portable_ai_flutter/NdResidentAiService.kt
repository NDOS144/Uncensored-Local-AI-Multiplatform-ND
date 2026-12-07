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
import android.speech.tts.TextToSpeech
import android.util.Log
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.Executors

/** Keeps the native GGUF resident and can run a user-submitted request outside the chat Activity. */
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
        val backgroundPrompt = if (intent?.action == ACTION_BACKGROUND_GENERATE)
            intent.getStringExtra(EXTRA_PROMPT)?.trim().orEmpty() else null

        if (!modelPath.isNullOrBlank()) {
            worker.execute {
                try {
                    val result = NdNativeRuntime.runSerialized {
                        if (!NdNativeRuntime.isLoadedFrom(modelPath)) {
                            engine.initialize()
                            val loadResult = engine.loadModel(modelPath)
                            if (loadResult != 0) {
                                Log.e(TAG, "Resident model load failed: $loadResult")
                                return@runSerialized loadResult to null
                            }
                            NdNativeRuntime.markLoaded(modelPath)
                        } else {
                            Log.i(TAG, "Reusing process-resident native model")
                        }

                        if (backgroundPrompt.isNullOrBlank()) 0 to null
                        else {
                            Log.i(TAG, "Background inference started; prompt_chars=${backgroundPrompt.length}")
                            val response = engine.generate(backgroundPrompt, 160)
                            0 to response
                        }
                    }

                    if (result.first == 0) {
                        val response = result.second
                        Log.i(TAG, if (response == null) "Resident model ready" else "Background inference finished; response_chars=${response.length}")
                        updateNotification(if (response == null) "Local model is resident; ready for ND"
                            else "ND finished a background response")
                        if (!response.isNullOrBlank()) speakResponse(response)
                    } else {
                        updateNotification("Open ND to load your model")
                    }
                } catch (t: Throwable) {
                    Log.e(TAG, "Resident AI task failed", t)
                    updateNotification("ND background request failed; open ND")
                } finally {
                    stopSelfResult(startId)
                }
            }
        } else {
            Log.w(TAG, "No saved model path; resident service cannot load a model")
            stopSelfResult(startId)
        }
        return START_NOT_STICKY
    }

    private fun speakResponse(text: String) {
        val ready = CountDownLatch(1)
        var tts: TextToSpeech? = null
        try {
            tts = TextToSpeech(applicationContext) { status ->
                if (status == TextToSpeech.SUCCESS) {
                    tts?.language = Locale("en", "NG")
                    tts?.speak(cleanForSpeech(text), TextToSpeech.QUEUE_FLUSH, null, "nd_background_response")
                } else {
                    Log.w(TAG, "Android TTS initialization failed: $status")
                }
                ready.countDown()
            }
            if (!ready.await(12, TimeUnit.SECONDS)) Log.w(TAG, "TTS initialization timed out")
        } catch (t: Throwable) {
            Log.e(TAG, "Background speech failed", t)
        } finally {
            // Android TTS is asynchronous; keep the instance alive until utterance ends.
            tts?.setOnUtteranceProgressListener(object : android.speech.tts.UtteranceProgressListener() {
                override fun onStart(utteranceId: String?) {}
                override fun onDone(utteranceId: String?) { tts?.shutdown() }
                @Deprecated("Deprecated in Android")
                override fun onError(utteranceId: String?) { tts?.shutdown() }
            })
        }
    }

    private fun cleanForSpeech(text: String): String = text
        .replace(Regex("`{3}[\\s\\S]*?`{3}"), " code omitted ")
        .replace(Regex("https?://\\S+"), " link ")
        .replace(Regex("[*_~#]"), "")
        .replace(Regex("\\s+"), " ")
        .trim()

    private fun updateNotification(text: String) {
        getSystemService(NotificationManager::class.java)
            .notify(NOTIFICATION_ID, buildNotification(text))
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(CHANNEL_ID, "ND Local AI", NotificationManager.IMPORTANCE_LOW)
            channel.description = "Keeps the selected on-device AI model ready and supports background requests"
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }

    private fun buildNotification(text: String): Notification {
        val launch = Intent(this, MainActivity::class.java)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        val pending = PendingIntent.getActivity(this, 0, launch, flags)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID).setSmallIcon(android.R.drawable.stat_notify_sync)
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
        const val ACTION_BACKGROUND_GENERATE = "com.portableai.nd.BACKGROUND_GENERATE"
        const val EXTRA_PROMPT = "nd_background_prompt"
    }
}
