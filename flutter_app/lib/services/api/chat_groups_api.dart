import '../api_client.dart';
import '../request_timeouts.dart';

/// ChatGroupApi：家庭群聊（多角色同群聊天 + 用户插话）
extension ChatGroupApi on ApiClient {
  /// 创建家庭群聊
  Future<Map<String, dynamic>> createChatGroup(String name, List<int> characterIds) async {
    final r = await dio.post('/api/v1/chat-groups', data: {
      'name': name,
      'character_ids': characterIds,
    });
    return r.data as Map<String, dynamic>;
  }

  /// 群列表（含成员）
  Future<List<Map<String, dynamic>>> getChatGroups() async {
    final r = await dio.get('/api/v1/chat-groups');
    return parseListItems(r.data, 'items', (j) => j as Map<String, dynamic>);
  }

  /// 删除群
  Future<void> deleteChatGroup(int groupId) async {
    await dio.delete('/api/v1/chat-groups/$groupId');
  }

  /// 拉群：添加角色进群
  Future<Map<String, dynamic>> addChatGroupMembers(
      int groupId, List<int> characterIds) async {
    final r = await dio.post('/api/v1/chat-groups/$groupId/members',
        data: {'character_ids': characterIds});
    return r.data as Map<String, dynamic>;
  }

  /// 移除角色
  Future<Map<String, dynamic>> removeChatGroupMember(
      int groupId, int characterId) async {
    final r = await dio.delete('/api/v1/chat-groups/$groupId/members/$characterId');
    return r.data as Map<String, dynamic>;
  }

  /// 成员静音/取消静音（muted 布尔；静音角色不参与自动选择，被 @ 仍强制回）
  Future<Map<String, dynamic>> setChatGroupMemberMuted(
      int groupId, int characterId, bool muted) async {
    final r = await dio.put('/api/v1/chat-groups/$groupId/members/$characterId',
        data: {'muted': muted});
    return r.data as Map<String, dynamic>;
  }

  /// 群消息（时间正序）
  Future<List<Map<String, dynamic>>> getChatGroupMessages(int groupId, {int limit = 100}) async {
    final r = await dio.get('/api/v1/chat-groups/$groupId/messages', queryParameters: {'limit': limit});
    return parseListItems(r.data, 'items', (j) => j as Map<String, dynamic>);
  }

  /// 用户发言 → 返回 {user_message, replies}
  /// 群回复需同步等待模型生成及解析，超时后不自动重发。
  Future<Map<String, dynamic>> sendChatGroupMessage(int groupId, String content) async {
    final r = await dio.post(
      '/api/v1/chat-groups/$groupId/messages',
      data: {'content': content},
      options: RequestTimeouts.request(wait: RequestTimeouts.chat),
    );
    return r.data as Map<String, dynamic>;
  }
}
