import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';

import '../../models/character.dart';
import '../../models/weave_card.dart';
import '../../services/api_client.dart';
import '../../utils/beijing_time.dart';
import '../../widgets/book_paper.dart';
import '../../widgets/weave_detail_sheet.dart';
import '../home/room_object_route.dart';
import '../home/shelf_workbook.dart';
import 'weave_canvas_screen.dart';
import "package:ai_companion/theme/tokens.dart";
import '../../widgets/scene_dialog.dart';

/// 织库：全景记忆卡片列表（Phase A）
class WeaveLibraryScreen extends StatefulWidget {
  /// 进入时优先选中的角色（从某角色详情页进入时传入）。
  final int? initialCharacterId;
  const WeaveLibraryScreen({
    super.key,
    this.initialCharacterId,
    this.initialDomain = 'shared',
    this.inHandset = false,
  });

  final String initialDomain;
  final bool inHandset;

  @override
  State<WeaveLibraryScreen> createState() => _WeaveLibraryScreenState();
}

class _WeaveLibraryScreenState extends State<WeaveLibraryScreen> {
  final ApiClient _api = ApiClient();
  List<AICharacter> _characters = [];
  int? _selectedCharId;

  /// 织库双域（2026-08-12）：shared=全·织库（共同记忆）/ private=私·织库（AI 生活）
  late String _domain = widget.initialDomain;
  int _loadGeneration = 0;
  List<WeaveCard> _cards = [];
  bool _loading = true;
  bool _generating = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _selectedCharId = widget.initialCharacterId;
    _loadCharacters();
    _loadCards();
  }

  Future<void> _loadCharacters() async {
    try {
      final chars = await _api.getCharacters();
      if (mounted) setState(() => _characters = chars);
    } catch (_) {}
  }

  Future<void> _loadCards() async {
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final result = await _api.getWeaveCards(
          characterId: _selectedCharId, domain: _domain);
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _cards = result.cards);
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loadFailed = true);
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _generate() async {
    final l10n = AppLocalizations.of(context)!;
    setState(() => _generating = true);
    try {
      final r = await _api.generateWeaveCards(
          characterId: _selectedCharId, domain: _domain);
      if (!mounted) return;
      final created = r['created'] as int? ?? 0;
      final msg = created > 0 ? l10n.weaveDone(created) : l10n.weaveNoNewMemory;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      await _loadCards();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.weaveGenerateFail)));
      }
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Future<void> _openDetail(WeaveCard card) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final detail = await _api.getWeaveCardDetail(card.id);
      if (!mounted) return;
      await showRoomObject(
        context,
        paper: true,
        builder: (_) => WeaveDetailSheet(
          card: detail,
          onDelete: () => _deleteCard(detail.id),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.weaveDetailLoadFail)));
      }
    }
  }

  bool _deduping = false;
  bool _checkingDup = false;

  /// 提取后端错误原因（优先 detail，其次响应正文，最后异常消息）
  String _errMsg(Object e, AppLocalizations l10n) {
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map && data['detail'] != null) return '${data['detail']}';
      if (data is String && data.trim().isNotEmpty) return data.trim();
      final msg = e.message;
      if (msg != null && msg.trim().isNotEmpty) return msg.trim();
      return l10n.weaveNetworkFail(e.type.name);
    }
    return e.toString();
  }

  /// 查重：调后端返回重复组预览，弹小窗展示（含执行去重按钮）
  Future<void> _checkDup() async {
    if (_cards.isEmpty || _checkingDup) return;
    final l10n = AppLocalizations.of(context)!;
    final domain = _domain;
    setState(() => _checkingDup = true);
    try {
      final r = await _api.dedupWeaveCardsCheck(domain: domain);
      if (!mounted || domain != _domain) return;
      final groups = (r['groups'] as List? ?? []).cast<Map<String, dynamic>>();
      if (groups.isEmpty) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.weaveNoDuplicates)));
        return;
      }
      final execute = await showRoomObject(
        context,
        paper: true,
        builder: (_) => _DedupSheet(groups: groups),
      );
      if (execute == true && mounted) await _dedup();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.weaveDedupCheckFail(_errMsg(e, l10n)))),
        );
      }
    } finally {
      if (mounted) setState(() => _checkingDup = false);
    }
  }

  /// 去重：确认后执行合并删除并刷新
  Future<void> _dedup() async {
    if (_deduping) return;
    final l10n = AppLocalizations.of(context)!;
    final ok = await showSceneDialog<bool>(
      context: context,
      builder: (ctx) {
        final dlgL10n = AppLocalizations.of(ctx)!;
        return SceneDialog(
          title: Text(dlgL10n.weaveDedup),
          content: Text(dlgL10n.weaveDedupConfirm),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(dlgL10n.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(dlgL10n.weaveExecuteDedup),
            ),
          ],
        );
      },
    );
    if (ok != true || !mounted) return;
    setState(() => _deduping = true);
    try {
      final r = await _api.dedupWeaveCards(domain: _domain);
      if (!mounted) return;
      final groups = r['groups'] as int? ?? 0;
      final removed = r['removed'] as int? ?? 0;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(groups > 0
                ? l10n.weaveDedupMerged(groups, removed)
                : l10n.weaveNoDuplicates)),
      );
      await _loadCards();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.weaveDedupFail(_errMsg(e, l10n)))),
        );
      }
    } finally {
      if (mounted) setState(() => _deduping = false);
    }
  }

  Future<void> _deleteCard(int id) async {
    final l10n = AppLocalizations.of(context)!;
    final ok = await showSceneDialog<bool>(
      context: context,
      builder: (ctx) {
        final dlgL10n = AppLocalizations.of(ctx)!;
        return SceneDialog(
          title: Text(dlgL10n.weaveDeleteCard),
          content: Text(dlgL10n.weaveDeleteCardConfirm),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(dlgL10n.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(dlgL10n.delete),
            ),
          ],
        );
      },
    );
    if (ok != true || !mounted) return;
    try {
      await _api.deleteWeaveCard(id);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.deleted)));
      await _loadCards();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.deleteFail)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ShelfWorkbook(
      title: l10n.weaveLibraryTitle,
      showBack: !widget.inHandset,
      actions: [
        IconButton(
          tooltip: l10n.weaveOrganizeGenerate,
          onPressed: _generating ? null : _generate,
          icon: _generating
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.auto_awesome, color: AppColors.accent),
        ),
        IconButton(
          tooltip: l10n.weaveCanvas,
          icon: const Icon(Icons.hub_outlined, color: AppColors.accent),
          onPressed: () => showRoomObject(
            context,
            paper: true,
            builder: (_) => WeaveCanvasScreen(
              initialCharacterId: _selectedCharId,
              domain: _domain,
              inHandset: true,
            ),
          ),
        ),
      ],
      body: Builder(
          builder: (context) => Column(
                children: [
                  _buildDomainSwitch(),
                  _buildRoleChips(),
                  _buildTools(),
                  Expanded(child: _buildBody()),
                ],
              )),
    );
  }

  Widget _buildDomainSwitch() {
    final l10n = AppLocalizations.of(context)!;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: SegmentedButton<String>(
        segments: [
          ButtonSegment(
              value: 'shared',
              label: Text(l10n.weaveAllDomain),
              icon: const Icon(Icons.all_inclusive, size: 16)),
          ButtonSegment(
              value: 'private',
              label: Text(l10n.weavePrivateDomain),
              icon: const Icon(Icons.person_outline, size: 16)),
        ],
        selected: {_domain},
        showSelectedIcon: false,
        style: const ButtonStyle(
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onSelectionChanged: (sel) {
          setState(() => _domain = sel.first);
          _loadCards();
        },
      ),
    );
  }

  Widget _buildTools() {
    final l10n = AppLocalizations.of(context)!;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          TextButton.icon(
            onPressed: _loading ||
                    _loadFailed ||
                    _cards.isEmpty ||
                    _checkingDup ||
                    _deduping
                ? null
                : _checkDup,
            icon: const Icon(Icons.fact_check_outlined, size: 16),
            label: Text(l10n.weaveCheckDup),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              foregroundColor: AppColors.accent,
            ),
          ),
          TextButton.icon(
            onPressed: _loading ||
                    _loadFailed ||
                    _cards.isEmpty ||
                    _checkingDup ||
                    _deduping
                ? null
                : _dedup,
            icon: _deduping
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.auto_fix_high, size: 16),
            label: Text(l10n.weaveDedup),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              foregroundColor: AppColors.accent,
            ),
          ),
          Text(
            l10n.weaveCardCount(_loading || _loadFailed ? 0 : _cards.length),
            style:
                const TextStyle(fontSize: 11.5, color: AppColors.textTertiary),
          ),
        ],
      ),
    );
  }

  Widget _buildRoleChips() {
    final l10n = AppLocalizations.of(context)!;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: SizedBox(
        height: 34,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            _chip(l10n.emotionAll, _selectedCharId == null, () {
              setState(() => _selectedCharId = null);
              _loadCards();
            }),
            for (final ch in _characters)
              _chip(ch.name, _selectedCharId == ch.id, () {
                setState(() => _selectedCharId = ch.id);
                _loadCards();
              }),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: selected ? const Color(0xff8d5b38) : const Color(0xffe7d0a9),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Center(
              child: Text(label,
                  style: TextStyle(
                    fontSize: 13,
                    color: selected
                        ? const Color(0xfff8ecd5)
                        : const Color(0xff4a3021),
                  )),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    final l10n = AppLocalizations.of(context)!;
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadFailed) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.weaveCardsLoadFail,
                style: const TextStyle(
                    fontSize: 14, color: AppColors.textSecondary)),
            TextButton(onPressed: _loadCards, child: Text(l10n.retry)),
          ],
        ),
      );
    }
    if (_cards.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.blur_circular,
                size: 56, color: AppColors.textTertiary),
            const SizedBox(height: 12),
            Text(
              l10n.weaveNoMemoryCards,
              style:
                  const TextStyle(fontSize: 14, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 6),
            Text(
              l10n.weaveTapTopRightGenerate,
              style:
                  const TextStyle(fontSize: 12, color: AppColors.textTertiary),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadCards,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        itemCount: _cards.length,
        itemBuilder: (_, i) => _CardTile(
          card: _cards[i],
          onTap: () => _openDetail(_cards[i]),
        ),
      ),
    );
  }
}

class _DedupSheet extends StatelessWidget {
  const _DedupSheet({required this.groups});

  final List<Map<String, dynamic>> groups;

  String _title(Map<String, dynamic> card) => card['title'] as String? ?? '';
  int _count(Map<String, dynamic> card) => card['memory_count'] as int? ?? 0;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final total = groups.fold<int>(
      0,
      (sum, group) => sum + ((group['duplicates'] as List?)?.length ?? 0),
    );
    return ShelfWorkbook(
      title: l10n.weaveDedup,
      showBack: false,
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              children: [
                Text(l10n.weaveDedupResult(groups.length, total),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(l10n.weaveDedupResultDesc),
                for (final group in groups)
                  BookPaperSection(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (group['keeper']
                            case final Map<String, dynamic> keeper)
                          Text(l10n.weaveKeepTitle(
                              _title(keeper), _count(keeper))),
                        for (final card
                            in (group['duplicates'] as List? ?? const [])
                                .whereType<Map<String, dynamic>>())
                          Padding(
                            padding: const EdgeInsets.only(left: 14, top: 4),
                            child: Text(l10n.weaveMergeTitle(
                                _title(card), _count(card))),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l10n.weaveExecuteDedup),
            ),
          ),
        ],
      ),
    );
  }
}

class _CardTile extends StatelessWidget {
  const _CardTile({required this.card, required this.onTap});

  final WeaveCard card;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return BookPaperSection(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(card.title,
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(card.summary, maxLines: 3, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 5),
          Text(
            [
              if (card.characterName.isNotEmpty) card.characterName,
              l10n.memoryCount(card.memoryCount),
              formatInTz(card.createdAt)
            ].join(' · '),
            style: const TextStyle(fontSize: 12, color: Color(0xff6c513b)),
          ),
        ],
      ),
    );
  }
}
