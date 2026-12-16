import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../widgets/app_page_route.dart';
import '../../widgets/book_paper.dart';
import '../home/letter_paper_scope.dart';
import '../home/room_object_route.dart';
import '../home/shelf_workbook.dart';

/// Reuse the current leaf and its navigation stack. Standalone paper objects
/// have no inner Navigator and need another room-bound paper route.
Future<String?> openMemoryCorrection(
  BuildContext context,
  int memoryId, {
  int? characterId,
}) async {
  final page = _CorrectionPage(memoryId: memoryId, characterId: characterId);
  if (LetterPaperScope.of(context) != null &&
      Navigator.of(context) == Navigator.of(context, rootNavigator: true)) {
    final result = await showRoomObject(
      context,
      paper: true,
      builder: (_) => page,
    );
    return result is String ? result : null;
  }
  return Navigator.push(
    context,
    AppPageRoute<String>(
      builder: (ctx) => BookPaper.of(ctx)?.frame(page) ?? page,
    ),
  );
}

class _CorrectionPage extends StatefulWidget {
  const _CorrectionPage({required this.memoryId, required this.characterId});

  final int memoryId;
  final int? characterId;

  @override
  State<_CorrectionPage> createState() => _CorrectionPageState();
}

class _CorrectionPageState extends State<_CorrectionPage> {
  final _api = ApiClient();
  final _draft = TextEditingController();
  final _retire = <int>{};
  final _retireConflicts = <CorrectionSourceKey>{};
  late final String _baseUrl;
  late final String _token;
  MemoryCorrectionPreview? _preview;
  bool _busy = false;
  bool _inactive = false;
  bool _conflict = false;
  bool _review = false;
  bool _saveFailed = false;
  bool _loadFailed = false;

  bool get _current => _api.baseUrl == _baseUrl && _api.token == _token;

  @override
  void initState() {
    super.initState();
    _baseUrl = _api.baseUrl;
    _token = _api.token;
    _load();
  }

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_busy || !_current) return;
    setState(() {
      _busy = true;
      _loadFailed = false;
    });
    try {
      final next = await _api.previewMemoryCorrection(
        widget.memoryId,
        characterId: widget.characterId,
      );
      if (!mounted || !_current) return;
      _review = _preview != null;
      if (!_review) _draft.text = next.memory.content;
      _preview = next;
      _retire.clear();
      _retireConflicts.clear();
      _conflict = false;
      _saveFailed = false;
    } catch (error) {
      _inactive = error is DioException && error.response?.statusCode == 409;
      _loadFailed = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final preview = _preview;
    if (_busy || preview == null || _conflict) return;
    if (!_current) {
      setState(() {});
      return;
    }
    final content = _draft.text.trim();
    setState(() {
      _busy = true;
      _saveFailed = false;
    });
    FocusScope.of(context).unfocus();
    try {
      final saved = await _api.correctMemory(
        preview,
        content: content,
        retire: _retire,
        retireConflicts: _retireConflicts,
      );
      if (mounted && _current && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, saved);
      }
    } catch (error) {
      _conflict = error is DioException && error.response?.statusCode == 409;
      _saveFailed = !_conflict;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final preview = _preview;
    final unavailable = _inactive || !_current;
    return PopScope<Object?>(
      canPop: !_busy || preview == null,
      child: ShelfWorkbook(
        title: l10n.memoryCorrection,
        showBack: false,
        actions: [
          TextButton(
            onPressed:
                _busy && preview != null ? null : () => Navigator.pop(context),
            child: Text(l10n.cancel),
          ),
        ],
        body: preview != null && !unavailable
            ? _editor(preview, l10n)
            : Center(
                child: _busy
                    ? const CircularProgressIndicator()
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_inactive
                              ? l10n.memoryCorrectionInactive
                              : l10n.loadFailed),
                          if (!unavailable)
                            TextButton(
                                onPressed: _load, child: Text(l10n.retry)),
                        ],
                      ),
              ),
      ),
    );
  }

  Widget _editor(MemoryCorrectionPreview preview, AppLocalizations l10n) {
    final original = preview.memory;
    final length = original.content.runes.length;
    final limit = length > 10000 ? length : 10000;
    final label = Theme.of(context).textTheme.labelLarge;
    final form = ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      children: [
        Text(
          '${l10n.memoryCorrectionOriginal}  #${original.id}',
          style: label,
        ),
        Text(l10n.sourcePrefix(original.source.isEmpty
            ? l10n.memorySourceUnknown
            : original.source)),
        BookPaperSection(child: SelectableText(original.content)),
        const SizedBox(height: 16),
        if (_review)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(l10n.memoryCorrectionReview, style: label),
          ),
        TextField(
          controller: _draft,
          enabled: !_busy,
          minLines: 3,
          maxLines: 8,
          maxLength: limit,
          decoration: InputDecoration(
            labelText: l10n.memoryCorrectionText,
            floatingLabelBehavior: FloatingLabelBehavior.always,
            hintText: l10n.memoryEditContentHint,
          ),
        ),
        if (preview.related.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(l10n.memoryChainChildren, style: label),
          Text(l10n.memoryCorrectionRelated),
          for (final entry in preview.related)
            BookPaperSection(
              padding: EdgeInsets.zero,
              child: CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title:
                    Text(entry.content, style: const TextStyle(fontSize: 14)),
                subtitle: Text([
                  '#${entry.id}',
                  switch (entry.relation) {
                    'same_source' => l10n.memoryCorrectionSameSource,
                    'linked' => l10n.memoryCorrectionLinked,
                    'duplicate' => l10n.memoryCorrectionDuplicate,
                    _ => l10n.memoryLifecycleDerivedLabel,
                  },
                  if (entry.pinned) l10n.memoryCorrectionPin,
                  if (entry.epistemicStatus == 'INFERRED') l10n.memoryLifecycleEpiInferred,
                  if (entry.epistemicStatus == 'UNVERIFIED') l10n.memoryLifecycleEpiUnverified,
                  if (entry.source.isNotEmpty) entry.source,
                ].join(' · ')),
                value: _retire.contains(entry.id),
                onChanged: _busy || _conflict
                    ? null
                    : (value) {
                        setState(() {
                          if (value == true) {
                            _retire.add(entry.id);
                          } else {
                            _retire.remove(entry.id);
                          }
                        });
                      },
              ),
            ),
        ],
        if (preview.truncated) Text(l10n.memoryDerivationsIncomplete),
        if (preview.conflicts.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(l10n.memoryCorrectionConflicts, style: label),
          Text(l10n.memoryCorrectionConflictHint),
          for (final source in preview.conflicts)
            BookPaperSection(
              padding: EdgeInsets.zero,
              child: CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(source.content, style: const TextStyle(fontSize: 14)),
                subtitle: Text(switch (source.key.kind) {
                  'user_fact' => l10n.memoryCorrectionShared,
                  'relationship_summary' => l10n.memoryCorrectionSummary,
                  'world_setting' => l10n.memoryCorrectionSetting,
                  _ => l10n.memoryCorrectionPinEffect,
                }),
                value: _retireConflicts.contains(source.key),
                onChanged: _busy || _conflict
                    ? null
                    : (selected) => setState(() {
                          if (selected == true) {
                            _retireConflicts.add(source.key);
                          } else {
                            _retireConflicts.remove(source.key);
                          }
                        }),
              ),
            ),
        ],
        if (preview.conflictsTruncated) Text(l10n.memoryDerivationsIncomplete),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: form),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_conflict && (preview.conflictsTruncated ||
                  preview.conflicts.length > _retireConflicts.length))
                Text(l10n.memoryCorrectionRemaining, style: label),
              if (_loadFailed) Text(l10n.loadFailed),
              if (_saveFailed) Text(l10n.saveFailed),
              if (_busy)
                const LinearProgressIndicator()
              else if (_conflict) ...[
                Text(l10n.memoryCorrectionChanged),
                TextButton.icon(
                  icon: const Icon(Icons.refresh),
                  onPressed: _load,
                  label: Text(l10n.refresh),
                ),
              ] else
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _draft,
                  builder: (_, value, __) {
                    final text = value.text.trim();
                    final valid = text.isNotEmpty &&
                        text.runes.length <= limit &&
                        (text != original.content.trim() ||
                            _retire.isNotEmpty ||
                            _retireConflicts.isNotEmpty);
                    return FilledButton(
                      onPressed: valid ? _save : null,
                      child: Text(l10n.memorySaveEdit),
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }
}
