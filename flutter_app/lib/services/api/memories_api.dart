import '../../models/memory.dart';
import '../../models/memory_history.dart';
import '../../models/memory_derivations.dart';
import '../../models/memory_why.dart';
import '../../models/memory_lifecycle.dart';
import '../api_client.dart';
import '../request_timeouts.dart';

typedef MemoryCorrectionEntry = ({
  int id,
  String revision,
  String content,
  String source,
  String? relation,
  bool pinned,
  String? epistemicStatus,
});

typedef CorrectionSourceKey = ({String kind, int id});
typedef CorrectionSource = ({
  CorrectionSourceKey key,
  String revision,
  String content,
});

typedef MemoryCorrectionPreview = ({
  MemoryCorrectionEntry memory,
  List<MemoryCorrectionEntry> related,
  bool truncated,
  List<CorrectionSource> conflicts,
  bool conflictsTruncated,
});

MemoryCorrectionEntry _correctionEntry(Map item) {
  final id = item['id'] as int;
  final revision = item['revision'] as String;
  if (id <= 0 || revision.isEmpty) {
    throw const FormatException('Invalid correction entry');
  }
  return (
    id: id,
    revision: revision,
    content: item['content'] as String,
    source: (item['source_label'] as String? ?? '').trim(),
    relation: item['relation'] as String?,
    pinned: item['is_pinned'] == true,
    epistemicStatus: item['epistemic_status'] as String?,
  );
}

/// MemoriesApi：领域 API 方法（extension 挂到 ApiClient）
extension MemoriesApi on ApiClient {

  Future<List<Memory>> getMemories({int? characterId}) async {
    final res = await getMemoriesWithTotal(characterId: characterId);
    return res.memories;
  }

  Future<({List<Memory> memories, int total})> getMemoriesWithTotal({int? characterId}) async {
    final params = <String, dynamic>{'limit': 2000};
    if (characterId != null) params['character_id'] = characterId;
    final r = await dio.get('/api/v1/memories', queryParameters: params,
        options: RequestTimeouts.request(wait: RequestTimeouts.transfer));
    final data = r.data as Map<String, dynamic>;
    final memories = (data['memories'] as List)
        .map((j) => Memory.fromJson(j as Map<String, dynamic>))
        .toList();
    return (memories: memories, total: data['total'] as int? ?? memories.length);
  }

  /// P2-11（2026-09-28）：回拉单条记忆的**完整**记录。
  ///
  /// 织库等入口传给详情页的 Memory 是精简对象（只映射了 id/类型/内容/重要度等，
  /// 没有 why_it_matters），导致详情页「意义」卡片永远不显示。
  /// GET /api/v1/memories/{id} 返回完整 MemoryResponse，前端建好后回拉一次补齐。
  Future<Memory> getMemory(int id) async {
    final r = await dio.get("/api/v1/memories/$id");
    return Memory.fromJson(Map<String, dynamic>.from(r.data as Map));
  }

  Future<void> updateMemory(int id, Map<String, dynamic> data) async {
    await dio.patch("/api/v1/memories/$id", data: data);
  }

  Future<MemoryCorrectionPreview> previewMemoryCorrection(
    int id, {
    int? characterId,
  }) async {
    final response = await dio.get('/api/v1/memories/$id/correction');
    final data = response.data as Map;
    final memory = data['memory'] as Map;
    if (data['status'] != 'ok' || memory['id'] != id ||
        (characterId != null && memory['character_id'] != characterId)) {
      throw const FormatException('Invalid correction target');
    }
    final ids = {id};
    final related = <MemoryCorrectionEntry>[];
    for (final row in data['related'] as List) {
      final entry = _correctionEntry(row as Map);
      if (!ids.add(entry.id) ||
          !const {'derived', 'same_source', 'linked', 'duplicate'}.contains(entry.relation)) {
        throw const FormatException('Invalid related memory');
      }
      related.add(entry);
    }
    final sources = <CorrectionSource>[];
    final seen = <CorrectionSourceKey>{};
    for (final row in data['conflicts'] as List? ?? const []) {
      final key = (kind: row['kind'] as String, id: row['id'] as int);
      final revision = row['revision'] as String;
      final scope = key.kind == 'user_fact' ? 'account' : 'character';
      if (!const {'user_fact', 'relationship_summary', 'pinned', 'world_setting'}.contains(key.kind) ||
          key.id <= 0 || revision.isEmpty || !seen.add(key) ||
          row['scope'] != scope || (key.kind == 'pinned' && !ids.add(key.id))) {
        throw const FormatException('Invalid independent correction source');
      }
      sources.add((key: key, revision: revision, content: row['content'] as String));
    }
    return (
      memory: _correctionEntry(memory),
      conflicts: sources,
      conflictsTruncated: data['conflicts_truncated'] == true,
      related: related,
      truncated: data['truncated'] as bool,
    );
  }

  Future<String> correctMemory(
    MemoryCorrectionPreview preview, {
    required String content,
    required Set<int> retire,
    Set<CorrectionSourceKey> retireConflicts = const {},
  }) async {
    final id = preview.memory.id;
    final selected = preview.conflicts.where((c) => retireConflicts.contains(c.key)).toList();
    if (selected.length != retireConflicts.length) {
      throw const FormatException('Unknown correction source');
    }
    final response = await dio.post('/api/v1/memories/$id/correction', data: {
      'revision': preview.memory.revision,
      'content': content,
      if (selected.isNotEmpty)
        'retire_conflicts': [
          for (final item in selected)
            {'kind': item.key.kind, 'id': item.key.id, 'revision': item.revision},
        ],
      'retire': [
        for (final entry in preview.related)
          if (retire.contains(entry.id))
            {'id': entry.id, 'revision': entry.revision},
      ],
    });
    final result = response.data as Map;
    if (result['status'] != 'ok' || result['memory_id'] != id) {
      throw const FormatException('Invalid correction response');
    }
    if (selected.isNotEmpty) {
      final confirmed = <CorrectionSourceKey>{
        for (final item in result['retired_conflicts'] as List? ?? const [])
          (kind: item['kind'] as String, id: item['id'] as int),
      };
      if (confirmed.length != selected.length || !confirmed.containsAll(retireConflicts)) {
        throw const FormatException('Unconfirmed source retirement');
      }
    }
    return result['content'] as String;
  }

  Future<void> deleteMemory(int id) async {
    await dio.delete('/api/v1/memories/$id');
  }

  Future<void> updateMemoryContent(int id, String content) async {
    await dio.patch('/api/v1/memories/$id/content', data: {'content': content});
  }

  /// 批 0-2 / M1b「这是真的」：认可一条手机观察记忆（后端只升认知状态，来源保持不变）。
  Future<void> acceptPerceptionMemory(int id) async {
    await updateMemory(id, {'epistemic_status': 'FACT'});
  }

  /// 批 0-2 / M1b「不记住」：撤回＝归档（复用既有 is_archived，不删行、可逆）。
  Future<void> archiveMemory(int id) async {
    await updateMemory(id, {'is_archived': true});
  }

  /// 记忆链条全时间线（同链 root→branch… 时间升序，含自身；未建链时仅自身）。
  ///
  /// 旧实现走 `DELETE /{id}/tree?cascade=false` 借删除接口读子节点（只看子、且动词不当），
  /// 叶子/单节点记忆在链条卡里一律显示为空——改走只读的 GET /{id}/chain。
  Future<List<MemoryNode>> getMemoryChain(int id) async {
    final r = await dio.get('/api/v1/memories/$id/chain');
    final data = r.data as Map<String, dynamic>;
    return (data['chain'] as List)
        .map((j) => MemoryNode.fromJson(j as Map<String, dynamic>))
        .toList();
  }

  /// RC2 G1：记忆「修正历史」（只读 GET，复用后端既有接口）。
  ///
  /// 形状错误 / memory_id 与服务请求不一致一律抛 [FormatException]，
  /// 由详情页呈现「加载失败」，不能伪装成「暂无修正记录」。
  Future<MemoryHistory> getMemoryHistory(int id) async {
    final r = await dio.get('/api/v1/memories/$id/history');
    final raw = r.data;
    if (raw is! Map) {
      throw const FormatException('memory history: payload is not an object');
    }
    final history = MemoryHistory.fromJson(Map<String, dynamic>.from(raw));
    if (history.memoryId != id) {
      throw const FormatException('memory history: memory_id mismatch');
    }
    return history;
  }

  /// RC2 G2：记忆派生关系（只读 GET，两方向独立分页）。
  ///
  /// 形状错误 / memory_id 与请求不一致一律抛 [FormatException]，由 UI 走失败态。
  Future<MemoryDerivations> getMemoryDerivations(
    int id, {
    int limit = 20,
    String? parentsCursor,
    String? childrenCursor,
  }) async {
    final params = <String, dynamic>{'limit': limit};
    if (parentsCursor != null) params['parents_cursor'] = parentsCursor;
    if (childrenCursor != null) params['children_cursor'] = childrenCursor;
    final r = await dio.get('/api/v1/memories/$id/derivations',
        queryParameters: params);
    final raw = r.data;
    if (raw is! Map) {
      throw const FormatException('memory derivations: payload is not an object');
    }
    final data = MemoryDerivations.fromJson(Map<String, dynamic>.from(raw));
    if (data.memoryId != id) {
      throw const FormatException('memory derivations: memory_id mismatch');
    }
    return data;
  }

  /// RC2 G5：记忆「为什么记住」来源链（只读 GET）。
  ///
  /// 形状错误 / memory_id 与请求不一致一律抛 [FormatException]，由详情页走失败态；
  /// `has_source=false` 是服务端明确回答（老记忆/闸前写入），不是错误。
  Future<MemoryWhy> getMemoryWhy(int id) async {
    final r = await dio.get('/api/v1/memories/$id/why');
    final raw = r.data;
    if (raw is! Map) {
      throw const FormatException('memory why: payload is not an object');
    }
    final why = MemoryWhy.fromJson(Map<String, dynamic>.from(raw));
    if (why.memoryId != id) {
      throw const FormatException('memory why: memory_id mismatch');
    }
    return why;
  }

  /// RC2 M3/M4：记忆「生命周期」只读投影。
  ///
  /// 形状错误 / memory_id 与请求不一致一律抛 [FormatException]，由详情页走失败态。
  /// 404 不在这里吞：flag 关（功能未开放）与记忆不存在共用 404，由调用方按
  /// `DioException` 的 statusCode 判别后隐藏卡片（不伪装成失败态或空态）。
  Future<MemoryLifecycle> getMemoryLifecycle(int id) async {
    final r = await dio.get('/api/v1/memories/$id/lifecycle');
    final raw = r.data;
    if (raw is! Map) {
      throw const FormatException('memory lifecycle: payload is not an object');
    }
    final data = MemoryLifecycle.fromJson(Map<String, dynamic>.from(raw));
    if (data.memoryId != id) {
      throw const FormatException('memory lifecycle: memory_id mismatch');
    }
    return data;
  }

  Future<void> deleteMemoryCascade(int id) async {
    await dio.delete('/api/v1/memories/$id/tree', queryParameters: {'cascade': 'true'});
  }

  Future<Map<String, dynamic>> summarizeMemories(int characterId, String memoryType, {bool force = false}) async {
    final r = await dio.post(
      '/api/v1/memories/$characterId/summarize',
      queryParameters: {'memory_type': memoryType, if (force) 'force': 'true'},
    );
    return r.data as Map<String, dynamic>;
  }
}
