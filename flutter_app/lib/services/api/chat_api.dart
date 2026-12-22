import 'dart:convert';
import 'package:dio/dio.dart';
import '../../models/message.dart';
import '../api_client.dart';
import '../request_timeouts.dart';

/// ChatApi：领域 API 方法（extension 挂到 ApiClient）
extension ChatApi on ApiClient {

  Future<Map<String, dynamic>> createSession(int characterId) async {
    final r = await dio.post(
      '/api/v1/chat/sessions',
      queryParameters: {'character_id': characterId},
    );
    return r.data as Map<String, dynamic>;
  }

  Future<List<ChatMessage>> getMessages(int sessionId, {int skip = 0, int limit = 50}) async {
    final r = await dio.get(
      '/api/v1/chat/sessions/$sessionId/messages',
      queryParameters: {'skip': skip, 'limit': limit},
    );
    final data = r.data as Map<String, dynamic>;
    return (data['messages'] as List)
        .map((j) => ChatMessage.fromJson(j as Map<String, dynamic>))
        .toList();
  }

  Future<Map<String, dynamic>> sendMessage(
    int sessionId,
    String content, {
    String lang = 'zh',
    Map<String, dynamic>? quote,
  }) async {
    final r = await dio.post(
      '/api/v1/chat/send',
      data: {
        'session_id': sessionId,
        'content': content,
        if (quote != null) 'quote': quote,
      },
      options: RequestTimeouts.request(
        wait: RequestTimeouts.chat,
        headers: {'X-Lang': lang},
      ),
    );
    return r.data as Map<String, dynamic>;
  }

  /// SSE 流式发送：POST /sessions/{id}/messages/stream，逐 `data:` 行解析事件回调 onEvent。
  ///
  /// 事件：{type:user_message|delta|block|done|error|cold_war, ...}。流结束（服务器关闭）或
  /// 出错时返回；调用方用 onEvent 处理增量渲染（delta 打字机 / block·done 确认替换 / error 回退）。
  Future<void> streamMessage(
    int sessionId,
    String content, {
    String lang = 'zh',
    Map<String, dynamic>? quote,
    bool tts = false,
    bool saveUserMessage = true,
    required void Function(Map<String, dynamic> event) onEvent,
    void Function()? onDispatch,
    Duration idleWatchdogLimit = RequestTimeouts.generation,
  }) async {
    var dispatched = false;
    void markDispatched() {
      if (dispatched) return;
      dispatched = true;
      onDispatch?.call();
    }

    final r = await dio.post(
      '/api/v1/chat/sessions/$sessionId/messages/stream',
      data: {
        'content': content,
        if (quote != null) 'quote': quote,
        if (tts) 'tts': true,
        if (!saveUserMessage) 'save_user_message': false,
      },
      // 一旦请求体开始交给网络层，就无法再断定服务端未收到。
      onSendProgress: (count, _) {
        if (count > 0) markDispatched();
      },
      options: RequestTimeouts.request(
        headers: {'X-Lang': lang},
        responseType: ResponseType.stream,
        connection: const Duration(seconds: 30),
        send: const Duration(seconds: 60),
        wait: idleWatchdogLimit,
      ),
    );
    markDispatched();
    // Dio 5.11 负责等响应头和按字节重置空闲计时，含首段及每隔 15s 的
    // : ping 心跳。避免再按整行设第二个计时器，慢速分片不会提前断开。
    final body = r.data as ResponseBody;
    final lines = body.stream
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      final event = parseSseDataLine(line);
      if (event != null) onEvent(event);
    }
  }

  Future<Map<String, dynamic>> uploadChatImage(
    int sessionId,
    MultipartFile file, {
    int userId = 1,
    String caption = "",
    String lang = 'zh',
  }) async {
    final form = FormData.fromMap({
      'file': file,
      'user_id': userId,
      if (caption.trim().isNotEmpty) 'caption': caption.trim(),
    });
    final r = await dio.post(
      '/api/v1/chat/sessions/$sessionId/image',
      data: form,
      options: RequestTimeouts.request(
        headers: {'X-Lang': lang},
        contentType: 'multipart/form-data',
        send: RequestTimeouts.transfer,
        wait: RequestTimeouts.chat,
      ),
    );
    return r.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> uploadChatFile(
    int sessionId,
    MultipartFile file, {
    String lang = 'zh',
  }) async {
    final form = FormData.fromMap({
      'file': file,
    });
    final r = await dio.post(
      '/api/v1/chat/sessions/$sessionId/file',
      data: form,
      options: RequestTimeouts.request(
        headers: {'X-Lang': lang},
        contentType: 'multipart/form-data',
        send: RequestTimeouts.transfer,
        wait: RequestTimeouts.chat,
      ),
    );
    return r.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> uploadChatVoice(
    int sessionId,
    MultipartFile file, {
    int durationSec = 0,
    String lang = 'zh',
  }) async {
    final form = FormData.fromMap({
      'file': file,
      'duration': '$durationSec',
    });
    final r = await dio.post(
      '/api/v1/chat/sessions/$sessionId/voice',
      data: form,
      options: RequestTimeouts.request(
        headers: {'X-Lang': lang},
        contentType: 'multipart/form-data',
        connection: const Duration(seconds: 30),
        send: RequestTimeouts.transfer,
        wait: RequestTimeouts.chat,
      ),
    );
    return r.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> getUnreadCounts() async {
    final r = await dio.get("/api/v1/chat/unread");
    return r.data as Map<String, dynamic>;
  }

  Future<void> markSessionRead(int sessionId) async {
    await dio.post("/api/v1/chat/sessions/$sessionId/read");
  }

  Future<Map<String, dynamic>> getMessage(int messageId) async {
    final r = await dio.get("/api/v1/chat/messages/$messageId");
    return r.data as Map<String, dynamic>;
  }

  Future<void> deleteMessage(int messageId) async {
    await dio.delete("/api/v1/chat/messages/$messageId");
  }

  Future<Map<String, dynamic>> getArchive(
    int sessionId, {
    bool includeMessages = true,
  }) async {
    final r = await dio.get(
      '/api/v1/chat/sessions/$sessionId/archive',
      queryParameters: {
        if (!includeMessages) 'include_messages': false,
      },
    );
    return r.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> getArchiveDay(int sessionId, String date) async {
    final r = await dio.get(
      '/api/v1/chat/sessions/$sessionId/archive/$date',
    );
    return r.data as Map<String, dynamic>;
  }

  /// 发送表情消息（自定义/市场贴图）：引用图片，AI 经表情名 + 含义描述理解
  Future<Map<String, dynamic>> sendEmojiMessage(
    int sessionId,
    String emojiUrl,
    String name, {
    String lang = 'zh',
    String meaning = '',
  }) async {
    final r = await dio.post(
      '/api/v1/chat/sessions/$sessionId/emoji',
      data: {'emoji_url': emojiUrl, 'name': name, 'meaning': meaning},
      options: RequestTimeouts.request(
        headers: {'X-Lang': lang},
        send: const Duration(seconds: 30),
        wait: RequestTimeouts.chat,
      ),
    );
    return r.data as Map<String, dynamic>;
  }
}


/// 解析 SSE 单行 `data: {...}`，返回事件 JSON；非事件行/非法 JSON 返回 null。
///
/// 供 chat_provider 事件处理与单元测试复用。
Map<String, dynamic>? parseSseDataLine(String line) {
  final trimmed = line.trim();
  if (trimmed.isEmpty) return null;
  if (!trimmed.startsWith('data: ')) return null;
  final payload = trimmed.substring('data: '.length).trim();
  if (payload.isEmpty) return null;
  try {
    return jsonDecode(payload) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}
