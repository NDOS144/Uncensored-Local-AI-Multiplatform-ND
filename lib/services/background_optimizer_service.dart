import 'dart:io';
import 'package:flutter/material.dart';
import 'package:hive/hive.dart';

/// Battery optimization helper. The legacy third-party plugin was removed
/// because it is incompatible with the current Android Gradle toolchain.
/// Users can still manage app battery restrictions from Android Settings.
class BackgroundOptimizerService {
  static const _promptedKey = 'battery_opt_prompted';

  static Future<void> checkAndPrompt(BuildContext context) async {
    if (!Platform.isAndroid || !context.mounted) return;
    try {
      final box = Hive.box('settings');
      final alreadyPrompted = box.get(_promptedKey, defaultValue: false) as bool;
      if (alreadyPrompted) return;
      await box.put(_promptedKey, true);
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Background Permission'),
          content: const Text(
            'If Android pauses background AI work, open this app’s system settings and allow unrestricted battery usage where available.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } catch (e) {
      debugPrint('BackgroundOptimizerService error: $e');
    }
  }

  static Future<void> openBatterySettings() async {
    // Intentionally no plugin call; this can be added later using a native
    // Android intent once the app's supported settings flow is confirmed.
  }

  static Future<bool> isOptimizationDisabled() async {
    // Unknown without querying Android's PowerManager via a native channel.
    return !Platform.isAndroid;
  }
}
