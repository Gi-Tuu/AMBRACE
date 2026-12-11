import '../home/shelf_workbook.dart';
import 'cartridge_tv.dart';
import 'package:flutter/material.dart';
import '../../l10n/app_localizations.dart';
import '../../services/api_client.dart';
import 'archive_card.dart';

/// 游乐手札列表页：按游戏类型筛选，展示历史对局，点击展开 ArchiveCard。
class GameHistoryScreen extends StatefulWidget {
  final Cartridge? cartridge;
  const GameHistoryScreen({super.key, this.inHandset = false, this.cartridge});

  /// 在房间卡片／嵌套栈内呈现时隐藏自带返回箭头（2026-11-30 三级页入卡）。
  final bool inHandset;


  @override
  State<GameHistoryScreen> createState() => _GameHistoryScreenState();
}

class _GameHistoryScreenState extends State<GameHistoryScreen> {
  final ApiClient _api = ApiClient();
  List<Map<String, dynamic>> _catalog = [];
  List<Map<String, dynamic>> _items = [];
  String? _filter; // null = 全部
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _filter = widget.cartridge?.type;
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _failed = false; });
    try {
      final catalog = widget.cartridge == null ? await _api.getGameCatalog() : <Map<String,dynamic>>[];
      final items = await _api.getGameHistory(limit: 50, gameType: _filter);
      if (!mounted) return;
      setState(() {
        _catalog = catalog;
        _items = widget.cartridge==null?items:items.where((item)=>item['game_type']==widget.cartridge!.type).toList();
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() { _loading = false; _failed = true; });
    }
  }

  void _setFilter(String? type) {
    setState(() => _filter = type);
    _load();
  }

  String _gameName(Map<String, dynamic> item, AppLocalizations l10n) {
    final archive = item['archive'] as Map<String, dynamic>? ?? {};
    final name = (archive['game_name'] as String?) ?? '';
    final type = (item['game_type'] as String?) ?? '';
    if (name.isNotEmpty) return gameDisplayName(type, l10n, fallback: name);
    if (type == widget.cartridge?.type) return widget.cartridge!.displayName(l10n);
    for (final g in _catalog) {
      if (g['game_type'] == type) return gameDisplayName(type, l10n, fallback: g['name'] as String?);
    }
    return gameDisplayName(type, l10n);
  }

  String _timeStr(String? iso) {
    if (iso == null || iso.isEmpty) return '';
    try {
      final dt = DateTime.parse(iso).toLocal();
      return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-'
          '${dt.day.toString().padLeft(2, '0')} '
          '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return iso;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final filterTypes = <String>[
      'werewolf', 'liars_bar', 'turtle_soup', 'undercover', 'truth_or_dare', 'twenty_q',
    ];
    final body = Column(
        children: [
          if (widget.cartridge == null) SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              children: [
                _filterChip(l10n.gameFilterAll, null),
                for (final t in filterTypes) _filterChip(gameDisplayName(t, l10n), t),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _failed ? Center(child: TextButton(onPressed:_load,child:Text(l10n.retry)))
                : _items.isEmpty
                    ? Center(child: Text(l10n.gameHistoryEmpty))
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        itemCount: _items.length,
                        itemBuilder: (context, i) => _historyCard(_items[i], l10n),
                      ),
          ),
        ],
    );
    final cart=widget.cartridge;
    if(cart!=null) return TelevisionPage(cartridge:cart,title:"${cart.displayName(l10n)} · ${l10n.gameHistoryTitle}",body:body);
    return ShelfWorkbook(title:l10n.gameHistoryTitle,showBack:!widget.inHandset,ruledGroups:true,body:body);
  }

  Widget _filterChip(String label, String? type) {
    final selected = _filter == type;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => _setFilter(type),
      ),
    );
  }

  Widget _historyCard(Map<String, dynamic> item, AppLocalizations l10n) {
    final archive = item['archive'] as Map<String, dynamic>? ?? {};
    final playerCount = ((archive['player_count'] as num?)?.toInt() ?? 0);
    final winnerSide = gameRoleLabel(archive['winner_side'] as String? ?? '', l10n);
    final hasArchive = archive.isNotEmpty;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: ExpansionTile(
        shape: const Border(),
        leading: const Icon(Icons.videogame_asset),
        title: Text(_gameName(item, l10n),
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(
          '${l10n.gameHistoryPlayerCount(playerCount)} · '
          '${_timeStr((item['created_at'] as String?) ?? '')}'
          '${winnerSide.isNotEmpty ? ' · 🏆 $winnerSide' : ''}',
          style: const TextStyle(fontSize: 12),
        ),
        children: hasArchive
            ? [ArchiveCard(archive: archive)]
            : [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(l10n.gameNoArchive),
                ),
              ],
      ),
    );
  }
}
