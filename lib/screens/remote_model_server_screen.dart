import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../services/chat_storage_service.dart';
import '../services/remote_model_server_service.dart';
import '../theme/app_colors.dart';

class RemoteModelServerScreen extends StatefulWidget {
  const RemoteModelServerScreen({super.key});
  @override
  State<RemoteModelServerScreen> createState() => _RemoteModelServerScreenState();
}

class _RemoteModelServerScreenState extends State<RemoteModelServerScreen> {
  final storage = Get.find<ChatStorageService>();
  late final url = TextEditingController(text: storage.remoteModelBaseUrl);
  late final model = TextEditingController(text: storage.remoteModelName);
  late final key = TextEditingController(text: storage.remoteModelApiKey);
  bool enabled = false;
  bool testing = false;
  String result = '';
  String? diagnosis;

  @override
  void initState() { super.initState(); enabled = storage.useRemoteModelServer; }

  void save() {
    storage.remoteModelBaseUrl = url.text.trim();
    storage.remoteModelName = model.text.trim();
    storage.remoteModelApiKey = key.text.trim();
    storage.useRemoteModelServer = enabled;
    Get.snackbar('Saved', enabled ? 'ND will use the configured remote model server for chat.' : 'ND will use its on-device model.', snackPosition: SnackPosition.BOTTOM);
  }

  String explainConnectionError(Object error) {
    final raw = error.toString();
    final lower = raw.toLowerCase();
    if (lower.contains('connection refused') || lower.contains('errno = 111')) {
      final parsed = Uri.tryParse(url.text.trim());
      final loopback = parsed != null &&
          (parsed.host == '127.0.0.1' || parsed.host == 'localhost' || parsed.host == '::1');
      if (loopback) {
        return 'Connection refused: ND is trying to reach this phone itself (127.0.0.1/localhost), but no model server is listening at the configured port. Start the server on this phone, or enter the IP address of the computer running Ollama/LM Studio/llama.cpp. Example: http://192.168.1.20:11434/v1. Make sure the server allows connections from your phone.';
      }
      return 'Connection refused: the server address was reached, but nothing is accepting connections on that port. Check that the model server is running, the port is correct, and its firewall/network settings allow ND to connect.';
    }
    if (lower.contains('failed host lookup') || lower.contains('socketexception')) {
      return 'ND could not reach the server. Check the URL and make sure both devices are on the same Wi-Fi/network. If you entered a computer name, try its local IP address. Details: $raw';
    }
    if (lower.contains('timeout')) {
      return 'The server did not respond in time. Check that it is running, that the URL/port are correct, and that your phone can reach the computer on the same network. Details: $raw';
    }
    if (lower.contains('http 401') || lower.contains('http 403')) {
      return 'The server responded but rejected authorization. Check the API key, or leave it empty if the server does not require one. Details: $raw';
    }
    if (lower.contains('http 404')) {
      return 'The server responded, but /models was not found. Confirm that the server supports the OpenAI-compatible API and that the base URL includes the correct API prefix (often /v1). Details: $raw';
    }
    if (lower.contains('http 400') || lower.contains('http 422')) {
      return 'The server is reachable, but rejected the request. Check the API endpoint and server configuration. Details: $raw';
    }
    return 'Connection test failed. Check the server URL, network, and API compatibility. Details: $raw';
  }

  Future<void> test() async {
    save();
    setState(() { testing = true; result = 'Connecting…'; diagnosis = null; });
    try {
      final body = await RemoteModelServerService(storage).testConnection();
      setState(() {
        result = const JsonEncoder.withIndent('  ').convert(jsonDecode(body));
        diagnosis = 'Connected successfully. ND received the server model list.';
      });
    } catch (e) {
      setState(() { result = explainConnectionError(e); diagnosis = 'Connection not established'; });
    } finally { if (mounted) setState(() => testing = false); }
  }

  @override
  void dispose() { url.dispose(); model.dispose(); key.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.bg,
    appBar: AppBar(title: const Text('Remote Model Server'), backgroundColor: context.bgPanel),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: AppColors.accent.withOpacity(.1), borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.accent.withOpacity(.3))),
        child: const Text('Connect ND to an AI model hosted on another computer or server. The remote server must expose an OpenAI-compatible API. Example: Ollama OpenAI endpoint, LM Studio server, or llama.cpp server.')),
      const SizedBox(height: 16),
      SwitchListTile(title: const Text('Use remote model for chat'), subtitle: const Text('When off, ND uses its on-device GGUF model.'), value: enabled, onChanged: (v) => setState(() => enabled = v)),
      const SizedBox(height: 12),
      TextField(controller: url, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'Server base URL', hintText: 'http://192.168.1.20:11434/v1')),
      const SizedBox(height: 12),
      TextField(controller: model, decoration: const InputDecoration(labelText: 'Model ID', hintText: 'model name from server')),
      const SizedBox(height: 12),
      TextField(controller: key, obscureText: true, decoration: const InputDecoration(labelText: 'API key (optional)')),
      const SizedBox(height: 16),
      Row(children: [Expanded(child: OutlinedButton(onPressed: testing ? null : test, child: Text(testing ? 'Testing…' : 'Test Connection'))), const SizedBox(width: 10), Expanded(child: ElevatedButton(onPressed: save, child: const Text('Save Settings')))]),
      if (diagnosis != null) ...[
        const SizedBox(height: 16),
        Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(
          color: AppColors.accent.withOpacity(.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.accent.withOpacity(.35)),
        ), child: Text(diagnosis!, style: TextStyle(color: context.textM, fontWeight: FontWeight.w600))),
        const SizedBox(height: 8),
        SelectableText(result, style: TextStyle(color: context.textM, fontSize: 13)),
      ],
      const SizedBox(height: 20),
      const Text('ND sends chat messages to the configured provider when remote mode is enabled. A remote connection needs network access; local mode remains available offline.'),
    ]),
  );
}
