package com.portableai.portable_ai_flutter

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.embedding.engine.loader.FlutterLoader
import io.flutter.plugins.GeneratedPluginRegistrant
import io.flutter.plugin.common.MethodChannel
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject

/**
 * Persistent Android foreground voice assistant.
 * Wake detection and the 4-second command silence window are service-owned,
 * so they do not depend on the Flutter HomeScreen remaining mounted.
 */
class NdWakeVoiceService : Service() {
    private val main = Handler(Looper.getMainLooper())
    private var wakeEngine: FlutterEngine? = null
    private var sherpaChannel: MethodChannel? = null
    private var recognizer: SpeechRecognizer? = null
    private var tts: TextToSpeech? = null
    private var commandMode = false
    private var commandText = ""
    private var restarting = false
    private var cooldown = false
    private var backgroundDartReady = false
    private var silenceTimer: Runnable? = null
    private var commandSessionTimer: Runnable? = null
    private var cooldownTimer: Runnable? = null
    private var recognizerListening = false

    private fun recordWakeDiagnostic(message: String) {
        val prefs = getSharedPreferences(PREFS, MODE_PRIVATE)
        val old = prefs.getString(KEY_DIAGNOSTICS, "").orEmpty()
        val line = "${System.currentTimeMillis()}: $message"
        prefs.edit().putString(KEY_DIAGNOSTICS, (old + line + "\n").takeLast(8000)).apply()
        Log.i(TAG, message)
    }

    override fun onCreate() {
        super.onCreate()
        recordWakeDiagnostic("Service onCreate")
        createChannel()
        startForeground(NOTIFICATION_ID, notification("Wake phrase standby • listening in background"))
        tts = TextToSpeech(applicationContext) { status ->
            if (status == TextToSpeech.SUCCESS) {
                tts?.language = Locale("en", "NG")
                tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) {}
                    override fun onDone(utteranceId: String?) {
                        if (utteranceId == "nd_wake_greeting") {
                            main.post { startCommandListening() }
                        }
                        if (utteranceId == "nd_voice_answer") {
                            main.post {
                                cooldownTimer?.let { main.removeCallbacks(it) }
                                cooldownTimer = null
                                cooldown = false
                                resumeSherpa()
                            }
                        }
                    }
                    @Deprecated("Deprecated in Android API")
                    override fun onError(utteranceId: String?) {
                        if (utteranceId == "nd_wake_greeting") {
                            main.post { startCommandListening() }
                        }
                        if (utteranceId == "nd_voice_answer") {
                            main.postDelayed({
                                cooldownTimer?.let { main.removeCallbacks(it) }
                                cooldownTimer = null
                                cooldown = false
                                resumeSherpa()
                            }, 1500)
                        }
                    }
                })
            } else Log.w(TAG, "TTS initialization status=$status")
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean(KEY_ENABLED, false).apply()
            stopSelf()
            return START_NOT_STICKY
        }
        getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean(KEY_ENABLED, true).apply()
        recordWakeDiagnostic("Service onStartCommand; action=${intent?.action}")
        startSherpaBackgroundEngine()
        return START_STICKY
    }

    private fun startSherpaBackgroundEngine() {
        if (wakeEngine != null) {
            sherpaChannel?.invokeMethod("resumeSherpa", null)
            return
        }
        try {
            // Reuse Flutter's process-wide loader. A second standalone loader can
            // disagree with the loader already initialized by the foreground engine.
            val loader = FlutterInjector.instance().flutterLoader()
            recordWakeDiagnostic("Shared FlutterLoader initialization starting")
            loader.startInitialization(applicationContext)
            loader.ensureInitializationComplete(applicationContext, null)
            recordWakeDiagnostic("Shared FlutterLoader ready; creating isolated FlutterEngine")
            // Disable automatic registration so GeneratedPluginRegistrant runs exactly once.
            val engine = FlutterEngine(applicationContext, null, false)
            recordWakeDiagnostic("FlutterEngine created; registering generated plugins once")
            GeneratedPluginRegistrant.registerWith(engine)
            recordWakeDiagnostic("Generated plugins registered; creating background channel")
            val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "nd_sherpa_background")
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "checkMicrophonePermission" -> {
                        val granted = checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) ==
                            android.content.pm.PackageManager.PERMISSION_GRANTED
                        recordWakeDiagnostic("Native RECORD_AUDIO permission check from background Flutter engine: granted=$granted")
                        result.success(granted)
                    }
                    "wakeDetected" -> {
                        Log.i(TAG, "Sherpa reported a wake phrase")
                        main.post { enterCommandMode() }
                        result.success(true)
                    }
                    "backgroundDartBooted" -> {
                        recordWakeDiagnostic("Dart entrypoint reached; setting up wake service")
                        updateNotification("ND wake Dart started • preparing detector")
                        result.success(true)
                    }
                    "backgroundDartError" -> {
                        val detail = call.argument<String>("detail") ?: "No Dart error details"
                        recordWakeDiagnostic("DART ENTRYPOINT ERROR: $detail")
                        updateNotification("Wake Dart error • open ND App Logs")
                        result.success(true)
                    }
                    "sherpaBackgroundReady" -> {
                        backgroundDartReady = true
                        recordWakeDiagnostic("Dart handshake received; requesting Sherpa start")
                        Log.i(TAG, "Background Sherpa Dart channel is ready; starting detector")
                        main.post {
                            if (!commandMode) {
                                updateNotification("Starting Sherpa detector and microphone…")
                                channel.invokeMethod("startSherpa", null)
                            }
                        }
                        result.success(true)
                    }
                    "sherpaStatus" -> {
                        val listening = call.argument<Boolean>("listening") ?: false
                        val status = call.argument<String>("status") ?: "Sherpa status unavailable"
                        Log.i(TAG, "Sherpa status: listening=$listening, message=$status")
                        main.post {
                            updateNotification(
                                if (listening) "Sherpa offline standby • say a wake phrase"
                                else "Wake detector not ready • $status"
                            )
                        }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
            wakeEngine = engine
            sherpaChannel = channel
            backgroundDartReady = false
            recordWakeDiagnostic("Executing Dart entrypoint package:portable_ai_flutter/nd_wake_background.dart#ndWakeBackgroundMain")
            engine.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(
                    loader.findAppBundlePath(),
                    "package:portable_ai_flutter/nd_wake_background.dart",
                    "ndWakeBackgroundMain"
                )
            )
            updateNotification("Initializing Sherpa offline wake detector…")
            // If the Dart isolate crashes before installing its channel handler,
            // surface that handshake failure instead of leaving a false "initializing"
            // notification forever. This does not claim the detector is listening.
            main.postDelayed({
                if (wakeEngine === engine && !backgroundDartReady && !commandMode) {
                    recordWakeDiagnostic("TIMEOUT: Dart isolate did not send sherpaBackgroundReady within 20 seconds")
                    updateNotification("Wake startup stalled • Dart handshake missing; open ND App Log")
                }
            }, 20_000)
            // Dart calls sherpaBackgroundReady once its method handler is installed.
        } catch (t: Throwable) {
            recordWakeDiagnostic("NATIVE ENGINE START ERROR: ${Log.getStackTraceString(t)}")
            updateNotification("Sherpa wake engine failed • open ND to retry")
        }
    }

    private fun resumeSherpa() {
        commandMode = false
        if (wakeEngine == null) {
            startSherpaBackgroundEngine()
        } else {
            updateNotification("Returning to Sherpa offline wake standby")
            sherpaChannel?.invokeMethod("resumeSherpa", null)
        }
    }

    private fun createRecognizer() {
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            updateNotification("Speech recognition is unavailable on this phone")
            stopSelf()
            return
        }
        recognizer = SpeechRecognizer.createSpeechRecognizer(this)
        recognizer?.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(params: android.os.Bundle?) {
                recognizerListening = true
                recordWakeDiagnostic("Speech recognizer ready; waiting for command audio")
                updateNotification("ND is listening • speak your command now")
            }
            override fun onBeginningOfSpeech() {
                recordWakeDiagnostic("Speech recognizer detected speech onset")
                if (commandMode) resetSilenceTimer()
            }
            override fun onRmsChanged(rmsdB: Float) {
                if (commandMode && rmsdB > 2.0f) {
                    resetSilenceTimer()
                }
            }
            override fun onBufferReceived(buffer: ByteArray?) {
                if (commandMode && buffer != null && buffer.isNotEmpty()) {
                    recordWakeDiagnostic("SpeechRecognizer audio buffer received; bytes=${buffer.size}")
                }
            }
            override fun onEndOfSpeech() {
                recordWakeDiagnostic("SpeechRecognizer end-of-speech callback")
                if (commandMode) resetSilenceTimer()
            }
            override fun onError(error: Int) {
                recognizerListening = false
                recordWakeDiagnostic("SpeechRecognizer error=$error (${speechErrorName(error)}); retrying while command window remains open")
                if (!cooldown && commandMode) scheduleRestart(500)
            }
            override fun onResults(results: android.os.Bundle?) {
                recognizerListening = false
                val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()
                recordWakeDiagnostic("SpeechRecognizer final result received; characters=${text.length}; empty=${text.isBlank()}")
                handleRecognized(text)
                if (!cooldown && commandMode) scheduleRestart(350)
            }
            override fun onPartialResults(partialResults: android.os.Bundle?) {
                val text = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()
                if (commandMode && text.isNotBlank()) {
                    commandText = mergeTranscript(commandText, text)
                    recordWakeDiagnostic("SpeechRecognizer partial result received; characters=${text.length}")
                    resetSilenceTimer()
                    updateNotification("ND is capturing your command…")
                }
            }
            override fun onEvent(eventType: Int, params: android.os.Bundle?) {}
        })
    }

    private fun recognizerIntent(): Intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
        putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        // en-NG is not installed/supported by many Android speech providers.
        // Use broadly supported English recognition for spoken phone commands.
        putExtra(RecognizerIntent.EXTRA_LANGUAGE, "en-US")
        putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, "en-US")
        putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
        // Some devices do not have an offline en-NG recognition pack.
        putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, false)
        putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
        putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, packageName)
    }

    private fun startCommandListening() {
        if (cooldown || !commandMode || recognizerListening) return
        if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) !=
            android.content.pm.PackageManager.PERMISSION_GRANTED) {
            recordWakeDiagnostic("Cannot start command recognizer: RECORD_AUDIO permission is not granted")
            updateNotification("Microphone permission missing • open ND Settings")
            return
        }
        try {
            if (recognizer == null) createRecognizer()
            recognizer?.startListening(recognizerIntent())
            recognizerListening = true
            recordWakeDiagnostic("SpeechRecognizer startListening requested")
            updateNotification("ND is starting command recognition…")
        } catch (t: Throwable) {
            recognizerListening = false
            recordWakeDiagnostic("SpeechRecognizer startListening failed: ${Log.getStackTraceString(t)}")
            scheduleRestart(1200)
        }
    }

    private fun speechErrorName(error: Int): String = when (error) {
        SpeechRecognizer.ERROR_AUDIO -> "AUDIO"
        SpeechRecognizer.ERROR_CLIENT -> "CLIENT"
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "PERMISSION"
        SpeechRecognizer.ERROR_NETWORK -> "NETWORK"
        SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "NETWORK_TIMEOUT"
        SpeechRecognizer.ERROR_NO_MATCH -> "NO_MATCH"
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "BUSY"
        SpeechRecognizer.ERROR_SERVER -> "SERVER"
        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "SPEECH_TIMEOUT"
        else -> "UNKNOWN"
    }

    private fun handleRecognized(text: String) {
        if (text.isBlank()) {
            recordWakeDiagnostic("SpeechRecognizer returned an empty final transcript")
            return
        }
        if (commandMode) {
            commandText = mergeTranscript(commandText, text)
            recordWakeDiagnostic("Command transcript updated; total characters=${commandText.length}")
            updateNotification("ND received your command • sending to local AI")
            resetSilenceTimer()
        }
    }

    private fun isWakePhrase(text: String): Boolean {
        val normalized = text.lowercase(Locale.ROOT)
            .replace(Regex("[^a-z0-9 ]"), " ")
            .replace(Regex("\\s+"), " ").trim()
        return listOf(
            "hey andy", "hey nd", "hey n d", "hey and the", "hey indeed",
            "nd are you there"
        ).any { normalized.contains(it) }
    }

    private fun enterCommandMode() {
        if (commandMode || cooldown) return
        commandMode = true
        commandText = ""
        recognizerListening = false
        try { recognizer?.cancel() } catch (_: Throwable) {}
        recordWakeDiagnostic("Wake phrase accepted; entering 30-second command window")
        updateNotification("Wake detected • ND is greeting you")
        // Wait for the greeting to finish so ND does not recognize its own voice.
        val spoken = tts?.speak(
            "I am here sir, how can I help?",
            TextToSpeech.QUEUE_FLUSH,
            null,
            "nd_wake_greeting"
        ) ?: TextToSpeech.ERROR
        if (spoken != TextToSpeech.SUCCESS) {
            main.postDelayed({ startCommandListening() }, 1200)
        } else {
            // Fallback if this device's TTS engine omits its completion callback.
            main.postDelayed({ startCommandListening() }, 3500)
        }
        commandSessionTimer?.let { main.removeCallbacks(it) }
        val timeout = Runnable {
            if (commandMode && !cooldown) {
                recordWakeDiagnostic("30-second command window expired; captured=${commandText.isNotBlank()}")
                if (commandText.isBlank()) {
                    commandMode = false
                    try { recognizer?.cancel() } catch (_: Throwable) {}
                    recognizerListening = false
                    resumeSherpa()
                } else {
                    finishCommand()
                }
            }
        }
        commandSessionTimer = timeout
        main.postDelayed(timeout, 30_000)
    }

    private fun resetSilenceTimer() {
        silenceTimer?.let { main.removeCallbacks(it) }
        val task = Runnable { finishCommand() }
        silenceTimer = task
        main.postDelayed(task, 4000)
    }

    private fun finishCommand() {
        commandSessionTimer?.let { main.removeCallbacks(it) }
        commandSessionTimer = null
        silenceTimer?.let { main.removeCallbacks(it) }
        silenceTimer = null
        if (!commandMode || commandText.isBlank()) {
            commandMode = false
            commandText = ""
            resumeSherpa()
            return
        }
        val prompt = commandText.trim()
        recordWakeDiagnostic("Sending captured command to ND native model; characters=${prompt.length}")
        commandMode = false
        commandText = ""
        recognizerListening = false
        cooldown = true
        try { recognizer?.cancel() } catch (_: Throwable) {}
        updateNotification("ND is processing your voice command")
        Thread {
            val prefs = getSharedPreferences(NdResidentAiService.PREFS, MODE_PRIVATE)
            val modelPath = prefs.getString(NdResidentAiService.KEY_MODEL_PATH, null)
            var answer = ""
            try {
                if (modelPath.isNullOrBlank()) {
                    answer = "Please open ND and load your local model first."
                } else {
                    val result = NdNativeRuntime.runSerialized {
                        if (!NdNativeRuntime.isLoadedFrom(modelPath)) {
                            val init = NdNativeRuntime.engine.initialize()
                            if (init != 0) return@runSerialized "ND engine initialization failed: $init"
                            val loaded = NdNativeRuntime.engine.loadModel(modelPath)
                            if (loaded != 0) return@runSerialized "ND model loading failed: $loaded"
                            NdNativeRuntime.markLoaded(modelPath)
                        }
                        NdNativeRuntime.engine.generate(prompt, 160)
                    }
                    answer = result.orEmpty()
                }
            } catch (t: Throwable) {
                Log.e(TAG, "Background voice inference failed", t)
                answer = "Sorry sir, I could not process that command in the background."
            }
            main.post {
                saveVoiceExchange(prompt, answer)
                updateNotification("Command answered • saved to ND chat • returning to Hey Andy standby after speech")
                val spoken = tts?.speak(answer, TextToSpeech.QUEUE_FLUSH, null, "nd_voice_answer")
                if (spoken != TextToSpeech.SUCCESS) {
                    main.postDelayed({
                        cooldown = false
                        resumeSherpa()
                    }, 1500)
                }
                // Safety fallback in case Android TTS never delivers its completion callback.
                val task = Runnable {
                    cooldown = false
                    resumeSherpa()
                }
                cooldownTimer = task
                main.postDelayed(task, 60_000)
            }
        }.start()
    }

    private fun saveVoiceExchange(prompt: String, answer: String) {
        try {
            val prefs = getSharedPreferences(PREFS, MODE_PRIVATE)
            val queue = JSONArray(prefs.getString(KEY_PENDING_EXCHANGES, "[]").orEmpty())
            queue.put(JSONObject().put("id", System.currentTimeMillis().toString())
                .put("command", prompt).put("answer", answer)
                .put("timestamp", System.currentTimeMillis()))
            while (queue.length() > 20) queue.remove(0)
            prefs.edit().putString(KEY_PENDING_EXCHANGES, queue.toString()).apply()
            recordWakeDiagnostic("Background exchange saved for chat sync; queue size " + queue.length())
        } catch (t: Throwable) {
            recordWakeDiagnostic("Could not persist background exchange: " + t.message)
        }
    }

    private fun mergeTranscript(base: String, next: String): String {
        val clean = next.trim()
        if (clean.isEmpty()) return base
        if (base.isBlank()) return clean
        if (base.equals(clean, ignoreCase = true) || base.endsWith(clean, ignoreCase = true)) return base
        if (clean.startsWith(base, ignoreCase = true)) return clean
        if (base.contains(clean, ignoreCase = true)) return base
        return "$base $clean"
    }

    private fun scheduleRestart(delay: Long) {
        if (restarting || cooldown || !commandMode) return
        restarting = true
        main.postDelayed({
            restarting = false
            if (commandMode && !cooldown) {
                try { recognizer?.cancel() } catch (_: Throwable) {}
                recognizerListening = false
                startCommandListening()
            }
        }, delay)
    }

    private fun updateNotification(message: String) {
        getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, notification(message))
    }

    private fun notification(message: String): Notification {
        val launch = Intent(this, MainActivity::class.java)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        val pending = PendingIntent.getActivity(this, 0, launch, flags)
        return if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, CHANNEL_ID).setSmallIcon(android.R.drawable.ic_btn_speak_now)
                .setContentTitle("ND • Background Voice").setContentText(message)
                .setContentIntent(pending).setOngoing(true).setOnlyAlertOnce(true).build()
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this).setSmallIcon(android.R.drawable.ic_btn_speak_now)
                .setContentTitle("ND • Background Voice").setContentText(message)
                .setContentIntent(pending).setOngoing(true).setOnlyAlertOnce(true).build()
        }
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            val channel = NotificationChannel(CHANNEL_ID, "ND Background Voice", NotificationManager.IMPORTANCE_LOW)
            channel.description = "Persistent notification for wake-word standby and voice commands"
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }

    override fun onDestroy() {
        silenceTimer?.let { main.removeCallbacks(it) }
        commandSessionTimer?.let { main.removeCallbacks(it) }
        cooldownTimer?.let { main.removeCallbacks(it) }
        try { recognizer?.destroy() } catch (_: Throwable) {}
        recognizer = null
        try { tts?.stop(); tts?.shutdown() } catch (_: Throwable) {}
        tts = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        const val TAG = "ND_BACKGROUND_VOICE"
        const val PREFS = "nd_background_voice"
        const val KEY_ENABLED = "enabled"
        const val KEY_DIAGNOSTICS = "wake_diagnostics"
        const val KEY_PENDING_EXCHANGES = "pending_chat_exchanges"
        const val CHANNEL_ID = "nd_background_voice"
        const val NOTIFICATION_ID = 7412
        const val ACTION_START = "com.portableai.nd.BACKGROUND_VOICE_START"
        const val ACTION_STOP = "com.portableai.nd.BACKGROUND_VOICE_STOP"
    }
}
