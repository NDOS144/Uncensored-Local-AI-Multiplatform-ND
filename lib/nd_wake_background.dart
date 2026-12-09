import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'services/nd_wake_word_service.dart';

@pragma('vm:entry-point')
void ndWakeBackgroundMain() {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('nd_sherpa_background');
  final wake = NdWakeWordService.instance;
  wake.onWakeDetected = () {
    channel.invokeMethod<void>('wakeDetected');
  };
  channel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'startSherpa':
      case 'resumeSherpa':
        await wake.start();
        return wake.isListening.value;
      case 'stopSherpa':
        await wake.stop();
        return true;
      case 'status':
        return wake.status.value;
      default:
        throw PlatformException(code: 'UNKNOWN_METHOD', message: call.method);
    }
  });
  // Android foreground service owns this Flutter engine and its lifetime.
  // It calls startSherpa through this channel after the engine is ready.
}
