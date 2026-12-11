import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import '../../models/user_content.dart';
import '../../services/api_client.dart';
import 'journal_paper_sheet.dart';
import '../home/room_object_route.dart';
import '../home/shelf_workbook.dart';
import '../../widgets/scene_dialog.dart';

/// 我的日记：用户写的日记，AI 好友聊天时可阅读。
class MyDiaryScreen extends StatefulWidget {
  const MyDiaryScreen({super.key, this.inHandset = false});
  final bool inHandset;

  @override
  State<MyDiaryScreen> createState() => _MyDiaryScreenState();
}

class _MyDiaryScreenState extends State<MyDiaryScreen> {
  List<UserDiaryEntry> _diaries = [];
  bool _loading = true;
  Object? _error;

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
      final list = await ApiClient().getDiaries();
      if (mounted) setState(() => _diaries = list);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openEditor({UserDiaryEntry? entry}) async {
    // 手账里撕下来的一页纸（2026-12-09）：不再是全屏表单页，点纸外收起。
    await showRoomObject(context,
        paper: true, builder: (_) => DiaryPaperSheet(entry: entry));
    if (mounted) await _load();
  }

  Future<void> _deleteDiary(UserDiaryEntry entry) async {
    final l10n = AppLocalizations.of(context)!;
    final ok = await showSceneDialog<bool>(
      context: context,
      builder: (ctx) => SceneDialog(
        title: Text(l10n.deleteDiaryTitle),
        content: Text(l10n.deleteDiaryConfirm(entry.diaryDate)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.cancel)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ApiClient().deleteDiary(entry.id);
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.deleteFailedErr(e.toString()))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ShelfWorkbook(
      title: l10n.myDiary,
      showBack: !widget.inHandset,
      actions: [
        IconButton(
          tooltip: l10n.writeTodayDiary,
          onPressed: () => _openEditor(),
          icon: const Icon(Icons.edit_note),
        ),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(l10n.loadFailedErr(_error.toString()),
                          textAlign: TextAlign.center),
                      TextButton(onPressed: _load, child: Text(l10n.retry)),
                    ],
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 20),
                    itemCount: _diaries.isEmpty ? 1 : _diaries.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      if (_diaries.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(l10n.noDiaryHint),
                        );
                      }
                      final entry = _diaries[i];
                      return ListTile(
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 6),
                        title: Text(entry.diaryDate),
                        subtitle: Text(entry.content,
                            maxLines: 3, overflow: TextOverflow.ellipsis),
                        onTap: () => _openEditor(entry: entry),
                        onLongPress: () => _deleteDiary(entry),
                        trailing: IconButton(
                          tooltip: l10n.delete,
                          onPressed: () => _deleteDiary(entry),
                          icon: const Icon(Icons.delete_outline),
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}
