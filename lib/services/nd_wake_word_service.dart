import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;
import 'package:http/http.dart' as http;

/// Safe, opt-in Sherpa-ONNX wake-word listener.
/// The recognizer and microphone are initialized once, in order, and always
/// released on stop/error. It does not start itself during app startup.
class NdWakeWordService {
  NdWakeWordService._();
  static final NdWakeWordService instance = NdWakeWordService._();

  static const String wakePhrase = 'Hey Andy';
  static const int sampleRate = 16000;
  static const String _modelArchiveUrl =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/kws-models/'
      'sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01.tar.bz2';
  static const List<String> _requiredFiles = [
    'encoder-epoch-12-avg-2-chunk-16-left-64.onnx',
    'decoder-epoch-12-avg-2-chunk-16-left-64.onnx',
    'joiner-epoch-12-avg-2-chunk-16-left-64.onnx',
    'tokens.txt',
  ];

  final ValueNotifier<bool> isListening = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isBusy = ValueNotifier<bool>(false);
  final ValueNotifier<String> status = ValueNotifier<String>('Wake word off');
  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _audioSubscription;
  sherpa.KeywordSpotter? _spotter;
  sherpa.OnlineStream? _stream;
  bool _bindingsReady = false;
  bool _disposed = false;
  bool _triggerLock = false;
  DateTime _lastTrigger = DateTime.fromMillisecondsSinceEpoch(0);
  void Function()? onWakeDetected;

  Future<Directory> _modelDirectory() async {
    final root = await getApplicationSupportDirectory();
    final directory = Directory('${root.path}/nd_sherpa_kws_english');
    if (!await directory.exists()) await directory.create(recursive: true);
    return directory;
  }

  Future<void> _ensureModelFiles() async {
    final directory = await _modelDirectory();
    if (await _requiredFiles.everyAsync((name) async =>
        await File('${directory.path}/$name').exists())) return;

    status.value = 'Downloading small offline wake-word model…';
    final response = await http.get(Uri.parse(_modelArchiveUrl)).timeout(
      const Duration(minutes: 3),
    );
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      throw StateError('Sherpa model download failed (HTTP ${response.statusCode}).');
    }
    status.value = 'Preparing wake-word model…';
    final tarBytes = BZip2Decoder().decodeBytes(response.bodyBytes);
    final archive = TarDecoder().decodeBytes(tarBytes);
    final found = <String>{};
    for (final entry in archive) {
      if (!entry.isFile) continue;
      final name = entry.name.split('/').last;
      if (!_requiredFiles.contains(name)) continue;
      final bytes = entry.content;
      if (bytes is List<int> && bytes.isNotEmpty) {
        await File('${directory.path}/$name').writeAsBytes(bytes, flush: true);
        found.add(name);
      }
    }
    if (found.length != _requiredFiles.length) {
      throw StateError('Sherpa model archive is missing required ONNX or token files.');
    }
  }

  Future<void> start() async {
    if (_disposed || isListening.value || isBusy.value) return;
    isBusy.value = true;
    status.value = 'Starting Sherpa wake-word engine…';
    try {
      if (!Platform.isAndroid) {
        throw UnsupportedError('ND wake-word listening is currently Android-only.');
      }
      if (!await _recorder.hasPermission()) {
        throw StateError('Microphone permission is required for wake-word listening.');
      }
      await _ensureModelFiles();
      if (!_bindingsReady) {
        await sherpa.initBindingsAsync();
        _bindingsReady = true;
      }
      final directory = await _modelDirectory();
      final model = sherpa.OnlineModelConfig(
        transducer: sherpa.OnlineTransducerModelConfig(
          encoder: '${directory.path}/${_requiredFiles[0]}',
          decoder: '${directory.path}/${_requiredFiles[1]}',
          joiner: '${directory.path}/${_requiredFiles[2]}',
        ),
        tokens: '${directory.path}/${_requiredFiles[3]}',
        numThreads: 1,
        provider: 'cpu',
        debug: false,
        modelType: 'zipformer2',
      );
      // GigaSpeech uses BPE pieces, not whole-word tokens. The former
      // ▁hey ▁nd / ▁hey ▁andy strings were guessed and are invalid BPE
      // encodings, which caused the primary phrase vocabulary error.
      // These are verified examples from Sherpa-ONNX's documented BPE format.
      // Custom phrases must first be passed through this model's text2token.
      const phraseAliases = <String, String>{
        'Hey Siri': '▁HE Y ▁S I RI',
        'Hello world': '▁HE LL O ▁WORLD',
      };
      final tokenFile = await File('${directory.path}/${_requiredFiles[3]}').readAsString();
      final tokenSet = tokenFile
          .split('\n')
          .where((line) => line.trim().isNotEmpty)
          .map((line) => line.trim().split(RegExp(r'\s+')).first.toLowerCase())
          .toSet();
      final supportedPhrases = phraseAliases.entries.where((entry) =>
          entry.value.split(' ').every((piece) => tokenSet.contains(piece.toLowerCase())));
      final supportedEntries = supportedPhrases.toList(growable: false);
      if (supportedEntries.isEmpty) {
        throw StateError(
          'No known-good BPE wake phrase is supported by the downloaded token vocabulary.',
        );
      }
      final keywordBuffer = supportedEntries.map((entry) => entry.value).join('\n');
      // Report the phrase that is actually loaded, not an unsupported custom one.
      final activePhrase = supportedEntries.first.key;
      final keywordBytes = utf8.encode(keywordBuffer);
      _spotter = sherpa.KeywordSpotter(
        sherpa.KeywordSpotterConfig(
          model: model,
          keywordsBuf: keywordBuffer,
          keywordsBufSize: keywordBytes.length,
          maxActivePaths: 4,
          numTrailingBlanks: 1,
          keywordsScore: 3.0,
          keywordsThreshold: 0.10,
        ),
      );
      _stream = _spotter!.createStream();
      final audio = await _recorder.startStream(const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: sampleRate,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
        autoGain: true,
      ));
      _audioSubscription = audio.listen(
        _processAudio,
        onError: (Object error, StackTrace stack) {
          status.value = 'Microphone stream error; stopped safely.';
          unawaited(stop());
        },
        cancelOnError: true,
      );
      isListening.value = true;
      status.value = 'Listening for “$activePhrase” offline';
    } catch (error) {
      status.value = 'Wake word unavailable: ${error.toString()}';
      await _releaseEngine();
      try { await _recorder.stop(); } catch (_) {}
      isListening.value = false;
    } finally {
      isBusy.value = false;
    }
  }

  void _processAudio(Uint8List bytes) {
    final spotter = _spotter;
    final stream = _stream;
    if (!isListening.value || spotter == null || stream == null || bytes.length < 2) return;
    try {
      final data = ByteData.sublistView(bytes);
      final sampleCount = bytes.length ~/ 2;
      final samples = Float32List(sampleCount);
      for (var i = 0; i < sampleCount; i++) {
        samples[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
      }
      stream.acceptWaveform(samples: samples, sampleRate: sampleRate);
      while (spotter.isReady(stream)) {
        spotter.decode(stream);
        final keyword = spotter.getResult(stream).keyword;
        if (keyword.isNotEmpty) {
          spotter.reset(stream); // Sherpa requires reset immediately after a hit.
          final now = DateTime.now();
          if (!_triggerLock && now.difference(_lastTrigger) > const Duration(seconds: 5)) {
            _triggerLock = true;
            _lastTrigger = now;
            status.value = 'Wake phrase detected';
            unawaited(_handleWake());
          }
        }
      }
    } catch (error) {
      status.value = 'Audio decode failed; stopping safely.';
      unawaited(stop());
    }
  }

  Future<void> _handleWake() async {
    try {
      await stop(); // Release microphone before Android speech recognition takes it.
      onWakeDetected?.call();
    } finally {
      _triggerLock = false;
    }
  }

  Future<void> stop() async {
    if (isBusy.value && !isListening.value) return;
    isBusy.value = true;
    try {
      isListening.value = false;
      await _audioSubscription?.cancel();
      _audioSubscription = null;
      try { await _recorder.stop(); } catch (_) {}
      await _releaseEngine();
      status.value = 'Wake word off';
    } catch (error) {
      status.value = 'Wake word stopped with cleanup warning: $error';
    } finally {
      isBusy.value = false;
    }
  }

  Future<void> _releaseEngine() async {
    try { _stream?.free(); } catch (_) {}
    _stream = null;
    try { _spotter?.free(); } catch (_) {}
    _spotter = null;
  }

  Future<void> dispose() async {
    _disposed = true;
    await stop();
    await _recorder.dispose();
    isListening.dispose();
    isBusy.dispose();
    status.dispose();
  }
}

extension _AsyncEvery on List<String> {
  Future<bool> everyAsync(Future<bool> Function(String) test) async {
    for (final value in this) {
      if (!await test(value)) return false;
    }
    return true;
  }
}
