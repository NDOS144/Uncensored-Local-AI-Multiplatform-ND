import 'dart:io';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

class NdVoiceService {
 final stt.SpeechToText _speech=stt.SpeechToText();
 final FlutterTts _tts=FlutterTts();
 bool _initialized=false;
 Future<bool> initialize() async {
  if (!Platform.isAndroid && !Platform.isIOS) return false;
  if (_initialized) return true;
  _initialized=await _speech.initialize(onStatus: (_) {},onError: (_) {});
  if (_initialized) { try { await _tts.setLanguage('en-NG'); } catch (_) { await _tts.setLanguage('en-US'); } await _tts.setSpeechRate(0.48); await _tts.setPitch(1.0); await _tts.setVolume(1.0); }
  return _initialized;
 }
 bool get isListening=>_speech.isListening;
 Future<bool> startListening({required void Function(String text,bool isFinal) onResult}) async {
  if (!await initialize()) return false;
  await _speech.listen(listenFor: const Duration(seconds:45),pauseFor: const Duration(seconds:4),onResult:(r)=>onResult(r.recognizedWords.trim(),r.finalResult),listenOptions:stt.SpeechListenOptions(cancelOnError:true,partialResults:true,listenMode:stt.ListenMode.dictation));
  return _speech.isListening;
 }
 Future<void> stopListening() async { if (_speech.isListening) await _speech.stop(); }
 String cleanSpeech(String text)=>text.replaceAll(RegExp(r'```[\\s\\S]*?```'),' code omitted ').replaceAll(RegExp(r'!\\[([^\\]]*)\\]\\([^)]*\\)'),r'$1').replaceAll(RegExp(r'\\[([^\\]]+)\\]\\(([^)]+)\\)'),r'$1').replaceAll(RegExp(r'https?://\\S+'),' link ').replaceAll(RegExp(r'^\\s{0,3}#{1,6}\\s*',multiLine:true),'').replaceAll(RegExp(r'[*_~]{1,3}'),'').replaceAll(RegExp(r'\\s+'),' ').trim();
 Future<void> speak(String text) async { if (!await initialize()) return; final clean=cleanSpeech(text); if(clean.isEmpty)return; await _tts.stop(); await _tts.speak(clean); }
 Future<void> stopSpeaking() async=>_tts.stop();
 Future<void> dispose() async { await stopListening(); await stopSpeaking(); }
}
