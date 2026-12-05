import 'dart:io';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

/// Android/iOS system speech recognition and text-to-speech for ND.
class NdVoiceService {
  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();
  bool _speechInitialized = false;
  bool _ttsInitialized = false;
  Future<void>? _initializingTts;

  Future<bool> initializeSpeech() async {
    if (!Platform.isAndroid && !Platform.isIOS) return false;
    if (_speechInitialized) return true;
    _speechInitialized = await _speech.initialize(
      onStatus: (_) {},
      onError: (_) {},
    );
    return _speechInitialized;
  }

  Future<bool> initializeTts() async {
    if (!Platform.isAndroid && !Platform.isIOS) return false;
    if (_ttsInitialized) return true;
    if (_initializingTts != null) {
      await _initializingTts;
      return _ttsInitialized;
    }
    _initializingTts = () async {
      try {
        // TTS is independent of microphone/speech-recognition permission.
        await _tts.awaitSpeakCompletion(true);
        await _tts.setVolume(1.0);
        await _tts.setSpeechRate(0.48);
        await _tts.setPitch(1.0);
        var languageSet = false;
        for (final language in ['en-NG', 'en-US', 'en']) {
          try {
            final result = await _tts.setLanguage(language);
            if (result == 1 || result == 'success' || result == null) {
              languageSet = true;
              break;
            }
          } catch (_) {}
        }
        if (!languageSet) {
          // Keep the platform's default voice if language selection is unavailable.
        }
        _ttsInitialized = true;
      } catch (_) {
        _ttsInitialized = false;
      }
    }();
    await _initializingTts;
    _initializingTts = null;
    return _ttsInitialized;
  }

  Future<bool> initialize() async {
    await initializeTts();
    await initializeSpeech();
    return _ttsInitialized;
  }

  bool get isListening => _speech.isListening;

  Future<bool> startListening({
    required void Function(String text, bool isFinal) onResult,
  }) async {
    if (!await initializeSpeech()) return false;
    await _speech.listen(
      listenFor: const Duration(seconds: 45),
      pauseFor: const Duration(seconds: 4),
      onResult: (result) => onResult(result.recognizedWords.trim(), result.finalResult),
      listenOptions: stt.SpeechListenOptions(
        cancelOnError: true,
        partialResults: true,
        listenMode: stt.ListenMode.dictation,
      ),
    );
    return _speech.isListening;
  }

  Future<void> stopListening() async {
    if (_speech.isListening) await _speech.stop();
  }

  String cleanSpeech(String text) => text
      .replaceAll(RegExp(r'```[\s\S]*?```'), ' code omitted ')
      .replaceAll(RegExp(r'!\[([^\]]*)\]\([^)]*\)'), r'$1')
      .replaceAll(RegExp(r'\[([^\]]+)\]\(([^)]+)\)'), r'$1')
      .replaceAll(RegExp(r'https?://\S+'), ' link ')
      .replaceAll(RegExp(r'^\s{0,3}#{1,6}\s*', multiLine: true), '')
      .replaceAll(RegExp(r'[*_~]{1,3}'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  Future<bool> speak(String text) async {
    if (!await initializeTts()) return false;
    final clean = cleanSpeech(text);
    if (clean.isEmpty) return false;
    try {
      await _tts.stop();
      await _tts.speak(clean);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> stopSpeaking() async => _tts.stop();

  Future<void> dispose() async {
    await stopListening();
    await stopSpeaking();
  }
}
