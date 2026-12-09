import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'services/nd_wake_word_service.dart';

@pragma('vm:entry-point')
void ndWakeBackgroundMain() {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('nd_sherpa_background');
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

  // Android foreground service owns this engine and waits for the status
  // callback before displaying that Sherpa has actually entered standby.
}
