import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import '../../models/user_content.dart';
import '../../services/api_client.dart';
import '../home/room_object_route.dart';
import '../home/shelf_workbook.dart';
import 'journal_paper_sheet.dart';
import '../../widgets/scene_dialog.dart';

/// 我的备忘录：用户写给自己/AI 好友看的备忘录，AI 角色聊天时可阅读。
class MyMemosScreen extends StatefulWidget {
  const MyMemosScreen({super.key, this.inHandset = false});

  /// 在房间卡片／嵌套栈内呈现时隐藏自带返回箭头（2026-11-30 资料页入卡片）。
  final bool inHandset;

  @override
  State<MyMemosScreen> createState() => _MyMemosScreenState();
}

class _MyMemosScreenState extends State<MyMemosScreen> {
  List<UserMemo> _memos = [];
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
      final list = await ApiClient().getMemos();
      if (mounted) setState(() => _memos = list);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _editMemo({UserMemo? memo}) async {
    if (await showMemoEditor(context, memo: memo) && mounted) await _load();
  }

  Future<void> _deleteMemo(UserMemo memo) async {
    final l10n = AppLocalizations.of(context)!;
    final ok = await showSceneDialog<bool>(
      context: context,
      builder: (ctx) => SceneDialog(
        title: Text(l10n.deleteMemoTitle),
        content: Text(l10n.deleteMemoConfirm),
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
      await ApiClient().deleteMemo(memo.id);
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
      title: l10n.myMemos,
      showBack: !widget.inHandset,
      actions: [
        IconButton(
          tooltip: l10n.newMemo,
          onPressed: () => _editMemo(),
          icon: const Icon(Icons.add),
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
                    itemCount: _memos.isEmpty ? 1 : _memos.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      if (_memos.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(l10n.noMemosHint),
                        );
                      }
                      final entry = _memos[i];
                      return ListTile(
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 6),
                        title: Text((entry.title?.isNotEmpty ?? false)
                            ? entry.title!
                            : l10n.unnamed),
                        subtitle: Text(entry.content,
                            maxLines: 3, overflow: TextOverflow.ellipsis),
                        onTap: () => _editMemo(memo: entry),
                        onLongPress: () => _deleteMemo(entry),
                        trailing: IconButton(
                          tooltip: l10n.delete,
                          onPressed: () => _deleteMemo(entry),
                          icon: const Icon(Icons.delete_outline),
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}

Future<bool> showMemoEditor(BuildContext context, {UserMemo? memo}) async {
  // 手账右页揭下来的一张纸（2026-12-09）：标题一行格＋正文横线格＋火漆章保存；
  // 不设「取消」，点纸外空白把纸推回去。保存与校验都在纸里做。
  final saved = await showRoomObject(context,
      paper: true, builder: (_) => MemoPaperSheet(memo: memo));
  return saved == true;
}
