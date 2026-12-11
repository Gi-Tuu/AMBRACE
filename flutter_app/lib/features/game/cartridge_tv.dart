import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../l10n/app_localizations.dart';

String gameDisplayName(String type, AppLocalizations l10n, {String? fallback}) {
  switch (type) {
    case '*':
      return l10n.gameAchievementsAll;
    case 'werewolf':
      return l10n.gameFilterWerewolf;
    case 'liars_bar':
      return l10n.gameFilterLiarsBar;
    case 'turtle_soup':
      return l10n.gameFilterTurtleSoup;
    case 'undercover':
      return l10n.gameFilterUndercover;
    case 'truth_or_dare':
      return l10n.gameFilterTruthOrDare;
    case 'twenty_q':
      return l10n.gameFilterTwentyQ;
    default:
      return fallback ?? type;
  }
}

String gameRoleLabel(String role, AppLocalizations l) {
  if (role.startsWith('seat_') && int.tryParse(role.substring(5)) != null) {
    return l.gameSeatNumber(role.substring(5));
  }
  return switch (role) {
    'wolf' || 'werewolves' => l.gameWolf,
    'villager' || 'villagers' => l.gameRoleVillager,
    'civilian' || 'civilians' => l.gameRoleCivilian,
    'seer' => l.gameRoleSeer,
    'undercover' => l.gameRoleUndercover,
    'thinker' => l.gameRoleThinker,
    'guesser' => l.gameRoleGuesser,
    'player' => l.gamePlayer,
    'spectator' => l.gameSpectator,
    'draw' => l.gameDrawLabel,
    _ => role,
  };
}

/// Visual identity travels with the inserted cartridge through the TV navigator.
class Cartridge {
  final String type;
  final String name;
  final String description;
  const Cartridge(this.type, this.name, this.description);

  Color get ink => Color(switch (type) {
        'werewolf' => 0xff192137,
        'undercover' => 0xff2a302d,
        'liars_bar' => 0xff103b34,
        'turtle_soup' => 0xff233039,
        'truth_or_dare' => 0xff51233d,
        'twenty_q' => 0xff123238,
        _ => 0xff263047,
      });
  Color get accent => Color(switch (type) {
        'werewolf' => 0xffeed8aa,
        'undercover' => 0xfff4d299,
        'liars_bar' => 0xffe8bb79,
        'turtle_soup' => 0xffb4d5df,
        'truth_or_dare' => 0xffffb4b1,
        'twenty_q' => 0xff98ebc1,
        _ => 0xffc0cfee,
      });

  String displayName(AppLocalizations l) => gameDisplayName(type, l, fallback: name);

  String station(AppLocalizations l) => switch (type) {
        'werewolf' => l.gameTvWerewolf,
        'undercover' => l.gameTvUndercover,
        'liars_bar' => l.gameTvLiarsBar,
        'turtle_soup' => l.gameTvTurtleSoup,
        'truth_or_dare' => l.gameTvTruthOrDare,
        'twenty_q' => l.gameTvTwentyQ,
        _ => name,
      };
  String rules(AppLocalizations l) => switch (type) {
        'werewolf' => l.gameRulesWerewolf,
        'undercover' => l.gameRulesUndercover,
        'liars_bar' => l.gameRulesLiarsBar,
        'turtle_soup' => l.gameRulesTurtleSoup,
        'truth_or_dare' => l.gameRulesTruthOrDare,
        'twenty_q' => l.gameRulesTwentyQ,
        _ => description,
      };
}

/// The TV owns a short landscape viewport even on portrait phones.
class TelevisionPage extends StatelessWidget {
  final Cartridge cartridge;
  final String title;
  final Widget body;
  final List<Widget> actions;
  final bool back;
  const TelevisionPage(
      {super.key,
      required this.cartridge,
      required this.title,
      required this.body,
      this.actions = const [],
      this.back = true});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = ColorScheme.fromSeed(
            seedColor: cartridge.accent, brightness: Brightness.dark)
        .copyWith(primary: cartridge.accent, surface: cartridge.ink);
    return Theme(
        data: theme.copyWith(
            colorScheme: colors,
            brightness: Brightness.dark,
            textTheme: ThemeData.dark().textTheme,
            scaffoldBackgroundColor: cartridge.ink,
            appBarTheme: AppBarTheme(
                backgroundColor: cartridge.ink,
                foregroundColor: cartridge.accent)),
        child: Scaffold(
            appBar: AppBar(
                toolbarHeight: 38,
                automaticallyImplyLeading: back,
                title: Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600)),
                actions: actions),
            body: body));
  }
}

class CartridgeStage extends StatelessWidget {
  final Cartridge cartridge;
  final Map<String, dynamic>? game;
  final List<Map<String, dynamic>> events;
  const CartridgeStage(
      {super.key, required this.cartridge, this.game, this.events = const []});
  List<Widget> _tabletop(AppLocalizations l, Map? me) {
    final public =
        events.where((e) => (e['visibility'] ?? 'public') == 'public');
    final private =
        me?['is_spectator'] == false ? (me?['private'] as Map?) : null;
    Widget note(String text, IconData icon) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 3, 12, 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 16, color: cartridge.accent),
          const SizedBox(width: 8),
          Expanded(
              child: Text(text,
                  style: const TextStyle(fontSize: 13, height: 1.35))),
        ]));
    switch (cartridge.type) {
      case 'liars_bar':
        final cards = private?['cards'] as List? ?? [];
        final claim = public
            .where((e) =>
                e['event_type'] == 'declare' && e['round'] == game?['round'])
            .lastOrNull;
        return [
          if (cards.isNotEmpty)
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Wrap(spacing: 4, children: [
                  for (final card in cards)
                    Container(
                        width: 32,
                        height: 38,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                            color: const Color(0xfff2dfb9),
                            borderRadius: BorderRadius.circular(3)),
                        child: Text('$card',
                            style: TextStyle(
                                color: cartridge.ink,
                                fontFamily: 'serif',
                                fontWeight: FontWeight.bold,
                                fontSize: 20)))
                ])),
          if (claim != null)
            note(claim['content'] as String? ?? '', Icons.style_outlined),
        ];
      case 'undercover':
        final clue =
            public.where((e) => e['event_type'] == 'describe').lastOrNull;
        return [
          if (private?['word'] case final String word)
            note('${l.gameYourWord} · $word', Icons.folder_copy_outlined),
          if (clue != null)
            note(clue['content'] as String? ?? '',
                Icons.record_voice_over_outlined),
        ];
      case 'turtle_soup':
        final surface = public
            .map((e) => (e['payload'] as Map?)?['surface'])
            .whereType<String>()
            .firstOrNull;
        return [if (surface != null) note(surface, Icons.push_pin_outlined)];
      case 'truth_or_dare':
        final cue = public
            .where((e) =>
                e['round'] == game?['round'] &&
                (e['event_type'] == 'give_truth' ||
                    e['event_type'] == 'give_dare'))
            .lastOrNull;
        final prompt = (cue?['payload'] as Map?)?['content'];
        return [if (prompt is String) note(prompt, Icons.mic_none)];
      case 'twenty_q':
        final exchange = public
            .where(
                (e) => e['event_type'] == 'ask' || e['event_type'] == 'answer')
            .toList();
        final latestAsk =
            exchange.lastIndexWhere((e) => e['event_type'] == 'ask');
        return [
          if (latestAsk >= 0)
            for (final event in exchange.skip(latestAsk))
              note(
                  event['content'] as String? ?? '',
                  event['event_type'] == 'ask'
                      ? Icons.radio_outlined
                      : Icons.graphic_eq)
        ];
      default:
        return [];
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final me = game?['my'] as Map?;
    final state = me?['public_state'] as Map?;
    final players = (game?['players'] as List? ?? [])
        .whereType<Map>()
        .where((p) => p['is_spectator'] != true)
        .toList();
    final questions = state?['questions'] as int? ??
        events.where((e) => e['event_type'] == 'ask').length;
    final limit = state?['max_questions'] as int? ?? 20;
    final night = game == null || game?['phase'] == 'night';
    // The seat acting at night can identify a wolf or seer to spectators.
    final turn = cartridge.type == 'werewolf' && night
        ? null
        : game?['current_turn_seat'];
    final round = game?['round'];
    final caption = TextStyle(color: cartridge.accent, fontSize: 12);
    return Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
            color: cartridge.ink,
            border: Border(
                bottom: BorderSide(
                    color: cartridge.accent.withValues(alpha: .42)))),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
              height: game == null ? 84 : 66,
              child: Stack(children: [
                Positioned.fill(
                    child: CustomPaint(
                        painter:
                            _StageArt(cartridge, night, questions, limit))),
                Positioned(
                    left: 14,
                    bottom: 9,
                    right: 112,
                    child: Text(cartridge.station(l),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: cartridge.accent,
                            fontFamily: cartridge.type == 'twenty_q'
                                ? 'monospace'
                                : 'serif',
                            fontWeight: FontWeight.bold,
                            fontSize: 20))),
              ])),
          if (game != null) ..._tabletop(l, me),
          if (game != null)
            Padding(
                padding: const EdgeInsets.fromLTRB(14, 3, 14, 7),
                child: Wrap(spacing: 12, runSpacing: 4, children: [
                  if (cartridge.type == 'twenty_q' ||
                      cartridge.type == 'turtle_soup')
                    Text('${l.gameTvQuestions}  $questions / $limit',
                        style: caption)
                  else if (cartridge.type == 'werewolf')
                    Text(night ? l.gameTvNight : l.gameTvDay, style: caption)
                  else if (round != null)
                    Text('${l.gameRound} $round', style: caption),
                  for (final p in players)
                    Text(
                        '${p['seat'] == turn ? '▸ ' : ''}${p['name'] ?? ''}${cartridge.type == 'truth_or_dare' || cartridge.type == 'liars_bar' ? '  ${p['score'] ?? 0}' : ''}',
                        style: caption.copyWith(
                            decoration: p['alive'] == false
                                ? TextDecoration.lineThrough
                                : null)),
                ])),
        ]));
  }
}

/// The rulebook runs its example through the same board as a live round.
class CartridgeExample extends StatefulWidget {
  final Cartridge cartridge;
  const CartridgeExample({super.key, required this.cartridge});
  @override
  State<CartridgeExample> createState() => _CartridgeExampleState();
}

class _CartridgeExampleState extends State<CartridgeExample> {
  bool opened = false;
  final boardKey = GlobalKey();

  void toggleExample() {
    setState(() => opened = !opened);
    if (!opened) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final board = boardKey.currentContext;
      if (board == null) return;
      Scrollable.ensureVisible(board,
          duration: MediaQuery.disableAnimationsOf(board)
              ? Duration.zero
              : const Duration(milliseconds: 240),
          curve: Curves.easeOut);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final cart = widget.cartridge;
    final me = {
      'is_spectator': false,
      'private': {
        'cards': [2, 5, 9],
        'word': l.gameTvExampleWord
      },
      'public_state': {'questions': 3, 'max_questions': 20}
    };
    final events = <Map<String, dynamic>>[
      if (cart.type == 'undercover')
        {'event_type': 'describe', 'content': l.gameTvExampleClue},
      if (cart.type == 'turtle_soup')
        {
          'event_type': 'announce',
          'payload': {'surface': l.gameTvExampleCase}
        },
      if (cart.type == 'twenty_q') ...[
        {'event_type': 'ask', 'content': l.gameTvExampleAsk},
        {'event_type': 'answer', 'content': l.gameAnswerYes}
      ],
      if (cart.type == 'truth_or_dare')
        {
          'event_type': 'give_truth',
          'round': 1,
          'payload': {'content': l.gameTvExamplePrompt}
        },
      if (cart.type == 'liars_bar')
        {
          'event_type': 'declare',
          'round': 1,
          'content': '${l.gameDeclare} · 7'
        },
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
              onPressed: toggleExample,
              icon: Icon(opened ? Icons.expand_less : Icons.live_tv),
              label: Text(l.gameTvExample))),
      if (opened)
        CartridgeStage(key: boardKey, cartridge: cart, events: events, game: {
          'my': me,
          'round': 1,
          'phase': 'night',
          'current_turn_seat': 1,
          'players': [
            for (final (seat, score) in [(1, 2), (2, 1)])
              {
                'seat': seat,
                'name': '${l.gamePlayer} $seat',
                'score': score,
                'alive': true
              }
          ]
        }),
    ]);
  }
}

/// Six cartridge illustrations are drawn at TV resolution; no downloads or frame loop.
class _StageArt extends CustomPainter {
  final Cartridge cart;
  final bool night;
  final int used, limit;
  const _StageArt(this.cart, this.night, this.used, this.limit);
  @override
  void paint(Canvas canvas, Size size) {
    final fg = cart.accent;
    final paper = Paint()..color = fg;
    final shadow = Paint()..color = cart.ink;
    final line = Paint()
      ..color = fg
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader =
              LinearGradient(colors: [cart.ink, Color.lerp(cart.ink, fg, .16)!])
                  .createShader(Offset.zero & size));
    canvas.save();
    canvas.translate(size.width - 110, size.height / 2);
    canvas.scale(math.min(1, size.width / 320));
    void polygon(List<Offset> points, Paint paint) {
      final path = Path()..addPolygon(points, true);
      canvas.drawPath(path, paint);
    }

    void card(double x, double y, double angle, {bool file = false}) {
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(angle);
      final r = RRect.fromRectAndRadius(
          const Rect.fromLTWH(-15, -20, 30, 40), const Radius.circular(2));
      canvas.drawRRect(r, paper);
      if (file) {
        for (final width in [19.0, 12.0, 16.0]) {
          canvas.drawRect(Rect.fromLTWH(-10, -11, width, 2), shadow);
          canvas.translate(0, 6);
        }
      } else {
        polygon(
            const [Offset(0, -8), Offset(5, 0), Offset(0, 8), Offset(-5, 0)],
            shadow);
      }
      canvas.restore();
    }

    switch (cart.type) {
      case 'werewolf':
        canvas.drawCircle(const Offset(69, -15), 11, paper);
        if (night) {
          canvas.drawCircle(const Offset(74, -19), 10,
              Paint()..color = Color.lerp(cart.ink, fg, .15)!);
        }
        for (final (x, h) in [
          (2.0, 17.0),
          (18.0, 29.0),
          (35.0, 21.0),
          (93.0, 25.0)
        ]) {
          polygon([
            Offset(x - h * .36, 25),
            Offset(x, 25 - h * 1.5),
            Offset(x + h * .36, 25)
          ], shadow);
        }
        for (final x in [44.0, 66.0]) {
          canvas.drawRect(Rect.fromLTWH(x, 10, 15, 14), shadow);
          polygon([Offset(x - 2, 11), Offset(x + 7, 0), Offset(x + 17, 11)],
              shadow);
          canvas.drawRect(Rect.fromLTWH(x + 6, 14, 3, 5), paper);
        }
      case 'liars_bar':
        canvas.drawOval(const Rect.fromLTWH(-12, -23, 126, 56), line);
        card(27, 1, -.28);
        card(47, -2, -.04);
        card(67, 0, .23);
      case 'undercover':
        card(28, 2, -.18, file: true);
        card(64, -2, .12, file: true);
        canvas.drawLine(
            const Offset(34, 15),
            const Offset(73, -6),
            Paint()
              ..color = const Color(0xffb96a50)
              ..strokeWidth = 2);
      case 'turtle_soup':
        final sheet = Paint()..color = fg.withValues(alpha: .6);
        polygon(const [
          Offset(3, -19),
          Offset(68, -23),
          Offset(75, 23),
          Offset(9, 25)
        ], sheet);
        for (int i = 0; i < 3; i++) {
          canvas.drawLine(Offset(15, -9 + i * 8), Offset(46, -11 + i * 8),
              shadow..strokeWidth = 2);
        }
        canvas.drawCircle(const Offset(64, -2), 16, shadow);
        canvas.drawCircle(const Offset(64, -2), 13, line);
        canvas.drawLine(
            const Offset(76, 10), const Offset(90, 25), paper..strokeWidth = 5);
      case 'truth_or_dare':
        for (final (x, angle) in [(28.0, -.20), (69.0, .20)]) {
          canvas.save();
          canvas.translate(x, 0);
          canvas.rotate(angle);
          canvas.drawRRect(
              RRect.fromRectAndRadius(const Rect.fromLTWH(-8, -22, 16, 28),
                  const Radius.circular(8)),
              paper);
          for (int i = 0; i < 3; i++) {
            canvas.drawLine(
                Offset(-5, -15 + i * 4), Offset(5, -15 + i * 4), shadow);
          }
          canvas.drawArc(
              const Rect.fromLTWH(-12, -16, 24, 29), 0, math.pi, false, line);
          canvas.drawLine(const Offset(0, 13), const Offset(0, 22), line);
          canvas.drawLine(const Offset(-7, 22), const Offset(7, 22), line);
          canvas.restore();
        }
      case 'twenty_q':
        for (int i = 0; i < 20; i++) {
          final r = Rect.fromLTWH(4 + (i % 10) * 9, -9 + (i ~/ 10) * 12, 6, 8);
          canvas.drawRect(r, i * limit < used * 20 ? paper : line);
        }
      default:
        card(48, 0, -.08);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_StageArt old) =>
      old.cart.type != cart.type ||
      old.night != night ||
      old.used != used ||
      old.limit != limit;
}
