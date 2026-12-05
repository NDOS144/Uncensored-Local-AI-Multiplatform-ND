import 'dart:io';
import 'package:flutter/services.dart';

/// Local, explicit command-to-device bridge. No cloud request is involved.
class PhoneControlService {
  static const MethodChannel _channel = MethodChannel('nd_phone_control');

  Future<String?> handleCommand(String text) async {
    if (!Platform.isAndroid) return null;
    final input = text.trim().toLowerCase();

    final wifi = RegExp(r'^(?:nd[, ]*)?(?:please )?(turn|switch|enable|disable) (?:the )?wi[- ]?fi(?: connection)?(?: on| off)?[.!]?$').firstMatch(input);
    if (wifi != null) {
      final on = !(wifi.group(1) == 'disable' || input.endsWith('off'));
      return _run('wifi', {'enabled': on}, on ? 'Turning Wi-Fi on.' : 'Turning Wi-Fi off.');
    }

    final bluetooth = RegExp(r'^(?:nd[, ]*)?(?:please )?(turn|switch|enable|disable) (?:the )?bluetooth(?: on| off)?[.!]?$').firstMatch(input);
    if (bluetooth != null) {
      final on = !(bluetooth.group(1) == 'disable' || input.endsWith('off'));
      return _run('bluetooth', {'enabled': on}, on ? 'Turning Bluetooth on.' : 'Turning Bluetooth off.');
    }

    final data = RegExp(r'^(?:nd[, ]*)?(?:please )?(turn|switch|enable|disable) (?:the )?(?:mobile data|cellular data)(?: on| off)?[.!]?$').firstMatch(input);
    if (data != null) {
      final on = !(data.group(1) == 'disable' || input.endsWith('off'));
      return _run('mobileData', {'enabled': on}, on ? 'Turning mobile data on.' : 'Turning mobile data off.');
    }

    // Accept natural variants such as "turn on my flash light", "switch torch off",
    // "enable the flashlight", and the classic "turn flashlight on".
    final torchOn = RegExp(
      r'^(?:nd[, ]*)?(?:please )?(?:(?:turn|switch) on (?:my |the )?(?:flash ?light|torch)|enable (?:my |the )?(?:flash ?light|torch)|(?:turn|switch) (?:my |the )?(?:flash ?light|torch) on)[.!]?

    final brightness = RegExp(r'^(?:nd[, ]*)?(?:set )?(?:screen )?brightness(?: to)? (\d{1,3})(?: percent|%)?[.!]?$').firstMatch(input);
    if (brightness != null) {
      final percent = int.parse(brightness.group(1)!).clamp(1, 100);
      return _run('brightness', {'level': (percent * 255 / 100).round()}, 'Setting brightness to $percent%.');
    }
    if (RegExp(r'^(?:nd[, ]*)?(?:make the )?screen brighter[.!]?$').hasMatch(input)) {
      return _run('brightness', {'level': 220}, 'Increasing screen brightness.');
    }
    if (RegExp(r'^(?:nd[, ]*)?(?:make the )?screen dimmer[.!]?$').hasMatch(input)) {
      return _run('brightness', {'level': 75}, 'Reducing screen brightness.');
    }

    if (RegExp(r'^(?:nd[, ]*)?(?:turn )?(?:the )?volume up(?: please)?[.!]?$').hasMatch(input)) {
      return _run('volume', {'level': -1, 'adjust': 'up'}, 'Increasing media volume.');
    }
    if (RegExp(r'^(?:nd[, ]*)?(?:turn )?(?:the )?volume down(?: please)?[.!]?$').hasMatch(input)) {
      return _run('volume', {'level': -1, 'adjust': 'down'}, 'Reducing media volume.');
    }
    if (RegExp(r'^(?:nd[, ]*)?(?:mute|silence)(?: the)? (?:phone|media|volume)[.!]?$').hasMatch(input)) {
      return _run('volume', {'level': 0}, 'Muting media volume.');
    }

    if (RegExp(r'^(?:nd[, ]*)?open (?:android )?settings[.!]?$').hasMatch(input)) {
      return _run('openSettings', {}, 'Opening Android settings.');
    }
    if (RegExp(r'^(?:nd[, ]*)?open wi[- ]?fi settings[.!]?$').hasMatch(input)) {
      return _run('openWifiSettings', {}, 'Opening Wi-Fi settings.');
    }
    if (RegExp(r'^(?:nd[, ]*)?open bluetooth settings[.!]?$').hasMatch(input)) {
      return _run('openBluetoothSettings', {}, 'Opening Bluetooth settings.');
    }
    return null;
  }

  Future<String> _run(String method, Map<String, dynamic> args, String fallback) async {
    try {
      final result = await _channel.invokeMethod<String>(method, args);
      return result == null || result.isEmpty ? fallback : result;
    } on PlatformException catch (e) {
      return 'Phone control failed: ${e.message ?? e.code}. Check Shizuku Next is running and ND is authorized.';
    } catch (e) {
      return 'Phone control failed: $e';
    }
  }
}
,
    ).hasMatch(input);
    final torchOff = RegExp(
      r'^(?:nd[, ]*)?(?:please )?(?:(?:turn|switch) off (?:my |the )?(?:flash ?light|torch)|disable (?:my |the )?(?:flash ?light|torch)|(?:turn|switch) (?:my |the )?(?:flash ?light|torch) off)[.!]?

    final brightness = RegExp(r'^(?:nd[, ]*)?(?:set )?(?:screen )?brightness(?: to)? (\d{1,3})(?: percent|%)?[.!]?$').firstMatch(input);
    if (brightness != null) {
      final percent = int.parse(brightness.group(1)!).clamp(1, 100);
      return _run('brightness', {'level': (percent * 255 / 100).round()}, 'Setting brightness to $percent%.');
    }
    if (RegExp(r'^(?:nd[, ]*)?(?:make the )?screen brighter[.!]?$').hasMatch(input)) {
      return _run('brightness', {'level': 220}, 'Increasing screen brightness.');
    }
    if (RegExp(r'^(?:nd[, ]*)?(?:make the )?screen dimmer[.!]?$').hasMatch(input)) {
      return _run('brightness', {'level': 75}, 'Reducing screen brightness.');
    }

    if (RegExp(r'^(?:nd[, ]*)?(?:turn )?(?:the )?volume up(?: please)?[.!]?$').hasMatch(input)) {
      return _run('volume', {'level': -1, 'adjust': 'up'}, 'Increasing media volume.');
    }
    if (RegExp(r'^(?:nd[, ]*)?(?:turn )?(?:the )?volume down(?: please)?[.!]?$').hasMatch(input)) {
      return _run('volume', {'level': -1, 'adjust': 'down'}, 'Reducing media volume.');
    }
    if (RegExp(r'^(?:nd[, ]*)?(?:mute|silence)(?: the)? (?:phone|media|volume)[.!]?$').hasMatch(input)) {
      return _run('volume', {'level': 0}, 'Muting media volume.');
    }

    if (RegExp(r'^(?:nd[, ]*)?open (?:android )?settings[.!]?$').hasMatch(input)) {
      return _run('openSettings', {}, 'Opening Android settings.');
    }
    if (RegExp(r'^(?:nd[, ]*)?open wi[- ]?fi settings[.!]?$').hasMatch(input)) {
      return _run('openWifiSettings', {}, 'Opening Wi-Fi settings.');
    }
    if (RegExp(r'^(?:nd[, ]*)?open bluetooth settings[.!]?$').hasMatch(input)) {
      return _run('openBluetoothSettings', {}, 'Opening Bluetooth settings.');
    }
    return null;
  }

  Future<String> _run(String method, Map<String, dynamic> args, String fallback) async {
    try {
      final result = await _channel.invokeMethod<String>(method, args);
      return result == null || result.isEmpty ? fallback : result;
    } on PlatformException catch (e) {
      return 'Phone control failed: ${e.message ?? e.code}. Check Shizuku Next is running and ND is authorized.';
    } catch (e) {
      return 'Phone control failed: $e';
    }
  }
}
,
    ).hasMatch(input);
    if (torchOn || torchOff) {
      final on = torchOn;
      return _run('flashlight', {'enabled': on}, on ? 'Turning the flashlight on.' : 'Turning the flashlight off.');
    }

    final brightness = RegExp(r'^(?:nd[, ]*)?(?:set )?(?:screen )?brightness(?: to)? (\d{1,3})(?: percent|%)?[.!]?$').firstMatch(input);
    if (brightness != null) {
      final percent = int.parse(brightness.group(1)!).clamp(1, 100);
      return _run('brightness', {'level': (percent * 255 / 100).round()}, 'Setting brightness to $percent%.');
    }
    if (RegExp(r'^(?:nd[, ]*)?(?:make the )?screen brighter[.!]?$').hasMatch(input)) {
      return _run('brightness', {'level': 220}, 'Increasing screen brightness.');
    }
    if (RegExp(r'^(?:nd[, ]*)?(?:make the )?screen dimmer[.!]?$').hasMatch(input)) {
      return _run('brightness', {'level': 75}, 'Reducing screen brightness.');
    }

    if (RegExp(r'^(?:nd[, ]*)?(?:turn )?(?:the )?volume up(?: please)?[.!]?$').hasMatch(input)) {
      return _run('volume', {'level': -1, 'adjust': 'up'}, 'Increasing media volume.');
    }
    if (RegExp(r'^(?:nd[, ]*)?(?:turn )?(?:the )?volume down(?: please)?[.!]?$').hasMatch(input)) {
      return _run('volume', {'level': -1, 'adjust': 'down'}, 'Reducing media volume.');
    }
    if (RegExp(r'^(?:nd[, ]*)?(?:mute|silence)(?: the)? (?:phone|media|volume)[.!]?$').hasMatch(input)) {
      return _run('volume', {'level': 0}, 'Muting media volume.');
    }

    if (RegExp(r'^(?:nd[, ]*)?open (?:android )?settings[.!]?$').hasMatch(input)) {
      return _run('openSettings', {}, 'Opening Android settings.');
    }
    if (RegExp(r'^(?:nd[, ]*)?open wi[- ]?fi settings[.!]?$').hasMatch(input)) {
      return _run('openWifiSettings', {}, 'Opening Wi-Fi settings.');
    }
    if (RegExp(r'^(?:nd[, ]*)?open bluetooth settings[.!]?$').hasMatch(input)) {
      return _run('openBluetoothSettings', {}, 'Opening Bluetooth settings.');
    }
    return null;
  }

  Future<String> _run(String method, Map<String, dynamic> args, String fallback) async {
    try {
      final result = await _channel.invokeMethod<String>(method, args);
      return result == null || result.isEmpty ? fallback : result;
    } on PlatformException catch (e) {
      return 'Phone control failed: ${e.message ?? e.code}. Check Shizuku Next is running and ND is authorized.';
    } catch (e) {
      return 'Phone control failed: $e';
    }
  }
}
