import 'dart:async';
import 'dart:ui' show DartPluginRegistrant;
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'services/nd_wake_word_service.dart';

@pragma('vm:entry-point')
Future<void> ndWakeBackgroundMain() async {
  const channel = MethodChannel('nd_sherpa_background');
  try {
    WidgetsFlutterBinding.ensureInitialized();
    // A secondary Flutter engine needs its Dart-side plugins registered.
    DartPluginRegistrant.ensureInitialized();
    await channel.invokeMethod<void>('backgroundDartBooted');
    await _configureNdWakeBackground(channel);
  } catch (error, stack) {
    debugPrint('ND wake background entrypoint failed: $error\\n$stack');
    try {
      await channel.invokeMethod<void>(
        'backgroundDartError',
        <String, Object>{'detail': '$error\\n$stack'},
      );
    } catch (reportError) {
      debugPrint('ND wake error could not reach Android: $reportError');
    }
  }
}

Future<void> _configureNdWakeBackground(MethodChannel channel) async {
  final wake = NdWakeWordService.instance;

  Future<void> reportStatus() async {
    try {
      await channel.invokeMethod<void>('sherpaStatus', <String, Object>{
        'listening': wake.isListening.value,
        'status': wake.status.value,
      });
    } on PlatformException catch (error) {
      debugPrint('ND Sherpa status bridge error: ${error.message}');
    }
  }

  // Forward every status change immediately, including model download,
  // extraction, microphone permission, and detector startup progress.
  wake.status.addListener(() => unawaited(reportStatus()));
  wake.isListening.addListener(() => unawaited(reportStatus()));

  wake.onWakeDetected = () {
    channel.invokeMethod<void>('wakeDetected');
  };

  channel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'startSherpa':
      case 'resumeSherpa':
        await wake.start();
        await reportStatus();
        return wake.isListening.value;
      case 'stopSherpa':
        await wake.stop();
        await reportStatus();
        return true;
      case 'status':
        return <String, Object>{
          'listening': wake.isListening.value,
          'status': wake.status.value,
        };
      default:
        throw PlatformException(code: 'UNKNOWN_METHOD', message: call.method);
    }
  });

  // Signal Android only after the Dart channel handler is installed.
  await channel.invokeMethod<void>('sherpaBackgroundReady');
}
