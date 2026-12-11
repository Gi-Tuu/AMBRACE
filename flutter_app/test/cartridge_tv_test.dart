import 'package:ai_companion/features/game/cartridge_tv.dart';
import 'package:ai_companion/features/game/game_console_screen.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:ai_companion/services/api_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(Widget child) => MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    home: child);

void main() {
  testWidgets(
      'the village conceals night actors; a spectator cannot see another hand',
      (tester) async {
    final state = <String, dynamic>{
      'phase': 'night',
      'round': 1,
      'current_turn_seat': 2,
      'players': [
        {'seat': 2, 'name': 'Birch', 'alive': true}
      ],
      'my': {
        'is_spectator': true,
        'private': {
          'cards': [7, 9]
        }
      },
    };
    Future<void> show(String type) => tester.pumpWidget(host(Scaffold(
        body: CartridgeStage(
            cartridge: Cartridge(type, type, ''), game: state))));
    await show('werewolf');
    expect(find.text('Birch'), findsOneWidget);
    expect(find.textContaining('▸'), findsNothing);
    state['phase'] = 'day_speak';
    await show('werewolf');
    expect(find.textContaining('▸ Birch'), findsOneWidget);
    await show('liars_bar');
    expect(find.text('7'), findsNothing);
  });

  testWidgets(
      'each built-in cartridge has its own rulebook and example in a TV-sized viewport',
      (tester) async {
    tester.view.physicalSize = const Size(360, 196);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final requests = <RequestOptions>[];
    final fixture = InterceptorsWrapper(onRequest: (r, h) {
      requests.add(r);
      final rows = [
        for (final type in ['werewolf', 'liars_bar'])
          {
            'game_type': type,
            'title': '$type badge',
            'archive': {'game_name': '$type record'}
          }
      ];
      final data = r.path.endsWith('/characters')
          ? {'characters': []}
          : {'items': r.path.endsWith('/content') ? [] : rows};
      h.resolve(Response(requestOptions: r, data: data, statusCode: 200));
    });
    ApiClient().dio.interceptors.insert(0, fixture);
    addTearDown(() => ApiClient().dio.interceptors.remove(fixture));
    final rules = <String>{};
    for (final id in [
      'werewolf',
      'liars_bar',
      'turtle_soup',
      'undercover',
      'truth_or_dare',
      'twenty_q'
    ]) {
      final cart = Cartridge(id, id, '');
      await tester.pumpWidget(host(GameConsoleScreen(
          key: ValueKey(id),
          cartridge: {
            'game_type': id,
            'name': id,
            'min_players': 2,
            'max_players': 4
          })));
      await tester.pumpAndSettle();
      final l =
          AppLocalizations.of(tester.element(find.byType(GameConsoleScreen)))!;
      rules.add(cart.rules(l));
      Future<void> open(String text) async {
        if (find.text(text).evaluate().isEmpty) {
          await tester.scrollUntilVisible(find.text(text), 75,
              scrollable: find.byType(Scrollable).first);
        }
        await Scrollable.ensureVisible(tester.element(find.text(text)),
            alignment: .5);
        await tester.pumpAndSettle();
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }

      await open(l.gameTvRules);
      expect(find.text(cart.rules(l)), findsOneWidget);
      await open(l.gameTvExample);
      expect(find.text(cart.station(l)), findsOneWidget);
      expect(find.byType(CartridgeStage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      if (id == 'werewolf') {
        await open(l.gameHistoryTitle);
        expect(requests.last.queryParameters['game_type'], id);
        final history = find.byType(ExpansionTile);
        expect(history, findsOneWidget);
        expect(find.descendant(of: history, matching: find.text(l.gameFilterWerewolf)), findsOneWidget);
        expect(find.text(l.gameFilterLiarsBar), findsNothing);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await open(l.gameAchievementsTitle);
        expect(
            requests
                .where((r) => r.path.endsWith('/stats'))
                .last
                .queryParameters['game_type'],
            id);
        await tester.scrollUntilVisible(find.text('$id badge'), 100,
            scrollable: find.byType(Scrollable).last);
        expect(find.text('liars_bar badge'), findsNothing);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await open(l.gameContentTitle);
        expect(requests.last.queryParameters['game_type'], id);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    }
    expect(rules.length, 6);
  });
}
