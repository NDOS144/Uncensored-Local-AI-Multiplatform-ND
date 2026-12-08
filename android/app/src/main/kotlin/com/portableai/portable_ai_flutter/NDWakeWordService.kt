package com.portableai.portable_ai_flutter

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import com.k2fsa.sherpa.onnx.FeatureConfig
import com.k2fsa.sherpa.onnx.KeywordSpotter
import com.k2fsa.sherpa.onnx.KeywordSpotterConfig
import com.k2fsa.sherpa.onnx.OnlineModelConfig
import com.k2fsa.sherpa.onnx.OnlineTransducerModelConfig

class NDWakeWordService : Service() {
    companion object {
        const val ACTION_START = "com.portableai.portable_ai_flutter.WAKE_START"
        const val ACTION_START_FROM_NOTIFICATION = "com.portableai.portable_ai_flutter.WAKE_START_FROM_NOTIFICATION"
        const val ACTION_STOP = "com.portableai.portable_ai_flutter.WAKE_STOP"
        const val ACTION_PAUSE = "com.portableai.portable_ai_flutter.WAKE_PAUSE"
        const val ACTION_RESUME = "com.portableai.portable_ai_flutter.WAKE_RESUME"
        const val ACTION_WAKE_WORD = "com.portableai.portable_ai_flutter.WAKE_DETECTED"
        const val ACTION_START_SPEECH = "com.portableai.portable_ai_flutter.START_BACKGROUND_SPEECH"
        const val ACTION_SPEECH_RESULT = "com.portableai.portable_ai_flutter.SPEECH_RESULT"
        const val ACTION_SPEECH_ERROR = "com.portableai.portable_ai_flutter.SPEECH_ERROR"
        const val ACTION_CONVERSATION_REPLY_DONE = "com.portableai.portable_ai_flutter.CONVERSATION_REPLY_DONE"
        const val EXTRA_SPEECH_TEXT = "nd_speech_text"
        const val EXTRA_OPEN_VOICE = "nd_open_voice"
        const val EXTRA_START_WAKE_FROM_NOTIFICATION = "nd_start_wake_from_notification"
        const val PREFS = "nd_wake_state"
        const val PREF_ENABLED = "wake_enabled"
        private const val CHANNEL_ID = "nd_wake_word"
        private const val NOTIFICATION_ID = 7310
        private const val TAG = "ND_WAKE"
        private const val SAMPLE_RATE = 16000
    }

    @Volatile private var listening = false
    @Volatile private var destroyed = false
    @Volatile private var speechRequested = false
    @Volatile private var greetingRequested = false
    private val mainHandler = Handler(Looper.getMainLooper())
    private var speechRecognizer: SpeechRecognizer? = null
    private var greetingTts: TextToSpeech? = null
    private var greetingTtsReady = false
    private var greetingPending = false
    @Volatile private var wakeDetectedAtElapsed = 0L
    private var greetingTtsInitStartedAt = 0L
    @Volatile private var recognitionAttemptAt = 0L
    private var screenWakeLock: PowerManager.WakeLock? = null
    private var recorder: AudioRecord? = null
    private var worker: Thread? = null
    private var spotter: KeywordSpotter? = null
    private var stream: com.k2fsa.sherpa.onnx.OnlineStream? = null
    private var conversationMode = false
    private var waitingForAiReply = false
    private var conversationDeadline = 0L
    private var conversationSpeechStarted = false
    private val speechBuffer = StringBuilder()
    private var speechFinalizing = false
    private var currentSpeechHypothesis = ""
    private val speechDebounce = Runnable { finalizeBufferedSpeech() }
    private val conversationTimeout = Runnable { handleConversationTimeout() }

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
        greetingTtsInitStartedAt = android.os.SystemClock.elapsedRealtime()
        Log.i(TAG, "Wake service created; starting greeting TTS initialization")
        greetingTts = TextToSpeech(applicationContext) { status ->
            mainHandler.post {
                if (destroyed) return@post
                val initMs = android.os.SystemClock.elapsedRealtime() - greetingTtsInitStartedAt
                Log.i(TAG, "Greeting TTS initialization callback: status=$status durationMs=$initMs pending=$greetingPending")
                if (status == TextToSpeech.SUCCESS) {
                    try {
                        greetingTts?.setAudioAttributes(
                            AudioAttributes.Builder()
                                .setUsage(AudioAttributes.USAGE_MEDIA)
                                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                                .build()
                        )
                        greetingTts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                            override fun onStart(utteranceId: String?) {
                                if (utteranceId == "nd-wake-greeting") {
                                    val sinceWake = if (wakeDetectedAtElapsed > 0L) android.os.SystemClock.elapsedRealtime() - wakeDetectedAtElapsed else -1L
                                    Log.i(TAG, "Wake greeting TTS started; msSinceWake=$sinceWake")
                                }
                            }
                            override fun onDone(utteranceId: String?) {
                                if (utteranceId == "nd-greeting-warmup") {
                                    Log.i(TAG, "Greeting TTS warm-up completed")
                                    mainHandler.post {
                                        greetingTtsReady = true
                                        if (greetingPending) speakWakeGreeting()
                                    }
                                } else if (utteranceId == "nd-wake-greeting") {
                                    Log.i(TAG, "Wake greeting TTS completed")
                                    mainHandler.post {
                                        updateNotification("Greeting finished. WAKE WORD ACTIVE • Listening for Hey Andy / Hey ND again.")
                                        startListening()
                                    }
                                }
                            }
                            override fun onError(utteranceId: String?) {
                                if (utteranceId == "nd-greeting-warmup") {
                                    Log.w(TAG, "Greeting TTS warm-up failed; enabling greeting voice anyway")
                                    mainHandler.post {
                                        greetingTtsReady = true
                                        if (greetingPending) speakWakeGreeting()
                                    }
                                } else if (utteranceId == "nd-wake-greeting") {
                                    mainHandler.post { updateNotification("Greeting finished. Listening for “Hey ND / Hey Andy” again."); startListening() }
                                }
                            }
                        })
                        // Warm the Android speech engine silently so the first real
                        // greeting does not pay the engine's cold-start cost.
                        val warmupParams = Bundle().apply {
                            putFloat(TextToSpeech.Engine.KEY_PARAM_VOLUME, 0.0f)
                        }
                        val warmupResult = greetingTts?.speak(
                            "ND",
                            TextToSpeech.QUEUE_FLUSH,
                            warmupParams,
                            "nd-greeting-warmup"
                        ) ?: TextToSpeech.ERROR
                        Log.i(TAG, "Greeting TTS warm-up requested; result=$warmupResult")
                        if (warmupResult == TextToSpeech.ERROR) {
                            greetingTtsReady = true
                            if (greetingPending) speakWakeGreeting()
                        }
                    } catch (error: Throwable) {
                        Log.e(TAG, "Could not prepare wake greeting voice", error)
                        greetingTtsReady = false
                        if (greetingPending) {
                            greetingPending = false
                            updateNotification("Greeting voice unavailable. Listening for “Hey ND / Hey Andy” again.")
                            startListening()
                        }
                    }
                } else {
                    Log.e(TAG, "Wake greeting TTS initialization failed: $status")
                    if (greetingPending) {
                        greetingPending = false
                        updateNotification("Greeting voice unavailable. Listening for “Hey ND / Hey Andy” again.")
                        startListening()
                    }
                }
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action ?: ACTION_START) {
            ACTION_STOP -> {
                getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean(PREF_ENABLED, false).apply()
                stopWakeService()
            }
            ACTION_PAUSE -> pauseListening()
            ACTION_START_SPEECH -> {
                startForeground(NOTIFICATION_ID, buildNotification("Voice command capture is disabled for now. Listening for “Hey ND / Hey Andy”."))
                listening = false
                startListening()
            }
            ACTION_CONVERSATION_REPLY_DONE -> {
                if (conversationMode && waitingForAiReply) {
                    waitingForAiReply = false
                    beginNextConversationListening()
                }
            }
            ACTION_RESUME, ACTION_START, ACTION_START_FROM_NOTIFICATION -> {
                getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean(PREF_ENABLED, true).apply()
                if (intent?.action == ACTION_START_FROM_NOTIFICATION) {
                    getSharedPreferences("nd_wake_state", MODE_PRIVATE)
                        .edit().putBoolean("auto_start_after_boot", true).apply()
                }
                startForeground(NOTIFICATION_ID, buildNotification("Listening for “Hey ND / Hey Andy”"))
                startListening()
            }
        }
        return START_STICKY
    }

    private fun startListening() {
        if (listening || destroyed) return
        listening = true
        worker = Thread({ runKeywordSpotter() }, "ND-WakeWord").also { it.start() }
    }

    private fun runKeywordSpotter() {
        var localRecorder: AudioRecord? = null
        var localStream: com.k2fsa.sherpa.onnx.OnlineStream? = null
        var failureStage = "Sherpa setup"
        try {
            if (spotter == null) {
                failureStage = "checking Sherpa model assets"
                val modelDir = "sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01"
                val modelConfig = OnlineModelConfig(
                    transducer = OnlineTransducerModelConfig(
                        encoder = "$modelDir/encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx",
                        decoder = "$modelDir/decoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx",
                        joiner = "$modelDir/joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx"
                    ),
                    tokens = "$modelDir/tokens.txt",
                    modelType = "zipformer2"
                )
                val requiredAssets = listOf("encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx", "decoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx", "joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx", "tokens.txt", "keywords.txt")
                val missingAssets = requiredAssets.filter { name ->
                    try { assets.open("$modelDir/$name").close(); false } catch (_: Throwable) { true }
                }
                if (missingAssets.isNotEmpty()) throw IllegalStateException("Missing KWS files: ${missingAssets.joinToString()}")
                val config = KeywordSpotterConfig(
                    featConfig = FeatureConfig(sampleRate = SAMPLE_RATE, featureDim = 80),
                    modelConfig = modelConfig,
                    keywordsFile = "$modelDir/keywords.txt",
                    keywordsScore = 3.0f,
                    keywordsThreshold = 0.7f
                )
                failureStage = "creating Sherpa KeywordSpotter (native runtime/model compatibility)"
                Log.i(TAG, "Initializing Sherpa KWS; required assets present")
                spotter = KeywordSpotter(assetManager = assets, config = config)
                Log.i(TAG, "Sherpa KeywordSpotter initialized successfully")
            }

            failureStage = "creating Sherpa keyword stream"
            localStream = spotter!!.createStream()
            Log.i(TAG, "Sherpa keyword stream created")
            stream = localStream
            val minBytes = AudioRecord.getMinBufferSize(
                SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT
            )
            if (minBytes <= 0) throw IllegalStateException("Android could not prepare the microphone.")
            failureStage = "initializing Android microphone recorder"
            localRecorder = AudioRecord(
                MediaRecorder.AudioSource.MIC,
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                maxOf(minBytes * 2, 6400)
            )
            if (localRecorder.state != AudioRecord.STATE_INITIALIZED) {
                throw IllegalStateException("Android could not initialize the microphone.")
            }
            recorder = localRecorder
            failureStage = "starting microphone recording"
            localRecorder.startRecording()
            failureStage = "running Sherpa keyword detection"

            val buffer = ShortArray(1600)
            while (listening && !destroyed) {
                val count = localRecorder.read(buffer, 0, buffer.size)
                if (count > 0) {
                    val samples = FloatArray(count) { buffer[it] / 32768.0f }
                    localStream.acceptWaveform(samples, SAMPLE_RATE)
                    while (spotter!!.isReady(localStream)) {
                        spotter!!.decode(localStream)
                        val detected = spotter!!.getResult(localStream).keyword
                        if (detected.isNotBlank()) {
                            wakeDetectedAtElapsed = android.os.SystemClock.elapsedRealtime()
                            Log.i(TAG, "Wake phrase detected by KWS; keyword=$detected")
                            wakeScreenForWakeWord()
                            spotter!!.reset(localStream)
                            listening = false
                            speechRequested = true
                            greetingRequested = true
                            conversationMode = true
                            waitingForAiReply = false
                            conversationSpeechStarted = false
                            conversationDeadline = android.os.SystemClock.uptimeMillis() + 40000L
                            mainHandler.removeCallbacks(conversationTimeout)
                            mainHandler.postDelayed(conversationTimeout, 40000L)
                            Log.i(TAG, "Initial 40-second command window started at wake-word detection")
                            showWakeDetected()
                            break
                        }
                    }
                }
            }
        } catch (error: Throwable) {
            val cause = generateSequence(error as Throwable?) { it.cause }.last()
            val reason = cause.message?.take(120) ?: cause.javaClass.simpleName
            Log.e(TAG, "Wake-word engine failed at stage=$failureStage; reason=$reason", error)
            listening = false
            updateNotification("Wake error at $failureStage: $reason. Retry in 3 sec.")
        } finally {
            try { localRecorder?.stop() } catch (_: Throwable) { }
            try { localRecorder?.release() } catch (_: Throwable) { }
            if (recorder === localRecorder) recorder = null
            try { localStream?.release() } catch (_: Throwable) { }
            if (stream === localStream) stream = null
            if (!destroyed && !speechRequested && !greetingRequested && !listening) {
                mainHandler.postDelayed({
                    if (!destroyed && !listening && !speechRequested) {
                        Log.i(TAG, "Restarting wake-word listener after failure/cleanup")
                        updateNotification("WAKE WORD ACTIVE • Listening for Hey Andy / Hey ND")
                        startListening()
                    }
                }, 3000L)
            }
            if (speechRequested && !destroyed) {
                speechRequested = false
                val shouldGreet = greetingRequested
                greetingRequested = false
                mainHandler.post {
                    if (shouldGreet) speakWakeGreeting() else startSpeechRecognition()
                }
            }
        }
    }

    private fun requestSpeechRecognition() {
        if (destroyed || speechRecognizer != null || speechRequested) return
        speechRequested = true
        listening = false
        try { recorder?.stop() } catch (_: Throwable) { }
        val activeWorker = worker
        if (activeWorker == null || !activeWorker.isAlive) {
            speechRequested = false
            mainHandler.post { startSpeechRecognition() }
        }
    }

    // Speech capture is intentionally disabled during wake-word validation.
    // This service's microphone is used only by Sherpa KWS until wake detection
    // is confirmed reliable. After a greeting, return to KWS standby.
    // Speech-to-text remains intentionally disabled while wake detection is being validated.
    // After greeting, return to keyword standby without transcribing ordinary speech.
    private fun startSpeechRecognition() {
        if (destroyed) return
        updateNotification("VOICE ACTIVE • Listening for your message")
        currentSpeechHypothesis = ""
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            updateNotification("VOICE ERROR • Speech recognition unavailable; returning to wake listening")
            mainHandler.postDelayed({ if (!destroyed) startListening() }, 1200)
            return
        }
        releaseSpeechRecognizer()
        val recognizer = SpeechRecognizer.createSpeechRecognizer(this)
        speechRecognizer = recognizer
        recognizer.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) {
                updateNotification("VOICE ACTIVE • Listening; sends after 4 seconds of silence")
            }
            override fun onBeginningOfSpeech() {
                updateNotification("VOICE ACTIVE • Hearing speech; keeping recognized words")
            }
            override fun onRmsChanged(rmsdB: Float) {}
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {
                if (speechBuffer.isNotEmpty() || currentSpeechHypothesis.isNotBlank()) scheduleSpeechDebounce()
                updateNotification("VOICE ACTIVE • Speech ended; waiting 4 seconds for more words")
            }
            override fun onError(error: Int) {
                Log.w(TAG, "SpeechRecognizer error=$error")
                if (speechBuffer.isNotEmpty() || currentSpeechHypothesis.isNotBlank()) {
                    scheduleSpeechDebounce()
                    restartSpeechRecognitionIfNeeded()
                } else if (!destroyed && conversationMode && !waitingForAiReply) {
                    mainHandler.postDelayed({ startSpeechRecognition() }, 700)
                } else if (!destroyed) {
                    updateNotification("VOICE ERROR • No speech heard; wake standby resumes")
                    mainHandler.postDelayed({ if (!destroyed) startListening() }, 1200)
                }
            }
            override fun onResults(results: Bundle?) {
                val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.trim().orEmpty()
                if (text.isNotBlank()) addRecognizedSpeech(text)
                currentSpeechHypothesis = ""
                scheduleSpeechDebounce()
                updateNotification("MESSAGE CAPTURED • Waiting 4 seconds in case you continue")
                restartSpeechRecognitionIfNeeded()
            }
            override fun onPartialResults(partialResults: Bundle?) {
                val text = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.trim().orEmpty()
                if (text.isNotBlank()) {
                    currentSpeechHypothesis = text
                    updateNotification("VOICE ACTIVE • Recognizing: ${text.take(90)}")
                }
            }
            override fun onEvent(eventType: Int, params: Bundle?) {}
        })
        val speechIntent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, java.util.Locale.getDefault().toLanguageTag())
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
            putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, packageName)
        }
        try {
            recognizer.startListening(speechIntent)
            Log.i(TAG, "SpeechRecognizer started; 4s silence auto-send enabled")
        } catch (error: Throwable) {
            Log.e(TAG, "SpeechRecognizer start failed", error)
            releaseSpeechRecognizer()
            updateNotification("VOICE ERROR • Could not start speech recognition")
            mainHandler.postDelayed({ if (!destroyed) startListening() }, 1200)
        }
    }

    private fun addRecognizedSpeech(text: String) {
        val cleaned = text.trim()
        if (cleaned.isEmpty()) return
        val existing = speechBuffer.toString().trim()
        if (existing.isEmpty()) speechBuffer.append(cleaned)
        else if (!existing.endsWith(cleaned, ignoreCase = true)) speechBuffer.append(" ").append(cleaned)
        Log.i(TAG, "Speech segment appended; total chars=${speechBuffer.length}")
    }

    private fun restartSpeechRecognitionIfNeeded() {
        if (destroyed || waitingForAiReply || speechFinalizing || !conversationMode) return
        mainHandler.postDelayed({
            if (!destroyed && conversationMode && !waitingForAiReply && !speechFinalizing) {
                releaseSpeechRecognizer()
                startSpeechRecognition()
            }
        }, 250)
    }

    private fun scheduleSpeechDebounce() {
        mainHandler.removeCallbacks(speechDebounce)
        mainHandler.postDelayed(speechDebounce, 4000L)
        Log.i(TAG, "Speech buffer quiet timer reset to 4000ms")
    }

    private fun finalizeBufferedSpeech() {
        if (destroyed || speechFinalizing || (speechBuffer.isEmpty() && currentSpeechHypothesis.isBlank())) return
        if (currentSpeechHypothesis.isNotBlank()) addRecognizedSpeech(currentSpeechHypothesis)
        currentSpeechHypothesis = ""
        speechFinalizing = true
        mainHandler.removeCallbacks(speechDebounce)
        releaseSpeechRecognizer()
        val combinedText = speechBuffer.toString().trim()
        speechBuffer.clear()
        speechFinalizing = false
        if (combinedText.isEmpty()) return

        if (conversationMode) {
            waitingForAiReply = true
            conversationSpeechStarted = false
            conversationDeadline = 0L
            mainHandler.removeCallbacks(conversationTimeout)
        }
        Log.i(TAG, "Speech buffer finalized after 4000ms quiet; chars=${combinedText.length}")
        updateNotification("MESSAGE SENT • Your speech was sent to ND; preparing response")
        sendBroadcast(Intent(ACTION_SPEECH_RESULT).setPackage(packageName)
            .putExtra(EXTRA_SPEECH_TEXT, combinedText))
    }

    private fun beginNextConversationListening() {
        if (!conversationMode || destroyed || waitingForAiReply) return
        conversationSpeechStarted = false
        conversationDeadline = android.os.SystemClock.uptimeMillis() + 40000L
        mainHandler.removeCallbacks(conversationTimeout)
        mainHandler.postDelayed(conversationTimeout, 40000L)
        updateNotification("ND has replied. You can speak another command for 40 seconds.")
        startSpeechRecognition()
    }

    private fun handleConversationTimeout() {
        if (!conversationMode || waitingForAiReply || destroyed) return
        val remaining = conversationDeadline - android.os.SystemClock.uptimeMillis()
        if (remaining <= 0L) {
            Log.i(TAG, "40-second command window expired; returning to Hey ND wake-word mode")
            finishConversationAndResumeWakeWord()
        } else {
            mainHandler.postDelayed(conversationTimeout, remaining)
        }
    }

    private fun finishConversationAndResumeWakeWord() {
        if (!conversationMode || destroyed) return
        conversationMode = false
        waitingForAiReply = false
        conversationDeadline = 0L
        conversationSpeechStarted = false
        mainHandler.removeCallbacks(conversationTimeout)
        mainHandler.removeCallbacks(speechDebounce)
        speechBuffer.clear()
        currentSpeechHypothesis = ""
        speechFinalizing = false
        speechRequested = false
        greetingRequested = false
        releaseSpeechRecognizer()
        updateNotification("Conversation ended. Listening for “Hey ND / Hey Andy”...")
        mainHandler.postDelayed({
            if (!destroyed && !conversationMode) startListening()
        }, 500)
    }

    private fun speakWakeGreeting() {
        if (destroyed) return
        val sinceWake = if (wakeDetectedAtElapsed > 0L) android.os.SystemClock.elapsedRealtime() - wakeDetectedAtElapsed else -1L
        Log.i(TAG, "speakWakeGreeting called; ttsReady=$greetingTtsReady ttsExists=${greetingTts != null} pending=$greetingPending msSinceWake=$sinceWake")
        val tts = greetingTts
        if (!greetingTtsReady || tts == null) {
            greetingPending = true
            updateNotification("“Hey ND / Hey Andy” heard. Preparing ND's greeting...")
            return
        }
        greetingPending = false
        updateNotification("ND is greeting you...")
        try {
            val result = tts.speak(
                "I'm here, sir. How can I help?",
                TextToSpeech.QUEUE_FLUSH,
                null,
                "nd-wake-greeting"
            )
            if (result == TextToSpeech.ERROR) {
                Log.e(TAG, "Android TTS rejected the wake greeting")
                startListening()
            }
        } catch (error: Throwable) {
            Log.e(TAG, "Could not speak wake greeting", error)
            startListening()
        }
    }

    private fun wakeScreenForWakeWord() {
        try {
            val powerManager = getSystemService(POWER_SERVICE) as PowerManager
            val wakeLock = powerManager.newWakeLock(
                PowerManager.SCREEN_BRIGHT_WAKE_LOCK or
                    PowerManager.ACQUIRE_CAUSES_WAKEUP or
                    PowerManager.ON_AFTER_RELEASE,
                "NDPersonalAI:WakeWordScreen"
            )
            wakeLock.setReferenceCounted(false)
            wakeLock.acquire(8000L)
            screenWakeLock = wakeLock
            Log.i(TAG, "Screen wake lock acquired after wake phrase")
            mainHandler.postDelayed({
                try {
                    if (wakeLock.isHeld) wakeLock.release()
                } catch (error: Throwable) {
                    Log.w(TAG, "Could not release screen wake lock", error)
                }
                if (screenWakeLock === wakeLock) screenWakeLock = null
            }, 8000L)
        } catch (error: Throwable) {
            Log.e(TAG, "Could not wake screen after wake phrase", error)
        }
    }

    private fun showWakeDetected() {
        updateNotification("WAKE WORD DETECTED • ND greeting you; microphone command capture starting next")
        sendBroadcast(Intent(ACTION_WAKE_WORD).setPackage(packageName))
    }

    private fun pauseListening() {
        listening = false
        try { recorder?.stop() } catch (_: Throwable) { }
        updateNotification("Wake-word listening is paused.")
    }

    private fun releaseSpeechRecognizer() {
        val current = speechRecognizer
        speechRecognizer = null
        if (current != null) {
            try { current.cancel() } catch (_: Throwable) { }
            try { current.destroy() } catch (_: Throwable) { }
        }
    }

    private fun stopWakeService() {
        destroyed = true
        listening = false
        speechRequested = false
        mainHandler.removeCallbacks(speechDebounce)
        speechBuffer.clear()
        try { recorder?.stop() } catch (_: Throwable) { }
        releaseSpeechRecognizer()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun buildNotification(message: String): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            putExtra(EXTRA_OPEN_VOICE, true)
            addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val openPending = PendingIntent.getActivity(
            this, 7311, openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val startIntent = Intent(this, MainActivity::class.java).apply {
            putExtra(EXTRA_START_WAKE_FROM_NOTIFICATION, true)
            addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val startPending = PendingIntent.getActivity(
            this, 7313, startIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val stopIntent = Intent(this, NDWakeWordService::class.java).setAction(ACTION_STOP)
        val stopPending = PendingIntent.getService(
            this, 7312, stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val modelStatus = getSharedPreferences("nd_model_state", MODE_PRIVATE)
            .getString("model_status", "Status unknown") ?: "Status unknown"
        val expandedStatus = "AI model: $modelStatus\nHey ND: $message"
        return Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle("ND Personal AI • Model: $modelStatus")
            .setContentText(message)
            .setStyle(Notification.BigTextStyle().bigText(expandedStatus))
            .setSubText("AI model: $modelStatus")
            .setContentIntent(openPending)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .addAction(Notification.Action.Builder(null, "START HEY ND", startPending).build())
            .addAction(Notification.Action.Builder(null, "Stop", stopPending).build())
            .build()
    }

    private fun updateNotification(message: String) {
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(NOTIFICATION_ID, buildNotification(message))
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID, "ND wake-word listening", NotificationManager.IMPORTANCE_LOW
            )
            channel.description = "Shows when ND is listening for its wake phrase."
            (getSystemService(NOTIFICATION_SERVICE) as NotificationManager)
                .createNotificationChannel(channel)
        }
    }

    override fun onDestroy() {
        destroyed = true
        listening = false
        speechRequested = false
        conversationMode = false
        waitingForAiReply = false
        mainHandler.removeCallbacksAndMessages(null)
        speechBuffer.clear()
        releaseSpeechRecognizer()
        try { screenWakeLock?.let { if (it.isHeld) it.release() } } catch (_: Throwable) { }
        screenWakeLock = null
        try { greetingTts?.stop() } catch (_: Throwable) { }
        try { greetingTts?.shutdown() } catch (_: Throwable) { }
        greetingTts = null
        try { recorder?.stop() } catch (_: Throwable) { }
        try { stream?.release() } catch (_: Throwable) { }
        try { spotter?.release() } catch (_: Throwable) { }
        recorder = null
        stream = null
        spotter = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
