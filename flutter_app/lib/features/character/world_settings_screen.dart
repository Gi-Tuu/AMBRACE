import "dart:convert";
import "package:flutter/material.dart";
import "package:dio/dio.dart";
import '../home/shelf_workbook.dart';
import "package:ai_companion/l10n/app_localizations.dart";
import "../../services/api_client.dart";
import "../../widgets/ios_card_group.dart";
import "package:ai_companion/theme/tokens.dart";
import '../../widgets/scene_dialog.dart';

part 'lorebook_screen.dart';

// The API counts Unicode code points after trimming, not UTF-16 code units.
const _worldLimit = 200;

bool _entryChanged(Object error) =>
    error is DioException && const {404, 409}.contains(error.response?.statusCode);

/// 以服务端审核状态为准。仅旧服务无标记时按作者区分，临时动态单列。
class WorldSettingsScreen extends StatefulWidget {
  const WorldSettingsScreen({super.key, required this.characterId, this.inHandset = false});

  final int characterId;

  /// 在房间卡片／嵌套栈内呈现时隐藏自带返回箭头（2026-11-30 三级页入卡）。
  final bool inHandset;

  @override
  State<WorldSettingsScreen> createState() => _WorldSettingsScreenState();
}

class _WorldSettingsScreenState extends State<WorldSettingsScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _triggers = [];
  List<Map<String, dynamic>> _inactive = [];
  final Set<int> _expandedIds = {};
  final Map<int, Map<String, dynamic>> _historyById = {};
  final Set<int> _historyLoading = {};
  bool? _suggestions;
  bool _suggestionsAvailable = false;
  Set<int> _omittedWorld = {}, _omittedLorebook = {};
  bool _selectMode = false;
  bool _busy = false;
  int _loadVersion = 0;

  // IDs are unique within each store, not across them.
  final Set<(bool, int)> _selectedIds = {};
  (bool, int) _key(Map<String, dynamic> row) =>
      (row.containsKey('keywords'), row['id'] as int);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(WorldSettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.characterId != oldWidget.characterId) {
      _busy = false;
      _items = _triggers = _inactive = [];
      _load();
    }
  }

  Future<void> _load() async {
    final version = ++_loadVersion;
    setState(() {
      _loading = true;
      _error = null;
      _expandedIds.clear();
      _historyById.clear();
      _historyLoading.clear();
      _selectMode = false;
      _selectedIds.clear();
    });
    try {
      final data = await ApiClient().getWorldSettings(widget.characterId);
      if (!mounted || version != _loadVersion) return;
      List<Map<String, dynamic>> records(String field) =>
          (data[field] as List? ?? const []).cast<Map<String, dynamic>>();
      Set<int> ids(String field) => (data[field] as List? ?? const []).cast<int>().toSet();
      setState(() {
        _items = records('items');
        _triggers = records('lorebook');
        _inactive = records('inactive');
        _suggestions = data['suggestions_enabled'] as bool?;
        _suggestionsAvailable = data['suggestions_available'] == true;
        _omittedWorld = ids('omitted_world_ids');
        _omittedLorebook = ids('omitted_lorebook_ids');
        _loading = false;
      });
    } catch (e) {
      if (!mounted || version != _loadVersion) return;
      setState(() { _error = "$e"; _loading = false; });
    }
  }

  bool _isPending(Map<String, dynamic> row) =>
      row['is_transient'] != true && (row['pending_review'] as bool? ?? row['author'] != 'user');

  List<Map<String, dynamic>> get _mine => _items.where((e) =>
      e['is_transient'] != true && !_isPending(e) && e['author'] == 'user').toList();

  List<Map<String, dynamic>> get _established => _items.where((e) =>
      e['is_transient'] != true && !_isPending(e) && e['author'] != 'user').toList();

  List<Map<String, dynamic>> get _pending => _items.where(_isPending).toList();

  List<Map<String, dynamic>> get _transient =>
      _items.where((e) => e['is_transient'] == true).toList();

  bool _canSelect(Map<String, dynamic> row) =>
      row['can_restore'] != false || row['is_transient'] == true || _isPending(row);

  Iterable<Map<String, dynamic>> get _selectable => _items.where(_canSelect).followedBy(
      _triggers.where((e) => e['active'] == true && e['revision'] != null));

  bool get _allSelected => _selectable.isNotEmpty && _selectedIds.length == _selectable.length;

  void _enterSelect() {
    setState(() {
      _selectMode = true;
      _selectedIds.clear();
    });
  }

  void _exitSelect() {
    setState(() {
      _selectMode = false;
      _selectedIds.clear();
    });
  }

  void _toggleItem(Map<String, dynamic> item) {
    final key = _key(item);
    setState(() {
      if (!_selectedIds.remove(key)) _selectedIds.add(key);
    });
  }

  void _toggleSelectAll() {
    setState(() {
      if (_allSelected) {
        _selectedIds.clear();
      } else {
        _selectedIds.addAll(_selectable.map(_key));
      }
    });
  }

  Future<void> _change(Future<void> Function() action) async {
    if (_busy) return;
    final version = _loadVersion;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (!mounted || version != _loadVersion) return;
      final l10n = AppLocalizations.of(context)!;
      final stale = _entryChanged(e);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(stale ? l10n.worldFactChanged : l10n.saveFailed)),
      );
      if (!stale) return;
    } finally {
      if (mounted && version == _loadVersion) setState(() => _busy = false);
    }
    if (mounted && version == _loadVersion) await _load();
  }

  Future<void> _pause(int characterId, Map<String, dynamic> row) {
    final (trigger, id) = _key(row);
    if (trigger) {
      return ApiClient().setLorebookActive(characterId, id, false, row['revision'] as String);
    }
    return ApiClient().deleteWorldFact(characterId, id, revision: row['revision'] as String?);
  }

  Future<void> _pauseSelected() async {
    final selected = _selectable.where((e) => _selectedIds.contains(_key(e))).toList();
    if (selected.isEmpty || _busy) return;
    final characterId = widget.characterId;
    final l10n = AppLocalizations.of(context)!;
    final ok = await showSceneDialog<bool>(
      context: context,
      builder: (ctx) => SceneDialog(
        title: Text(l10n.worldPauseSelectedTitle(selected.length)),
        content: Text(l10n.worldPauseSelectedBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.worldPause)),
        ],
      ),
    );
    if (!mounted || characterId != widget.characterId || ok != true) return;
    await _change(() async {
      var failed = 0;
      for (final row in selected) {
        try {
          await _pause(characterId, row);
        } catch (_) {
          failed++;
        }
      }
      if (mounted && characterId == widget.characterId && failed > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.worldPauseFailed(failed))),
        );
      }
    });
  }

  Future<void> _openEditor([Map<String, dynamic>? trigger]) async {
    final characterId = widget.characterId;
    final result = await showSceneDialog<bool>(
      context: context,
      builder: (_) => _WorldEntryEditor(characterId: characterId, item: trigger),
    );
    await _finishEdit(characterId, result);
  }

  Future<void> _edit(Map<String, dynamic> item) async {
    final l10n = AppLocalizations.of(context)!;
    final characterId = widget.characterId;
    final pending = _isPending(item);
    final previous = item['object_value'] as String;
    final id = item['id'] as int;
    final revision = item['revision'] as String?;
    var draft = previous;
    var saving = false;
    var reviewing = false;
    String? error;
    final result = await showSceneDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          final length = draft.trim().runes.length;
          final tooLong = length > _worldLimit && draft.trim() != previous.trim();
          Future<void> save() async {
            final text = draft.trim();
            if (saving || tooLong || text.isEmpty) return;
            if (!pending && text == previous) {
              Navigator.pop(ctx);
              return;
            }
            refresh(() { saving = true; error = null; });
            try {
              final api = ApiClient();
              List<Map<String, dynamic>> retire = [];
              if (revision != null && item['is_transient'] != true) {
                final matches = await api.previewWorldConflicts(characterId, id, text);
                if (!ctx.mounted) return;
                if (matches.isNotEmpty) {
                  refresh(() => reviewing = true);
                  final selection = await _review(ctx, text, matches, l10n);
                  if (!ctx.mounted) return;
                  refresh(() {
                    reviewing = false;
                    saving = selection != null;
                  });
                  if (selection == null) return;
                  retire = selection;
                }
              }
              await api.updateWorldFact(characterId, id, content: text,
                  previousValue: previous, revision: revision, retireMemories: retire);
              if (ctx.mounted) Navigator.pop(ctx, true);
            } catch (e) {
              if (!ctx.mounted) return;
              if (_entryChanged(e)) {
                Navigator.pop(ctx, false);
              } else {
                refresh(() { saving = false; error = l10n.saveFailed; });
              }
            }
          }

          return SceneDialog(
            title: Text(pending ? l10n.worldFactReview : l10n.edit),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(
                initialValue: previous,
                enabled: !saving,
                onChanged: (text) => refresh(() => draft = text),
                minLines: 2, maxLines: 6,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: l10n.worldFactContentHint,
                  counterText: '$length / $_worldLimit',
                  counterStyle: tooLong ? const TextStyle(color: AppColors.error) : null,
                  border: const UnderlineInputBorder(),
                ),
              ),
              if (saving && !reviewing) const LinearProgressIndicator(minHeight: 2),
              if (error != null) Text(error!, style: const TextStyle(color: AppColors.error)),
            ]),
            actions: [
              TextButton(onPressed: saving ? null : () => Navigator.pop(ctx), child: Text(l10n.cancel)),
              TextButton(onPressed: saving || tooLong || length == 0 ? null : save, child: Text(pending ? l10n.confirm : l10n.save)),
            ],
          );
        },
      ),
    );
    await _finishEdit(characterId, result);
  }

  // null = cancelled, false = stale, true = written. Never retry the write on another version.
  Future<void> _finishEdit(int characterId, bool? result) async {
    if (!mounted || characterId != widget.characterId || result == null) return;
    final l10n = AppLocalizations.of(context)!;
    if (!result) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.worldFactChanged)));
    }
    await _load();
  }

  Future<List<Map<String, dynamic>>?> _review(
    BuildContext ctx, String text, List<Map<String, dynamic>> matches, AppLocalizations l10n,
  ) {
    final selected = <int>{};
    return showSceneDialog<List<Map<String, dynamic>>>(
      context: ctx,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, refresh) => SceneDialog(
          title: Text(l10n.memoryCorrectionConflicts),
          content: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(l10n.worldConflictsHint),
            for (final row in matches)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: selected.contains(row['id']),
                title: Text(row['content'] as String),
                subtitle: Text(_sourceLine(row, l10n)),
                onChanged: (value) => refresh(() {
                  final id = row['id'] as int;
                  if (value == true) {
                    selected.add(id);
                  } else {
                    selected.remove(id);
                  }
                }),
              ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: Text(l10n.cancel)),
            TextButton(
              onPressed: () => Navigator.pop(dialog,
                  matches.where((e) => selected.contains(e['id'])).toList()),
              child: Text(l10n.confirm),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmRemoval(Map<String, dynamic> row) async {
    final l10n = AppLocalizations.of(context)!;
    final characterId = widget.characterId;
    final trigger = row.containsKey('keywords');
    final permanent = row['is_transient'] == true || row['can_restore'] == false;
    final reject = !trigger && _isPending(row);
    final label = reject ? l10n.reject : trigger || permanent ? l10n.delete : l10n.worldPause;
    final ok = await showSceneDialog<bool>(
      context: context,
      builder: (ctx) => SceneDialog(
        title: Text(trigger || (permanent && !reject) ? l10n.confirmDelete : label),
        content: Text((trigger ? row['content'] : row['object_value']) as String),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(label)),
        ],
      ),
    );
    if (!mounted || widget.characterId != characterId || ok != true) return;
    await _change(() => trigger
        ? ApiClient().deleteLorebook(characterId, row['id'] as int, revision: row['revision'] as String?)
        : _pause(characterId, row));
  }

  /// 展开/收起某条事实的「修正历史」，首次展开时拉取只读历史接口（缓存避免重复请求）。
  Future<void> _toggleHistory(Map<String, dynamic> item) async {
    final version = _loadVersion;
    final id = item['id'] as int;
    final willExpand = !_expandedIds.contains(id);
    setState(() { willExpand ? _expandedIds.add(id) : _expandedIds.remove(id); });
    if (!willExpand || _historyById.containsKey(id) || _historyLoading.contains(id)) return;
    setState(() { _historyLoading.add(id); });
    try {
      final history = await ApiClient().getWorldFactHistory(widget.characterId, id);
      if (!mounted || version != _loadVersion) return;
      setState(() { _historyById[id] = history; });
    } catch (_) {
      if (!mounted || version != _loadVersion) return;
      // 失败不缓存空结果、并收回展开态：用户可再次点击重试（只读接口，失败无副作用）
      final l10n = AppLocalizations.of(context)!;
      setState(() { _expandedIds.remove(id); });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.worldFactHistoryLoadFailed)),
      );
    } finally {
      if (mounted && version == _loadVersion) setState(() { _historyLoading.remove(id); });
    }
  }

  String _sourceLine(Map<String, dynamic> item, AppLocalizations l10n) {
    final name = switch (item['source'] ?? item['author']) {
      'chat' => l10n.sourceChat,
      'diary' => l10n.sourceDiary,
      'moment' => l10n.sourceMoment,
      'perception' => l10n.sourcePerception,
      'bio' => l10n.sourceBio,
      'status' || 'life_activity' => l10n.sourceStatus,
      'relationship' => l10n.sourceRelationship,
      'extractor' || 'extracted' || 'curated' => l10n.sourceExtracted,
      'user' || 'setting' || 'manual' || 'user_setting' => l10n.memorySourceUser,
      'system' => l10n.memorySourceSystem,
      _ => item['author'] == 'user' ? l10n.memorySourceUser : l10n.memorySourceUnknown,
    };
    final date = item['asserted_at'] ?? item['created_at'];
    return [name, if (date != null) _day(date)].join(' · ');
  }

  Widget _buildFactRow(
    Map<String, dynamic> item,
    AppLocalizations l10n,
    ColorScheme scheme, {
    bool inactive = false,
  }) {
    final (trigger, id) = _key(item);
    final expanded = !trigger && _expandedIds.contains(id);
    final pending = !trigger && !inactive && _isPending(item);
    final omitted = !inactive && (trigger ? _omittedLorebook : _omittedWorld).contains(id);
    final keywords = _words(item['keywords']);
    final revision = item['revision'] as String?;
    final characterId = widget.characterId;
    final label = trigger ? item['title'] as String : item['object_value'] as String;
    if (_selectMode) {
      if (inactive || (trigger && revision == null)) return const SizedBox.shrink();
      return CheckboxListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        controlAffinity: ListTileControlAffinity.leading,
        value: _selectedIds.contains(_key(item)),
        onChanged: (_) => _toggleItem(item),
        title: Text(label),
        subtitle: trigger ? Text(item['content'] as String) : null,
      );
    }

    void open() => trigger ? _openEditor(item) : _edit(item);
    final permanent = item['is_transient'] == true || item['can_restore'] == false || pending;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: inactive && !trigger ? null : open,
          onLongPress: trigger ? () => _confirmRemoval(item) : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 4, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 14, color: scheme.onSurface,
                  fontWeight: trigger ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
              if (trigger) Text(item['content'] as String),
              if (omitted)
                Text(l10n.worldOmitted, style: TextStyle(fontSize: 12, color: scheme.primary)),
              Row(children: [
                Expanded(
                  child: Text(
                    trigger
                        ? (keywords.isEmpty ? l10n.worldNoKeywords : keywords.join(' · '))
                        : _sourceLine(item, l10n),
                    style: const TextStyle(fontSize: 12, color: IosCardColors.subtitle),
                  ),
                ),
                if (!trigger)
                  IconButton(
                    icon: Icon(Icons.history, size: 20,
                        color: expanded ? scheme.primary : IosCardColors.subtitle),
                    tooltip: l10n.worldFactHistory,
                    onPressed: () => _toggleHistory(item),
                  ),
                if (!inactive || trigger)
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 20),
                    tooltip: pending ? l10n.worldFactReview : l10n.edit,
                    onPressed: open,
                  ),
                if (inactive && revision != null && item['can_restore'] != false)
                  IconButton(
                    icon: const Icon(Icons.restore, size: 20),
                    tooltip: l10n.worldRestore,
                    onPressed: () => _change(() => trigger
                        ? ApiClient().setLorebookActive(characterId, id, true, revision)
                        : ApiClient().restoreWorldFact(characterId, id, revision)),
                  )
                else if (!inactive && trigger && revision != null)
                  IconButton(
                    icon: const Icon(Icons.pause_circle_outline, size: 20),
                    tooltip: l10n.worldPause,
                    onPressed: () => _change(() => _pause(characterId, item)),
                  )
                else if (!inactive && !trigger)
                  IconButton(
                    icon: Icon(permanent ? Icons.close : Icons.pause_circle_outline, size: 20),
                    tooltip: pending ? l10n.reject : permanent ? l10n.delete : l10n.worldPause,
                    onPressed: () => _confirmRemoval(item),
                  ),
              ]),
            ]),
          ),
        ),
        if (expanded)
          Container(
            color: scheme.surface.withValues(alpha: 0.5),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: _historyLoading.contains(id)
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : _buildHistoryPanel(id, l10n),
          ),
      ],
    );
  }

  /// 一组设定（空组整组不渲染，免得页面上挂着两个空标题）。
  Widget _buildGroup(
    String title,
    List<Map<String, dynamic>> items,
    AppLocalizations l10n,
    ColorScheme scheme, {
    bool inactive = false,
  }) {
    if (_selectMode) {
      items = items.where((row) => row.containsKey('keywords') || _canSelect(row)).toList();
    }
    if (items.isEmpty) return const SizedBox.shrink();
    return IosCardGroup(
      title: title,
      children: [
        for (int i = 0; i < items.length; i++) ...[
          if (i > 0) const IosCardDivider(),
          _buildFactRow(items[i], l10n, scheme, inactive: inactive),
        ],
      ],
    );
  }

  /// 历史面板：版本链（含当前 + 已取代旧版）。
  Widget _buildHistoryPanel(int id, AppLocalizations l10n) {
    final history = _historyById[id];
    if (history == null) {
      return const SizedBox.shrink();
    }
    final versions = (history['versions'] as List?) ?? [];
    if (versions.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text(l10n.worldFactHistoryEmpty,
            style: const TextStyle(fontSize: 12, color: IosCardColors.subtitle)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Text(l10n.worldFactHistory,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600,
                  color: IosCardColors.subtitle)),
        ),
        for (final v in versions) _historyVersion(v as Map<String, dynamic>, l10n, Theme.of(context).colorScheme),
        // 后端有版本上限（超限只回最近 N 版）：用省略号提示还有更早版本，不臆造具体条数
        if (history['truncated'] == true)
          const Padding(
            padding: EdgeInsets.only(left: 12, bottom: 4),
            child: Text('…', style: TextStyle(fontSize: 12, color: IosCardColors.subtitle)),
          ),
      ],
    );
  }

  /// ISO 时间串 → 日期（取前 10 位），空值/异常回落 '-'。
  String _day(Object? iso) {
    final s = iso is String ? iso : '';
    return s.length >= 10 ? s.substring(0, 10) : '-';
  }

  /// 历史版本行（含值、状态、作者、时间）。
  Widget _historyVersion(Map<String, dynamic> v, AppLocalizations l10n, ColorScheme scheme) {
    final isCurrent = v['status'] == 'active';
    final author = v['author'] ?? '-';
    final asserted = _day(v['asserted_at']);
    final superseded = _day(v['superseded_at']);
    final statusText = isCurrent ? l10n.worldFactHistoryCurrentLabel : l10n.worldFactHistorySuperseded;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: isCurrent
                      ? scheme.primaryContainer
                      : IosCardColors.subtitle.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  statusText,
                  style: TextStyle(
                    fontSize: 10,
                    color: isCurrent ? scheme.primary : IosCardColors.subtitle,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  "${v['object_value'] ?? ''}",
                  style: const TextStyle(fontSize: 13, color: IosCardColors.subtitle),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            "${l10n.worldFactHistoryAuthor}：$author · "
            "${l10n.worldFactHistoryAsserted}：$asserted · "
            "${l10n.worldFactHistorySupersededAt}：$superseded",
            style: const TextStyle(fontSize: 11, color: IosCardColors.subtitle),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      // 多选模式下返回键先退出多选，不直接离开这一页
      canPop: !_selectMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) _exitSelect();
      },
      child: ShelfWorkbook(
        title: _selectMode
            ? l10n.worldFactSelectedCount(_selectedIds.length)
            : l10n.worldFactsTitle,
        showBack: !widget.inHandset,
        ruledGroups: true,
        leading: _selectMode
            ? IconButton(
                icon: const Icon(Icons.close),
                tooltip: l10n.cancel,
                onPressed: _busy ? null : _exitSelect,
              )
            : null,
        tabs: _busy ? const LinearProgressIndicator(minHeight: 2) : null,
        actions: _selectMode
            ? [
                TextButton(
                  onPressed: _busy ? null : _toggleSelectAll,
                  child: Text(_allSelected
                      ? l10n.worldFactDeselectAll
                      : l10n.worldFactSelectAll),
                ),
                IconButton(
                  icon: const Icon(Icons.pause_circle_outline),
                  color: AppColors.error,
                  tooltip: l10n.worldPauseSelected,
                  onPressed: (_selectedIds.isEmpty || _busy) ? null : _pauseSelected,
                ),
              ]
            : [
                IconButton(
                  icon: const Icon(Icons.checklist),
                  tooltip: l10n.worldFactSelect,
                  onPressed: _busy || _loading || _error != null || _selectable.isEmpty ? null : _enterSelect,
                ),
                IconButton(
                  icon: const Icon(Icons.add),
                  tooltip: l10n.worldFactAdd,
                  onPressed: _busy || _loading ? null : () => _openEditor(),
                ),
              ],
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(l10n.loadFailed, style: const TextStyle(color: IosCardColors.subtitle)),
                        const SizedBox(height: 12),
                        OutlinedButton(onPressed: _load, child: Text(l10n.retry)),
                      ],
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _load,
                    child: IgnorePointer(
                      ignoring: _busy,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.only(top: 8, bottom: 24),
                        children: [
                          if (!_selectMode && _suggestions != null)
                            SwitchListTile(
                              title: Text(l10n.worldSuggestions),
                              subtitle: Text(
                                _suggestionsAvailable ? l10n.worldSuggestionsHint : l10n.worldSuggestionsUnavailable,
                                style: const TextStyle(fontSize: 12),
                              ),
                              value: _suggestions!,
                              onChanged: !_suggestionsAvailable ? null :
                                  (enabled) => _change(() =>
                                      ApiClient().setWorldSuggestions(widget.characterId, enabled)),
                            ),
                          if (_items.isEmpty && _triggers.isEmpty && _inactive.isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(l10n.worldFactsEmpty,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 13, color: IosCardColors.subtitle)),
                            ),
                          _buildGroup(l10n.worldFactsGroupMine, _mine, l10n, scheme),
                          _buildGroup(l10n.worldFactsEstablished, _established, l10n, scheme),
                          _buildGroup(l10n.worldTrigger,
                              _triggers.where((e) => e['active'] == true && (!_selectMode || e['revision'] != null)).toList(),
                              l10n, scheme),
                          if (_pending.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                              child: Text(l10n.worldFactsPendingHint,
                                  style: const TextStyle(fontSize: 12, color: IosCardColors.subtitle)),
                            ),
                          _buildGroup(l10n.worldFactsGroupPending, _pending, l10n, scheme),
                          _buildGroup(l10n.worldFactsTransient, _transient, l10n, scheme),
                          if (!_selectMode)
                            _buildGroup(l10n.worldInactive,
                                [..._inactive, ..._triggers.where((e) => e['active'] != true)],
                                l10n, scheme, inactive: true),
                        ],
                      ),
                    ),
                  ),
      ),
    );
  }
}
