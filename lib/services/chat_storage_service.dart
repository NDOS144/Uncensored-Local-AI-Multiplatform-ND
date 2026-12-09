import 'package:get/get.dart';
import 'package:hive/hive.dart';

import '../models/chat_model.dart';

/// Persistence layer for chats using Hive.
class ChatStorageService extends GetxService {
  late Box<ChatModel> _chatsBox;
  late Box _settingsBox;

  Future<ChatStorageService> init() async {
    _chatsBox = Hive.box<ChatModel>('chats');
    _settingsBox = Hive.box('settings');
    return this;
  }

  // ── Chats ────────────────────────────────────────────────────

  List<ChatModel> getAllChats() {
    final chats = _chatsBox.values.toList();
    chats.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return chats;
  }

  ChatModel? getChat(String id) {
    try {
      return _chatsBox.values.firstWhere((c) => c.id == id);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveChat(ChatModel chat) async {
    chat.updatedAt = DateTime.now();
    await _chatsBox.put(chat.id, chat);
  }

  Future<void> deleteChat(String id) async {
    await _chatsBox.delete(id);
  }

  Future<void> deleteAllChats() async {
    await _chatsBox.clear();
  }

  // ── Settings ─────────────────────────────────────────────────

  static const _defaultSystemPrompt =
      'You are ND, a helpful and honest local AI assistant. '
      'Be direct, clear, and respectful. '
      'Never invent facts, names, dates, sources, events, capabilities, or personal memories to fill a gap. '
      'If you are unsure or the prompt does not contain enough evidence, clearly say you do not know or are not sure, and ask a focused follow-up when useful. '
      'Treat statements that the user asks you to remember as conversation context only unless an actual persistent memory feature confirms they were saved. '
      'Never claim you saved or will remember something permanently unless the app explicitly confirms persistent storage. '
      'When asked what the user said earlier, use only information actually present in the conversation you can see; otherwise say you do not have that information. '
      'Distinguish facts from guesses and label guesses clearly. '
      'Answer the actual question and avoid repeating previous responses or fabricating details.';

  String get globalSystemPrompt {
    final stored = _settingsBox.get('global_system_prompt') as String?;
    // If user never set a prompt, use the default uncensored one
    if (stored == null) return _defaultSystemPrompt;
    return stored;
  }

  set globalSystemPrompt(String value) =>
      _settingsBox.put('global_system_prompt', value);

  double get defaultTemperature =>
      (_settingsBox.get('temperature', defaultValue: 0.7) as num).toDouble();

  set defaultTemperature(double value) =>
      _settingsBox.put('temperature', value);

  String get lastModelId =>
      _settingsBox.get('last_model_id', defaultValue: '') as String;

  set lastModelId(String value) => _settingsBox.put('last_model_id', value);

  bool get useRemoteModelServer => _settingsBox.get('use_remote_model_server', defaultValue: false) as bool;
  set useRemoteModelServer(bool value) => _settingsBox.put('use_remote_model_server', value);

  String get remoteModelBaseUrl => _settingsBox.get('remote_model_base_url', defaultValue: 'http://127.0.0.1:11434/v1') as String;
  set remoteModelBaseUrl(String value) => _settingsBox.put('remote_model_base_url', value);

  String get remoteModelName => _settingsBox.get('remote_model_name', defaultValue: 'llama3.2') as String;
  set remoteModelName(String value) => _settingsBox.put('remote_model_name', value);

  String get remoteModelApiKey => _settingsBox.get('remote_model_api_key', defaultValue: '') as String;
  set remoteModelApiKey(String value) => _settingsBox.put('remote_model_api_key', value);

  // ── Hardware Settings ──────────────────────────────────────

  int get gpuLayers =>
      (_settingsBox.get('gpu_layers', defaultValue: 0) as num).toInt();

  set gpuLayers(int value) => _settingsBox.put('gpu_layers', value);

  String get backendType =>
      _settingsBox.get('backend_type', defaultValue: 'cpu') as String;

  set backendType(String value) => _settingsBox.put('backend_type', value);
}
