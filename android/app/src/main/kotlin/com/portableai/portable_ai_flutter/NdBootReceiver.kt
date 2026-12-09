package com.portableai.portable_ai_flutter

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log

/** Restores the last selected local GGUF model after Android completes boot. */
class NdBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != Intent.ACTION_BOOT_COMPLETED) return
        val prefs = context.getSharedPreferences(NdResidentAiService.PREFS, Context.MODE_PRIVATE)
        val path = prefs.getString(NdResidentAiService.KEY_MODEL_PATH, null)
        if (path.isNullOrBlank()) {
            Log.i("ND_RESIDENT_AI", "No saved model path; skipping boot restore")
            return
        }
        val serviceIntent = Intent(context, NdResidentAiService::class.java)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(serviceIntent)
            else context.startService(serviceIntent)
        } catch (t: Throwable) {
            Log.e("ND_RESIDENT_AI", "Could not start resident AI service after boot", t)
        }
    }

        // Wake/voice service is opt-in and independent from the local model resident service.
        val voicePrefs = context.getSharedPreferences(NdWakeVoiceService.PREFS, Context.MODE_PRIVATE)
        if (voicePrefs.getBoolean(NdWakeVoiceService.KEY_ENABLED, false)) {
            try {
                val voiceIntent = Intent(context, NdWakeVoiceService::class.java).apply {
                    action = NdWakeVoiceService.ACTION_START
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(voiceIntent)
                else context.startService(voiceIntent)
            } catch (t: Throwable) {
                Log.e("ND_BACKGROUND_VOICE", "Boot restore blocked by Android background microphone restrictions; user may need to start it from ND", t)
            }
        }
    }
}
