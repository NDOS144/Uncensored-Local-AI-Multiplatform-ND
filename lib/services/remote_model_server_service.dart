import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'chat_storage_service.dart';

/// Connects ND to an externally hosted OpenAI-compatible model endpoint.
class RemoteModelServerService {
  final ChatStorageService storage;
  RemoteModelServerService(this.storage);

  String get baseUrl => storage.remoteModelBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  String get model => storage.remoteModelName.trim();
  String get apiKey => storage.remoteModelApiKey.trim();

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
  };

  Future<String> testConnection() async {
    if (baseUrl.isEmpty) throw Exception('Enter the server URL first.');
    final response = await http.get(Uri.parse('$baseUrl/models'), headers: _headers)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Server returned HTTP ${response.statusCode}: ${response.body}');
    }
    return response.body;
  }

  Stream<String> generate(List<Map<String, String>> messages, {int maxTokens = 160}) async* {
    if (baseUrl.isEmpty || model.isEmpty) {
      throw StateError('Configure a remote server URL and model name in Settings.');
    }
    final response = await http.post(
      Uri.parse('$baseUrl/chat/completions'),
      headers: _headers,
      body: jsonEncode({
        'model': model,
        'messages': messages.map((m) => {'role': m['role'], 'content': m['content']}).toList(),
        'stream': true,
        'max_tokens': maxTokens,
      }),
    ).timeout(const Duration(seconds: 30));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Remote model returned HTTP ${response.statusCode}: ${response.body}');
    }
    final stream = response.bodyBytes;
    final text = utf8.decode(stream);
    for (final line in const LineSplitter().convert(text)) {
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trim();
      if (data == '[DONE]') break;
      try {
        final json = jsonDecode(data);
        final content = json['choices']?[0]?['delta']?['content'];
        if (content is String && content.isNotEmpty) yield content;
      } catch (_) {}
    }
  }
}