package com.portableai.portable_ai_flutter

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.IBinder
import android.util.Log
import com.k2fsa.sherpa.onnx.FeatureConfig
import com.k2fsa.sherpa.onnx.KeywordSpotter
import com.k2fsa.sherpa.onnx.KeywordSpotterConfig
import com.k2fsa.sherpa.onnx.OnlineModelConfig
import com.k2fsa.sherpa.onnx.OnlineTransducerModelConfig
import android.speech.tts.TextToSpeech
import java.util.Locale

/**
 * Offline Sherpa-ONNX wake-only listener ported from ND Clean Start.
 * No Android SpeechRecognizer/command transcription is started here.
 */
class NDWakeWordService : Service() {
    companion object {
        const val ACTION_START: String = "com.portableai.portable_ai_flutter.WAKE_START"
        const val ACTION_STOP: String = "com.portableai.portable_ai_flutter.WAKE_STOP"
        const val CHANNEL_ID: String = "nd_wake_word"
        const NOTIFICATION_ID = 7310
        const PREFS = "nd_wake_state"
        const PREF_ENABLED = "wake_enabled"
        const MODEL_DIR = "sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01"
        const SAMPLE_RATE = 16000
        private const val TAG = "ND_WAKE"
    }

    @Volatile private var listening = false
    @Volatile private var destroyed = false
    private var worker: Thread? = null
    private var spotter: KeywordSpotter? = null
    private var tts: TextToSpeech? = null

    override fun onCreate() {
        super.onCreate()
        createChannel()
        tts = TextToSpeech(applicationContext) { status ->
            if (status == TextToSpeech.SUCCESS) {
                try { tts?.language = Locale.getDefault() } catch (e: Exception) {
                    Log.w(TAG, "TTS language setup failed", e)
                }
            } else Log.w(TAG, "Android TTS unavailable: status=$status")
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action ?: ACTION_START) {
            ACTION_STOP -> stopWake()
            ACTION_START -> {
                getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean(PREF_ENABLED, true).apply()
                startForeground(NOTIFICATION_ID, notification("Starting Sherpa wake-word listener…"))
                if (!listening) {
                    listening = true
                    worker = Thread({ listenLoop() }, "ND-WakeWord").also { it.start() }
                }
            }
        }
        return START_STICKY
    }

    private fun listenLoop() {
        var audio: AudioRecord? = null
        var stream: com.k2fsa.sherpa.onnx.OnlineStream? = null
        var stage = "Sherpa model initialization"
        try {
            if (spotter == null) {
                val model = OnlineModelConfig(
                    transducer = OnlineTransducerModelConfig(
                        encoder = "$MODEL_DIR/encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx",
                        decoder = "$MODEL_DIR/decoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx",
                        joiner = "$MODEL_DIR/joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx"
                    ),
                    tokens = "$MODEL_DIR/tokens.txt",
                    modelType = "zipformer2"
                )
                val required = listOf(
                    "encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx",
                    "decoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx",
                    "joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx",
                    "tokens.txt", "keywords.txt"
                )
                val missing = required.filter { name ->
                    try { assets.open("$MODEL_DIR/$name").close(); false }
                    catch (_: Throwable) { true }
                }
                check(missing.isEmpty()) { "Missing wake assets: ${missing.joinToString()}" }
                val config = KeywordSpotterConfig(
                    featConfig = FeatureConfig(sampleRate = SAMPLE_RATE, featureDim = 80),
                    modelConfig = model,
                    keywordsFile = "$MODEL_DIR/keywords.txt",
                    keywordsScore = 3.0f,
                    keywordsThreshold = 0.10f
                )
                Log.i(TAG, "Creating Sherpa KeywordSpotter; KWS assets found")
                spotter = KeywordSpotter(assetManager = assets, config = config)
                Log.i(TAG, "Sherpa KeywordSpotter initialized")
            }
            stage = "Sherpa stream initialization"
            stream = spotter!!.createStream()
            stage = "Android microphone initialization"
            val minBuffer = AudioRecord.getMinBufferSize(
                SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT
            )
            check(minBuffer > 0) { "AudioRecord minimum buffer error: $minBuffer" }
            audio = AudioRecord(
                MediaRecorder.AudioSource.MIC,
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                maxOf(minBuffer * 2, 6400)
            )
            check(audio.state == AudioRecord.STATE_INITIALIZED) { "AudioRecord failed to initialize" }
            stage = "microphone recording startup"
            audio.startRecording()
            updateNotification("Listening for “Hey ND” / “Hey Andy”")
            stage = "wake phrase recognition"
            val samples = ShortArray(1600)
            while (listening && !destroyed) {
                val count = audio.read(samples, 0, samples.size)
                if (count < 0) throw IllegalStateException("AudioRecord.read returned $count")
                if (count == 0) continue
                val floats = FloatArray(count) { samples[it] / 32768.0f }
                stream.acceptWaveform(floats, SAMPLE_RATE)
                while (spotter!!.isReady(stream)) {
                    spotter!!.decode(stream)
                    val keyword = spotter!!.getResult(stream).keyword
                    if (keyword.isNotBlank()) {
                        Log.i(TAG, "Wake phrase detected: $keyword")
                        spotter!!.reset(stream)
                        updateNotification("Wake phrase detected: $keyword — ND AI is responding")
                        try { tts?.speak("I'm here. How can I help?", TextToSpeech.QUEUE_FLUSH, null, "nd-wake-greeting") }
                        catch (e: Throwable) { Log.e(TAG, "Wake greeting failed", e) }
                        Thread.sleep(1800)
                        updateNotification("Wake phrase heard. Listening for “Hey ND” / “Hey Andy”")
                    }
                }
            }
        } catch (error: Throwable) {
            val root = generateSequence(error as Throwable?) { it.cause }.last()
            val reason = root.message ?: root.javaClass.simpleName
            Log.e(TAG, "Wake listener failed at $stage: $reason", error)
            updateNotification("Wake error at $stage: $reason. Retrying in 3 sec.")
        } finally {
            try { audio?.stop() } catch (_: Throwable) {}
            try { audio?.release() } catch (_: Throwable) {}
            try { stream?.release() } catch (_: Throwable) {}
            if (listening && !destroyed) {
                Thread {
                    try { Thread.sleep(3000) } catch (_: InterruptedException) {}
                    if (listening && !destroyed) listenLoop()
                }.start()
            }
        }
    }

    private fun stopWake() {
        listening = false
        getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean(PREF_ENABLED, false).apply()
        try { spotter?.release() } catch (_: Throwable) {}
        spotter = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(CHANNEL_ID, "ND AI Wake Word", NotificationManager.IMPORTANCE_LOW)
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }

    private fun notification(text: String): Notification {
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
                .setContentTitle("ND AI • Wake Word")
                .setContentText(text)
                .setSmallIcon(android.R.drawable.ic_btn_speak_now)
                .setContentIntent(open).setOngoing(true).build()
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this).setContentTitle("ND AI • Wake Word")
                .setContentText(text).setSmallIcon(android.R.drawable.ic_btn_speak_now)
                .setContentIntent(open).setOngoing(true).build()
        }
    }

    private fun updateNotification(text: String) {
        val manager = getSystemService(NotificationManager::class.java)
        manager.notify(NOTIFICATION_ID, notification(text))
    }

    override fun onDestroy() {
        destroyed = true
        listening = false
        try { spotter?.release() } catch (_: Throwable) {}
        spotter = null
        try { tts?.shutdown() } catch (_: Throwable) {}
        tts = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
