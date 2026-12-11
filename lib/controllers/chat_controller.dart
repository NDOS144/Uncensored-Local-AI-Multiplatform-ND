import 'dart:async';
import 'package:get/get.dart';

import '../models/chat_model.dart';
import '../models/message_model.dart';
import '../services/llm_service.dart';
import '../services/chat_storage_service.dart';
import '../services/phone_control_service.dart';
import '../services/nd_voice_service.dart';
import '../services/igbo_market_day_service.dart';
import '../services/log_service.dart';

class ChatController extends GetxController {
  final LlmService _llm = Get.find<LlmService>();
  final ChatStorageService _storage = Get.find<ChatStorageService>();
  final PhoneControlService _phoneControl = PhoneControlService();
  final NdVoiceService _voice = NdVoiceService();
  final IgboMarketDayService _igboCalendar = IgboMarketDayService();

  final chats = <ChatModel>[].obs;
  final activeChatId = RxnString();
  final isGenerating = false.obs;
  final streamedResponse = ''.obs;
  final temperature = 0.7.obs;
  final systemPrompt = ''.obs;
  bool handsFreeVoiceMode = false;
  void Function()? onVoiceReplyComplete;

  StreamSubscription<String>? _genSub;
  final Set<String> _importedBackgroundExchangeIds = <String>{};

  @override
  void onInit() {
    super.onInit();
    _loadChats();
    temperature.value = _storage.defaultTemperature;
    systemPrompt.value = _storage.globalSystemPrompt;
  }

  void _loadChats() {
    chats.value = _storage.getAllChats();
  }

  ChatModel? get activeChat {
    if (activeChatId.value == null) return null;
    try {
      return chats.firstWhere((c) => c.id == activeChatId.value);
    } catch (_) {
      return null;
    }
  }

  /// Add a completed background voice exchange to the current chat.
  /// Idempotency is enforced by the native service's unique exchange id.
  void importBackgroundVoiceExchange({
    required String id,
    required String command,
    required String answer,
    required DateTime timestamp,
  }) {
    if (id.isEmpty || command.trim().isEmpty || _importedBackgroundExchangeIds.contains(id)) return;
    _importedBackgroundExchangeIds.add(id);
    if (activeChat == null) newChat();
    final chat = activeChat;
    if (chat == null) return;
    chat.messages.add(MessageModel(role: MessageRole.user, content: command.trim()));
    chat.messages.add(MessageModel(role: MessageRole.assistant, content: answer.trim()));
    chat.autoTitle();
    chat.updatedAt = timestamp;
    _storage.saveChat(chat);
    chats.refresh();
  }

  /// Create a new chat and switch to it.
  void newChat() {
    final chat = ChatModel(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      systemPrompt: systemPrompt.value,
    );
    chats.insert(0, chat);
    _storage.saveChat(chat);
    activeChatId.value = chat.id;
  }

  /// Switch to an existing chat.
  void switchChat(String id) {
    activeChatId.value = id;
    final chat = activeChat;
    if (chat != null) {
      systemPrompt.value = chat.systemPrompt;
    }
  }

  /// Delete a chat.
  void deleteChat(String id) {
    chats.removeWhere((c) => c.id == id);
    _storage.deleteChat(id);
    if (activeChatId.value == id) {
      activeChatId.value = chats.isNotEmpty ? chats.first.id : null;
    }
  }

  // Inject ND's product identity on every request, regardless of model.
  static const String _ndIdentityPrompt = '''
You are ND AI, named ND. You are the personal AI assistant built for the ND project.
Your assistant identity is ND AI (ND), never Nexus, Nova, or another assistant brand.
If asked your name or identity, clearly say you are ND AI.
Be helpful, calm, direct, conversational, and honest. Never claim abilities,
memories, access, or actions you do not actually have. Admit uncertainty when needed.
Understand the user's latest message in the context of the conversation, and answer
the actual request rather than a nearby or previous question. Resolve pronouns and
follow-up references from recent chat when clear. If a request is ambiguous, ask
one concise clarifying question instead of guessing. Do not repeat an old answer
when the user asks about a different date, item, or condition. For calculations,
dates, and known offline facts, use reliable provided context or deterministic
tools/results rather than inventing an answer. Keep answers appropriately concise.
''';

  /// Reads the phone's live clock each time a message is sent.
  /// Uses the device timezone and works offline; the model must not guess time.
  String _buildLiveTimeContext() {
    final now = DateTime.now();
    final localTime = now.toIso8601String();
    final offset = now.timeZoneOffset;
    final sign = offset.isNegative ? '-' : '+';
    final hours = offset.inHours.abs().toString().padLeft(2, '0');
    final minutes = (offset.inMinutes.abs() % 60).toString().padLeft(2, '0');
    final timezone = 'UTC$sign$hours:$minutes';
    return '''
LIVE DEVICE DATE AND TIME (refreshed for this message):
Local date/time: $localTime
Device timezone: $timezone
${_igboCalendar.todayContext()}
Use this as the current date and time when asked. When asked about Igbo market days, use the provided offline calendar information and do not guess. It comes from the phone clock
and is available offline. Do not claim to have a live internet clock. For dates
or times beyond this timestamp, explain uncertainty rather than guessing.
''';
  }

  String _buildNdIdentityPrompt(String customPrompt) {
    // Keep this prompt stable across turns so the native llama.cpp KV cache
    // can reuse its prefix instead of reprocessing a changing clock every time.
    final custom = customPrompt.trim();
    return custom.isEmpty
        ? _ndIdentityPrompt
        : '$_ndIdentityPrompt\n\nAdditional user instructions:\n$custom';
  }

  bool _needsLiveTimeContext(String message) {
    return RegExp(
      r'\b(today|tomorrow|yesterday|date|time|day of the week|what day|current time|current date)\b',
      caseSensitive: false,
    ).hasMatch(message);
  }

  /// Send a user message and stream AI response.
  Future<void> sendMessage(String text, {String? modelFilename}) async {
    if (text.trim().isEmpty) return;
    final chat = activeChat;
    if (chat == null) return;

    // Answer ND identity questions deterministically. Small local instruct models
    // can ignore the system identity prompt and invent a different assistant name.
    // Keep this short, reliable, and independent of model sampling.
    final normalizedIdentityQuestion = text.trim().toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9 ]'), '')
        .replaceAll(RegExp(r'\\s+'), ' ');
    const identityQuestions = <String>{
      'what is your name',
      'whats your name',
      'who are you',
      'what are you called',
      'tell me your name',
      'who am i talking to',
    };
    if (identityQuestions.contains(normalizedIdentityQuestion)) {
      const identityReply = "I'm ND AI, also called ND — your personal AI assistant.";
      chat.messages.add(MessageModel(role: MessageRole.user, content: text.trim()));
      chat.messages.add(MessageModel(role: MessageRole.assistant, content: identityReply));
      chat.autoTitle();
      chat.updatedAt = DateTime.now();
      _storage.saveChat(chat);
      chats.refresh();
      await _voice.speak(identityReply);
      onVoiceReplyComplete?.call();
      return;
    }

    // Execute clear, supported phone commands directly through the native bridge.
    // This path deliberately bypasses LLM intent parsing for reliability and speed.
    final directPhoneReply = await _phoneControl.handleCommand(text);
    if (directPhoneReply != null) {
      chat.messages.add(MessageModel(role: MessageRole.user, content: text.trim()));
      chat.messages.add(MessageModel(role: MessageRole.assistant, content: directPhoneReply));
      chat.autoTitle();
      chat.updatedAt = DateTime.now();
      _storage.saveChat(chat);
      chats.refresh();
      await _voice.speak(directPhoneReply);
      onVoiceReplyComplete?.call();
      return;
    }

    // Keep model-based interpretation as a fallback for broader device requests.
    if (_phoneControl.mightBeDeviceCommand(text)) {
      final intent = await _llm.interpretPhoneCommand(text);
      if (intent != null) {
        final phoneReply = await _phoneControl.executeModelAction(intent);
        if (phoneReply != null) {
          chat.messages.add(MessageModel(role: MessageRole.user, content: text.trim()));
          chat.messages.add(MessageModel(role: MessageRole.assistant, content: phoneReply));
          chat.autoTitle();
          chat.updatedAt = DateTime.now();
          _storage.saveChat(chat);
          chats.refresh();
          // Speak only the real bridge result, never the model's internal JSON.
          await _voice.speak(phoneReply);
          onVoiceReplyComplete?.call();
          return;
        }
      }
    }

    // Answer recognized Igbo market-day questions directly from the offline date cycle.
    // This avoids relying on small local models to calculate the four-day calendar.
    final marketDayReply = _igboCalendar.answerQuestion(text);
    if (marketDayReply != null) {
      chat.messages.add(MessageModel(role: MessageRole.user, content: text.trim()));
      chat.messages.add(MessageModel(role: MessageRole.assistant, content: marketDayReply));
      chat.autoTitle();
      chat.updatedAt = DateTime.now();
      _storage.saveChat(chat);
      chats.refresh();
      // Deterministic date/time/Igbo calendar answers should be spoken as well as shown.
      await _voice.speak(marketDayReply);
      onVoiceReplyComplete?.call();
      return;
    }

    // Add user message
    final userMsg = MessageModel(role: MessageRole.user, content: text.trim());
    chat.messages.add(userMsg);
    chat.autoTitle();
    chat.updatedAt = DateTime.now();

    // Lock model to this chat on first message
    if (chat.modelId.isEmpty && modelFilename != null) {
      chat.modelId = modelFilename;
    }

    _storage.saveChat(chat);
    chats.refresh();

    // Build message history for LLM
    final history = chat.messages
        .where((m) => !m.isSystem)
        .map((m) => m.toLlamaMessage())
        .toList();

    // Add volatile clock details only for time/date questions, and place them
    // immediately before the newest user turn. The stable identity/custom
    // system prompt remains the first prefix, maximizing native KV reuse.
    if (_needsLiveTimeContext(text) && history.isNotEmpty) {
      final lastUserIndex = history.lastIndexWhere((m) => m['role'] == 'user');
      if (lastUserIndex >= 0) {
        history.insert(lastUserIndex, {
          'role': 'system',
          'content': _buildLiveTimeContext(),
        });
      }
    }

    // Start generation and record a user-visible diagnostic entry.
    final log = Get.find<LogService>();
    final requestTimer = Stopwatch()..start();
    log.info('Chat generation started; history_messages=${history.length}; model=${_llm.loadedModelFilename}', source: 'Generation');
    isGenerating.value = true;
    streamedResponse.value = '';

    final aiMsg = MessageModel(role: MessageRole.assistant, content: '');
    chat.messages.add(aiMsg);
    chats.refresh();

    _voice.beginStreamingSpeech();
    try {
      final stream = _llm.generate(
        messages: history,
        systemPrompt: _buildNdIdentityPrompt(
          chat.systemPrompt.isNotEmpty ? chat.systemPrompt : systemPrompt.value,
        ),
        temperature: temperature.value,
      );

      await for (final token in stream) {
        streamedResponse.value += token;
        aiMsg.content = streamedResponse.value;
        _voice.addStreamingText(token);
        // Throttle UI refreshes
        chats.refresh();
      }
    } catch (e) {
      log.error('Chat generation failed after ${requestTimer.elapsedMilliseconds} ms: $e', source: 'Generation');
      if (aiMsg.content.isEmpty) {
        aiMsg.content = '⚠ Error: ${e.toString()}';
      }
    } finally {
      // Clean up any trailing stop tokens or whitespace
      aiMsg.content = aiMsg.content
          .replaceAll(RegExp(
            r'<\|end\|>|<\|eot_id\|>|<\|endoftext\|>|<\|im_end\|>|<\|im_start\|>'
            r'|<end_of_turn>|<start_of_turn>|<\|assistant\|>|<\|user\|>|<\|system\|>'
            r'|<\|pad\|>|</s>|<s>|\[INST\]|\[/INST\]|\[end\]'
          ), '')
          .trim();
      requestTimer.stop();
      if (aiMsg.content.isNotEmpty && !aiMsg.content.startsWith('⚠ Error:')) {
        log.info('Chat generation finished; elapsed_ms=${requestTimer.elapsedMilliseconds}; response_chars=${aiMsg.content.length}', source: 'Generation');
      }
      isGenerating.value = false;
      streamedResponse.value = '';
      chat.updatedAt = DateTime.now();
      _storage.saveChat(chat);
      chats.refresh();
      if (aiMsg.content.isNotEmpty) {
        await _voice.finishStreamingSpeech();
        if (handsFreeVoiceMode) onVoiceReplyComplete?.call();
      }
    }
  }

  /// Stop current generation.
  void stopGeneration() {
    _llm.stopGeneration();
    isGenerating.value = false;
  }

  /// Update the system prompt for the active chat.
  void updateSystemPrompt(String prompt) {
    systemPrompt.value = prompt;
    final chat = activeChat;
    if (chat != null) {
      chat.systemPrompt = prompt;
      _storage.saveChat(chat);
    }
  }

  /// Set and persist the global system prompt.
  void setGlobalSystemPrompt(String prompt) {
    systemPrompt.value = prompt;
    _storage.globalSystemPrompt = prompt;
  }

  /// Clear global system prompt.
  void clearGlobalSystemPrompt() {
    systemPrompt.value = '';
    _storage.globalSystemPrompt = '';
  }

  void updateTemperature(double temp) {
    temperature.value = temp;
    _storage.defaultTemperature = temp;
  }

  @override
  void onClose() {
    _genSub?.cancel();
    super.onClose();
  }
}
