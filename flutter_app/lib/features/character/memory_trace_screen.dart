import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import '../home/shelf_workbook.dart';
import '../memory/memory_correction_page.dart';
import '../../widgets/book_paper.dart';
import 'package:ai_companion/widgets/empty_state.dart';

import '../../services/api_client.dart';
import '../../widgets/ios_card_group.dart';

/// 检索轨迹保留当时的命中快照。只有点击具体条目后才读取当前可纠正的记忆。
class MemoryTraceScreen extends StatefulWidget {
  final int characterId;
  final String characterName;

  const MemoryTraceScreen({
    super.key,
    required this.characterId,
    required this.characterName,
    this.inHandset = false,
  });

  /// 在房间卡片／嵌套栈内呈现时隐藏自带返回箭头（2026-11-30 三级页入卡）。
  final bool inHandset;

  @override
  State<MemoryTraceScreen> createState() => _MemoryTraceScreenState();
}

class _MemoryTraceScreenState extends State<MemoryTraceScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _traces = [];
  final _corrected = <int>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final traces = await ApiClient().getMemoryTrace(widget.characterId);
      if (!mounted) return;
      setState(() {
        _traces = traces;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = "$e";
        _loading = false;
      });
    }
  }

  String _fmtTime(String? iso) {
    if (iso == null || iso.isEmpty) return "";
    try {
      final t = DateTime.parse(iso).toLocal();
      return "${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} "
          "${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}";
    } catch (_) {
      return "";
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ShelfWorkbook(
      title: l10n.memoryTraceTitle,
      showBack: !widget.inHandset,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    SizedBox(height: MediaQuery.of(context).size.height * 0.22),
                    EmptyState(
                      icon: Icons.cloud_off_rounded,
                      title: l10n.loadFailed,
                      action: OutlinedButton(onPressed: _load, child: Text(l10n.retry)),
                    ),
                  ],
                )
              : _traces.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(l10n.memoryTraceEmpty,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: IosCardColors.subtitle)),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.only(top: 8, bottom: 24),
                        children: [
                          for (int i = 0; i < _traces.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(left: 12, right: 12, bottom: 10),
                              child: _buildTraceCard(context, _traces[i]),
                            ),
                        ],
                      ),
                    ),
    );
  }

  /// 轨迹摘要和可展开的检索步骤。
  Widget _buildTraceCard(BuildContext context, Map<String, dynamic> trace) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final steps = (trace['steps'] as Map?)?.cast<String, dynamic>() ?? {};
    final query = steps['query'] as String? ?? '';
    final route = trace['route'] as String? ?? steps['route'] as String? ?? '';
    final candidates = (steps['candidate_count'] as num?)?.toInt() ??
        (steps['hit_count'] as num?)?.toInt() ??
        0;
    final latency = trace['latency_ms'] as num? ?? steps['latency_ms'] ?? 0;
    final status = trace['status'] as String? ?? '';
    final time = _fmtTime(trace['created_at'] as String?);

    final summary = [
      if (time.isNotEmpty) time,
      if (route.isNotEmpty) route,
      if (candidates > 0) '$candidates',
      '$latency ms',
      if (status.isNotEmpty) status,
    ].join(' · ');

    return BookPaperSection(
      padding: EdgeInsets.zero,
      child: Material(
        type: MaterialType.transparency,
        child: ExpansionTile(
          leading: Icon(Icons.memory, size: 20, color: scheme.primary),
          title: Text(query.isEmpty ? l10n.memoryTraceNoData : query,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: scheme.onSurface)),
          subtitle: Text(summary,
              style: const TextStyle(fontSize: 11, color: IosCardColors.subtitle)),
          shape: const Border(),
          collapsedShape: const Border(),
          childrenPadding: const EdgeInsets.only(left: 16, right: 16, bottom: 12),
          children: [
            if (steps.isNotEmpty) ...[
              _traceStepRow(l10n.memoryTraceQuery,
                  query.isEmpty ? l10n.memoryTraceNoData : query, scheme),
              _traceStepRow(l10n.memoryTraceRoute,
                  route.isEmpty ? l10n.memoryTraceNoData : route, scheme),
              _traceStepRow(l10n.memoryTraceCandidates, '$candidates', scheme),
              _traceStepRow(l10n.memoryTraceLatency, '$latency ms', scheme),
              if (steps['dense_hits'] is List)
                _traceListRow(l10n.memoryTraceDense,
                    (steps['dense_hits'] as List).map((e) => '$e').toList(), scheme),
              if (steps['sparse_hits'] is List)
                _traceListRow(l10n.memoryTraceSparse,
                    (steps['sparse_hits'] as List).map((e) => '$e').toList(), scheme),
              if (steps['rrf_top'] is List)
                _traceListRow(l10n.memoryTraceRrf,
                    (steps['rrf_top'] as List).map((e) => '$e').toList(), scheme),
              if (steps['rerank_top'] is List)
                _traceRerankRow(l10n.memoryTraceRerank, steps['rerank_top'] as List, scheme),
              if (steps['returned'] is List)
                _traceReturnedRow(l10n, steps['returned'] as List, scheme),
            ] else
              _traceStepRow(l10n.memoryTraceSteps, l10n.memoryTraceNoData, scheme),
          ],
        ),
      ),
    );
  }

  Widget _traceStepRow(String label, String value, ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(label,
                style: const TextStyle(fontSize: 12, color: IosCardColors.subtitle)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(value,
                style: TextStyle(fontSize: 13, color: scheme.onSurface,
                    height: 1.4)),
          ),
        ],
      ),
    );
  }

  Widget _traceListRow(String label, List<String> items, ColorScheme scheme) {
    final text = items.isEmpty ? '-' : items.join(', ');
    return _traceStepRow(label, text, scheme);
  }

  /// rerank_top：逐个显示 id / score / importance（has_why 用对勾表示）。
  Widget _traceRerankRow(String label, List items, ColorScheme scheme) {
    final parts = <String>[];
    for (final e in items) {
      if (e is Map) {
        final id = e['id'];
        final score = e['score'];
        final imp = e['importance'];
        final why = e['has_why'] == true ? ' ✓' : '';
        parts.add('$id (score=$score, imp=$imp$why)');
      } else {
        parts.add('$e');
      }
    }
    return _traceStepRow(label, parts.isEmpty ? '-' : parts.join(', '), scheme);
  }

  Widget _traceReturnedRow(AppLocalizations l10n, List items, ColorScheme scheme) {
    if (items.isEmpty) return _traceStepRow(l10n.memoryTraceReturned, '-', scheme);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.memoryTraceReturned, style: const TextStyle(
          fontSize: 12, color: IosCardColors.subtitle,
        )),
        for (final entry in items.whereType<Map>())
          if (entry['id'] case final int id when id > 0)
            BookPaperSection(
              padding: EdgeInsets.zero,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('#$id  ${entry['preview'] ?? ''}', style: const TextStyle(fontSize: 13)),
                subtitle: Text(_corrected.contains(id)
                    ? l10n.memoryUpdatedOk
                    : l10n.memoryCorrection),
                trailing: const Icon(Icons.edit_note, size: 20),
                onTap: () async {
                  final characterId = widget.characterId;
                  final saved = await openMemoryCorrection(context, id,
                      characterId: characterId);
                  if (saved != null && mounted && widget.characterId == characterId) {
                    setState(() => _corrected.add(id));
                  }
                },
              ),
            ),
      ],
    );
  }
}
