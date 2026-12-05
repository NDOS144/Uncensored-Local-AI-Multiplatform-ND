import 'dart:io';
import 'package:flutter/services.dart';

/// Flutter-facing adapter for the original ND C++ llama.cpp engine.
/// Android uses JNI/native llama.cpp; other platforms keep their current runtime.
class NdNativeEngine {
  static const MethodChannel _channel = MethodChannel('nd_native_engine');

  Future<int> initialize() async {
    if (!Platform.isAndroid) throw UnsupportedError('ND native engine is Android-only.');
    return (await _channel.invokeMethod<int>('initialize')) ?? -1;
  }

  Future<int> loadModel(String path) async =>
      (await _channel.invokeMethod<int>('loadModel', {'path': path})) ?? -1;

  Future<String> generate(String prompt, int maxTokens) async =>
      (await _channel.invokeMethod<String>('generate', {
        'prompt': prompt,
        'maxTokens': maxTokens,
      })) ?? '';

  Future<int> primePrompt(String prompt) async =>
      (await _channel.invokeMethod<int>('primePrompt', {'prompt': prompt})) ?? -1;

  Future<String> architecture() async =>
      (await _channel.invokeMethod<String>('architecture')) ?? 'unknown';

  Future<String> performanceStats() async =>
      (await _channel.invokeMethod<String>('performanceStats')) ?? '';

  Future<void> unload() async => _channel.invokeMethod<void>('unload');
}
