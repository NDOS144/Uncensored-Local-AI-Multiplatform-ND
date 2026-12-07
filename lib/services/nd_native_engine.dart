import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';

/// Flutter adapter for the original ND C++ llama.cpp runtime.
class NdNativeEngine {
  static const MethodChannel _channel = MethodChannel('nd_native_engine');
  final StreamController<String> _tokenController = StreamController<String>.broadcast();
  bool _handlerInstalled = false;

  void _installTokenHandler() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'nativeToken' && call.arguments is String) {
        final token = call.arguments as String;
        if (token.isNotEmpty && !_tokenController.isClosed) _tokenController.add(token);
      }
    });
  }

  Stream<String> get tokenStream => _tokenController.stream;

  Future<int> initialize() async {
    if (!Platform.isAndroid) throw UnsupportedError('ND native engine is Android-only.');
    _installTokenHandler();
    return (await _channel.invokeMethod<int>('initialize')) ?? -1;
  }

  Future<int> loadModel(String path) async =>
      (await _channel.invokeMethod<int>('loadModel', {'path': path})) ?? -1;

  /// Native JNI emits token callbacks while this Future is still generating.
  Future<String> generate(String prompt, int maxTokens) async {
    _installTokenHandler();
    return (await _channel.invokeMethod<String>('generate', {
      'prompt': prompt,
      'maxTokens': maxTokens,
    })) ?? '';
  }

  Future<int> primePrompt(String prompt) async =>
      (await _channel.invokeMethod<int>('primePrompt', {'prompt': prompt})) ?? -1;

  Future<String> architecture() async =>
      (await _channel.invokeMethod<String>('architecture')) ?? 'unknown';

  Future<String> performanceStats() async =>
      (await _channel.invokeMethod<String>('performanceStats')) ?? '';

  /// Submit a prompt to the resident Android service for inference and spoken reply.
  /// This returns after Android accepts the request; generation happens service-side.
  Future<String> backgroundGenerate(String prompt) async {
    if (!Platform.isAndroid) throw UnsupportedError('Background ND service is Android-only.');
    if (prompt.trim().isEmpty) throw ArgumentError('Prompt must not be empty.');
    return (await _channel.invokeMethod<String>('backgroundGenerate', {
      'prompt': prompt.trim(),
    })) ?? 'Background request accepted';
  }

  Future<void> unload() async => _channel.invokeMethod<void>('unload');
}
