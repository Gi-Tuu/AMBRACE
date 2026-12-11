import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:ai_companion/providers/game_provider.dart';
import 'package:ai_companion/widgets/app_page_route.dart';
import 'game_room_screen.dart';
import 'cartridge_tv.dart';
import 'game_history_screen.dart';
import 'game_content_screen.dart';
import 'game_achievements_screen.dart';

/// 插入卡带后，在电视上邀请角色并选择参加或观战。
class GameConsoleScreen extends StatefulWidget {
  const GameConsoleScreen({super.key, required this.cartridge});
  final Map<String, dynamic> cartridge;

  @override
  State<GameConsoleScreen> createState() => _GameConsoleScreenState();
}

class _GameConsoleScreenState extends State<GameConsoleScreen> {
  late final GameProvider _provider;
  late final Cartridge _cart = Cartridge(
      widget.cartridge['game_type'] as String,
      widget.cartridge['name'] as String,
      widget.cartridge['description'] as String? ?? '');
  bool _userAsPlayer = false; // 默认观战
  final Set<int> _selectedCharIds = {};

  @override
  void initState() {
    super.initState();
    _provider = GameProvider(loadCatalog: () async => [widget.cartridge]);
    _provider.loadCatalogAndCharacters();
  }

  @override
  void dispose() {
    _provider.dispose();
    super.dispose();
  }

  int get _neededMin {
    final min = (widget.cartridge['min_players'] as num?)?.toInt() ?? 0;
    return min - (_userAsPlayer ? 1 : 0);
  }

  int get _neededMax {
    final max = (widget.cartridge['max_players'] as num?)?.toInt() ?? 0;
    return max - (_userAsPlayer ? 1 : 0);
  }

  bool get _validSelection {
    final n = _selectedCharIds.length;
    return n >= _neededMin && n <= _neededMax;
  }

  Future<void> _start(AppLocalizations l10n) async {
    if (!_validSelection || _provider.loading) return;
    final ok = await _provider.createSession(
      gameType: widget.cartridge['game_type'] as String,
      playerIds: _selectedCharIds.toList(),
      spectatorIds: const [],
      userAsPlayer: _userAsPlayer,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).push(AppPageRoute(
          builder: (_) => GameRoomScreen(
              provider: _provider, cartridge: _cart, inHandset: true)));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.gameStartFailed(_provider.error ?? ''))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    void open(Widget page) =>
        Navigator.of(context).push(AppPageRoute(builder: (_) => page));
    final links = <(IconData, String, Widget)>[
      (
        Icons.menu_book_outlined,
        l10n.gameTvRules,
        TelevisionPage(
            cartridge: _cart,
            title: "${_cart.displayName(l10n)} · ${l10n.gameTvRules}",
            body: ListView(children: [
              Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(_cart.rules(l10n),
                      style: const TextStyle(height: 1.55))),
              CartridgeExample(cartridge: _cart)
            ]))
      ),
      (
        Icons.emoji_events_outlined,
        l10n.gameAchievementsTitle,
        GameAchievementsScreen(cartridge: _cart)
      ),
      (
        Icons.history,
        l10n.gameHistoryTitle,
        GameHistoryScreen(cartridge: _cart)
      ),
      (
        Icons.edit_note,
        l10n.gameContentTitle,
        GameContentScreen(cartridge: _cart)
      ),
    ];
    final body =
        // 用 ListenableBuilder 监听 provider：加载/错误/目录变化时刷新界面，
        // 避免 loading 结束（成功/失败）后界面不重建而「无限转圈无报错」。
        ListenableBuilder(
      listenable: _provider,
      builder: (context, _) {
        if (_provider.loading) {
          return const Center(child: CircularProgressIndicator());
        }
        if (_provider.error != null) {
          // 加载失败：显示可读错误 + 重试按钮（不再停留在转圈/空白）
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l10n.loadFailedErr(_provider.error!),
                    style: const TextStyle(color: Colors.grey),
                    textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: () => _provider.loadCatalogAndCharacters(),
                  child: Text(l10n.retry),
                ),
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _participantSection(l10n),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _validSelection ? () => _start(l10n) : null,
              child: Text(l10n.gameStart),
            ),
          ],
        );
      },
    );
    return TelevisionPage(
        cartridge: _cart,
        title: _cart.displayName(l10n),
        back: false,
        body: ListView(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            children: [
              CartridgeStage(cartridge: _cart),
              Wrap(spacing: 4, children: [
                for (final (icon, label, page) in links)
                  TextButton.icon(
                      onPressed: () => open(page),
                      icon: Icon(icon, size: 16),
                      label: Text(label)),
              ]),
              body,
            ]));
  }

  Widget _participantSection(AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
            '${l10n.gameSelectPlayers}${l10n.wrapParen('$_neededMin-$_neededMax')}',
            style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final c in _provider.characters)
              if (c.isActive)
                FilterChip(
                  label: Text(c.name),
                  selected: _selectedCharIds.contains(c.id),
                  onSelected: (v) => setState(() {
                    if (v) {
                      if (_selectedCharIds.length < _neededMax) {
                        _selectedCharIds.add(c.id);
                      }
                    } else {
                      _selectedCharIds.remove(c.id);
                    }
                  }),
                ),
          ],
        ),
        const SizedBox(height: 16),
        Text(l10n.gameUserRole,
            style: const TextStyle(
                fontWeight: FontWeight.w600, color: Colors.grey)),
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          segments: [
            ButtonSegment(
                value: true,
                label: Text(l10n.gamePlayer),
                icon: const Icon(Icons.sports_esports)),
            ButtonSegment(
                value: false,
                label: Text(l10n.gameSpectator),
                icon: const Icon(Icons.visibility_outlined)),
          ],
          selected: {_userAsPlayer},
          onSelectionChanged: (sel) =>
              setState(() => _userAsPlayer = sel.first),
        ),
      ],
    );
  }
}
