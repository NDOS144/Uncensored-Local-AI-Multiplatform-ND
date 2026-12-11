import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

/// Android/iOS system speech recognition and text-to-speech for ND.
class NdVoiceService {
  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();
  bool _speechInitialized = false;
  bool _ttsInitialized = false;
  Future<void>? _initializingTts;
  String _streamSpeechBuffer = '';
  Future<void> _speechQueue = Future<void>.value();

  Future<bool> initializeSpeech() async {
    if (!Platform.isAndroid && !Platform.isIOS) return false;
    if (_speechInitialized) return true;
    _speechInitialized = await _speech.initialize(
      onStatus: (status) {
        // Surface platform state for debugging rather than silently swallowing it.
        debugPrint('ND speech recognition status: $status');
      },
      onError: (error) {
        debugPrint('ND speech recognition error: ${error.errorMsg}; permanent=${error.permanent}');
      },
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
      onResult: (result) {
        final recognized = result.recognizedWords.trim();
        debugPrint('ND speech result: chars=${recognized.length}; final=${result.finalResult}');
        if (recognized.isNotEmpty) onResult(recognized, result.finalResult);
      },
      listenOptions: stt.SpeechListenOptions(
        cancelOnError: false,
        partialResults: true,
        listenMode: stt.ListenMode.dictation,
      ),
    );
    // speech_to_text's isListening flag is updated asynchronously by Android's
    // status callback. Returning it immediately can falsely report startup
    // failure and make HomeScreen discard all transcript callbacks.
    return true;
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


  void beginStreamingSpeech() { _streamSpeechBuffer = ''; }

  void addStreamingText(String text) {
    _streamSpeechBuffer += text;
    while (true) {
      final match = RegExp(r'^[\s\S]*?[.!?;:](?:\s|$)').firstMatch(_streamSpeechBuffer);
      if (match != null && match.end > 0) {
        final phrase = _streamSpeechBuffer.substring(0, match.end).trim();
        _streamSpeechBuffer = _streamSpeechBuffer.substring(match.end);
        _queuePhrase(phrase);
        continue;
      }
      // Don't wait for a complete sentence: speak a short, readable clause
      // as soon as enough streamed words arrive, while keeping sentence breaks
      // preferred for natural prosody.
      if (_streamSpeechBuffer.length >= 48) {
        var split = _streamSpeechBuffer.lastIndexOf(RegExp(r'[,;:]'), 47);
        if (split < 28) split = _streamSpeechBuffer.lastIndexOf(' ', 47);
        if (split >= 28) {
          final phrase = _streamSpeechBuffer.substring(0, split).trim();
          _streamSpeechBuffer = _streamSpeechBuffer.substring(split + 1);
          if (phrase.isNotEmpty) _queuePhrase(phrase);
          continue;
        }
      }
      break;
    }
  }

  Future<void> finishStreamingSpeech() async {
    final rest = _streamSpeechBuffer.trim();
    _streamSpeechBuffer = '';
    if (rest.isNotEmpty) _queuePhrase(rest);
    await _speechQueue;
  }

  void _queuePhrase(String phrase) {
    final clean = cleanSpeech(phrase);
    if (clean.isEmpty) return;
    _speechQueue = _speechQueue.then((_) async {
      if (await initializeTts()) await _tts.speak(clean);
    }).catchError((_) {});
  }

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

  Future<void> stopSpeaking() async {
    _streamSpeechBuffer = '';
    await _tts.stop();
  }

  Future<void> dispose() async {
    await stopListening();
    await stopSpeaking();
  }
}
