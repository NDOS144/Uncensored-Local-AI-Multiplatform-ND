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

  @override
  void initState() { super.initState(); enabled = storage.useRemoteModelServer; }

  void save() {
    storage.remoteModelBaseUrl = url.text.trim();
    storage.remoteModelName = model.text.trim();
    storage.remoteModelApiKey = key.text.trim();
    storage.useRemoteModelServer = enabled;
    Get.snackbar('Saved', enabled ? 'ND will use the configured remote model server for chat.' : 'ND will use its on-device model.', snackPosition: SnackPosition.BOTTOM);
  }

  Future<void> test() async {
    save();
    setState(() { testing = true; result = 'Connecting…'; });
    try {
      final body = await RemoteModelServerService(storage).testConnection();
      setState(() => result = const JsonEncoder.withIndent('  ').convert(jsonDecode(body)));
    } catch (e) { setState(() => result = 'Connection failed: $e'); }
    finally { setState(() => testing = false); }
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
      TextField(controller: url, decoration: const InputDecoration(labelText: 'Server base URL', hintText: 'http://192.168.1.20:1234/v1')),
      const SizedBox(height: 12),
      TextField(controller: model, decoration: const InputDecoration(labelText: 'Model ID', hintText: 'model name from server')),
      const SizedBox(height: 12),
      TextField(controller: key, obscureText: true, decoration: const InputDecoration(labelText: 'API key (optional)')),
      const SizedBox(height: 16),
      Row(children: [Expanded(child: OutlinedButton(onPressed: testing ? null : test, child: Text(testing ? 'Testing…' : 'Test Connection'))), const SizedBox(width: 10), Expanded(child: ElevatedButton(onPressed: save, child: const Text('Save Settings')))]),
      if (result.isNotEmpty) ...[const SizedBox(height: 16), SelectableText(result, style: TextStyle(color: context.textM, fontFamily: 'monospace', fontSize: 12))],
      const SizedBox(height: 20),
      const Text('ND sends chat messages to the configured provider when remote mode is enabled. A remote connection needs network access; local mode remains available offline.'),
    ]),
  );
}