package com.portableai.portable_ai_flutter

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log

/** Restores ND's opt-in resident model and background voice after boot where Android permits. */
class NdBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != Intent.ACTION_BOOT_COMPLETED) return

        val modelPrefs = context.getSharedPreferences(NdResidentAiService.PREFS, Context.MODE_PRIVATE)
        val modelPath = modelPrefs.getString(NdResidentAiService.KEY_MODEL_PATH, null)
        if (!modelPath.isNullOrBlank()) {
            try {
                val residentIntent = Intent(context, NdResidentAiService::class.java)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(residentIntent)
                else context.startService(residentIntent)
            } catch (t: Throwable) {
                Log.e("ND_RESIDENT_AI", "Could not start resident AI service after boot", t)
            }
        }

        val voicePrefs = context.getSharedPreferences(NdWakeVoiceService.PREFS, Context.MODE_PRIVATE)
        if (voicePrefs.getBoolean(NdWakeVoiceService.KEY_ENABLED, false)) {
            try {
                val voiceIntent = Intent(context, NdWakeVoiceService::class.java).apply {
                    action = NdWakeVoiceService.ACTION_START
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(voiceIntent)
                else context.startService(voiceIntent)
            } catch (t: Throwable) {
                // Android 14+ restricts starting microphone foreground services directly at boot.
                Log.e("ND_BACKGROUND_VOICE", "Boot restore blocked by Android microphone FGS restrictions; start ND once after boot", t)
            }
        }
    }
}
