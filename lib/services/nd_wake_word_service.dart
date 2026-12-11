import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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
  bool _restartRequested = false;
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

    // Prefer model files bundled in the APK by CI (works without network access).
    if (await _copyBundledModelFiles(directory)) return;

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

  static const String _bundledModelDir = 'assets/nd_sherpa_kws';

  /// Copies the APK-bundled model into app storage; returns false if unavailable.
  Future<bool> _copyBundledModelFiles(Directory directory) async {
    try {
      status.value = 'Preparing bundled wake-word model…';
      for (final name in _requiredFiles) {
        final data = await rootBundle.load('$_bundledModelDir/$name');
        if (data.lengthInBytes == 0) return false;
        await File('${directory.path}/$name').writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> start() async {
    if (_disposed || isListening.value) return;
    // Android can request resume as TTS finishes while cleanup from the prior
    // wake is still completing. Queue the restart instead of silently dropping it.
    if (isBusy.value) {
      _restartRequested = true;
      status.value = 'Wake restart queued until microphone cleanup completes';
      return;
    }
    _restartRequested = false;
    isBusy.value = true;
    status.value = 'Starting Sherpa wake-word engine…';
    try {
      if (!Platform.isAndroid) {
        throw UnsupportedError('ND wake-word listening is currently Android-only.');
      }
      // Ask the Android foreground-service host for the OS permission state.
      // Plugin hasPermission() can report false in a secondary Flutter engine
      // even when the app-level RECORD_AUDIO permission is already granted.
      const permissionChannel = MethodChannel('nd_sherpa_background');
      final nativePermission = await permissionChannel.invokeMethod<bool>(
        'checkMicrophonePermission',
      );
      if (nativePermission != true) {
        throw StateError(
          'Android microphone permission is not granted. Open ND and allow Microphone access, then retry.',
        );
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
      // Keyword strings are generated by Sherpa's own text2token CLI in CI
      // against this exact GigaSpeech BPE model. Never guess BPE pieces here.
      final keywordBuffer = await rootBundle.loadString('assets/nd_wake_keywords.txt');
      final keywords = keywordBuffer
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty && !line.startsWith('#'))
          .toList(growable: false);
      if (keywords.isEmpty) {
        throw StateError('Wake phrase keyword file is empty. Build must generate it with Sherpa text2token.');
      }
      final activePhrase = wakePhrase;
      final encodedKeywords = keywords.join('\n');
      final keywordBytes = utf8.encode(encodedKeywords);
      _spotter = sherpa.KeywordSpotter(
        sherpa.KeywordSpotterConfig(
          model: model,
          keywordsBuf: encodedKeywords,
          keywordsBufSize: keywordBytes.length,
          maxActivePaths: 4,
          numTrailingBlanks: 1,
          // Keep the requested Sherpa keyword detection score and threshold.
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
      if (_restartRequested && !_disposed && !isListening.value) {
        _restartRequested = false;
        scheduleMicrotask(() => unawaited(start()));
      }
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
      if (_restartRequested && !_disposed && !isListening.value) {
        _restartRequested = false;
        scheduleMicrotask(() => unawaited(start()));
      }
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
