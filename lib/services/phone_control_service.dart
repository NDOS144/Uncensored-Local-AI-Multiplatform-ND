import 'dart:io';
import 'package:flutter/services.dart';

/// Local, explicit command-to-device bridge. No cloud request is involved.
class PhoneControlService {
  static const MethodChannel _channel = MethodChannel('nd_phone_control');


  /// Broad hint only; the local model makes the actual intent decision.
  bool mightBeDeviceCommand(String text) => RegExp(
    r'\b(flashlight|flash light|torch|wi.?fi|bluetooth|mobile data|cellular data|brightness|screen brighter|screen dimmer|volume up|volume down|mute|settings)\b',
    caseSensitive: false,
  ).hasMatch(text);

  /// Execute a validated action selected by ND's model, not by phrase matching.
  Future<String?> executeModelAction(Map<String, dynamic> intent) async {
    if (!Platform.isAndroid || intent['type'] != 'phone_action') return null;
    final action = intent['action'];
    switch (action) {
      case 'flashlight':
      case 'wifi':
      case 'bluetooth':
      case 'mobileData':
        final enabled = intent['enabled'];
        if (enabled is! bool) return 'ND understood the request but the command was invalid.';
        final label = action == 'flashlight' ? 'Flashlight' : action == 'wifi' ? 'Wi-Fi' : action == 'bluetooth' ? 'Bluetooth' : 'Mobile data';
        return _run(action, {'enabled': enabled}, '$label ' + (enabled ? 'is on' : 'is off') + '.');
      case 'brightness':
        final level = intent['level'];
        if (level is! num || level < 0 || level > 255) return 'ND returned an invalid brightness level.';
        return _run('brightness', {'level': level.round()}, 'Adjusting screen brightness.');
      case 'volume':
        final adjust = intent['adjust'];
        if (adjust == 'up' || adjust == 'down') return _run('volume', {'level': -1, 'adjust': adjust}, adjust == 'up' ? 'Increasing media volume.' : 'Reducing media volume.');
        if (adjust == 'mute') return _run('volume', {'level': 0}, 'Muting media volume.');
        return 'ND returned an invalid volume command.';
      case 'openSettings':
        return _run('openSettings', {}, 'Opening Android settings.');
      default:
        return null;
    }
  }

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

    // Support common natural-language flashlight requests.
    final torchOn = RegExp(
      r'^(?:nd[, ]*)?(?:please )?(?:(?:turn|switch) on (?:my |the )?(?:flash ?light|torch)|enable (?:my |the )?(?:flash ?light|torch)|(?:turn|switch) (?:my |the )?(?:flash ?light|torch) on)[.!]?$',
    ).hasMatch(input);
    final torchOff = RegExp(
      r'^(?:nd[, ]*)?(?:please )?(?:(?:turn|switch) off (?:my |the )?(?:flash ?light|torch)|disable (?:my |the )?(?:flash ?light|torch)|(?:turn|switch) (?:my |the )?(?:flash ?light|torch) off)[.!]?$',
    ).hasMatch(input);
    if (torchOn || torchOff) {
      return _run('flashlight', {'enabled': torchOn}, torchOn ? 'Flashlight is on.' : 'Flashlight is off.');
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
