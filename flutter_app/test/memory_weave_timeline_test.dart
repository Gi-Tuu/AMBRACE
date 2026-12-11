import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';
import 'package:ai_companion/providers/settings_provider.dart';
import 'package:ai_companion/features/home/shelf_workbook.dart';
import 'package:ai_companion/widgets/book_paper.dart';
import 'package:ai_companion/widgets/weave_detail_sheet.dart';
import 'package:ai_companion/features/home/room_object_route.dart';
import 'package:ai_companion/features/memory/memory_detail_screen.dart';
import 'package:ai_companion/widgets/scene_dialog.dart';

import 'package:ai_companion/features/life/life_timeline_screen.dart';
import 'package:ai_companion/features/memory/memory_book_screen.dart';
import 'package:ai_companion/features/memory/timeline_screen.dart';
import 'package:ai_companion/features/weave/weave_library_screen.dart';
import 'package:ai_companion/services/api_client.dart';
import 'package:ai_companion/widgets/aurora_card.dart';
import 'package:ai_companion/widgets/empty_state.dart';

import 'fake_api_adapter.dart';

/// Aurora Phase 3 P8 记忆本/织库/时光测试：
/// 玻璃 AppBar、AuroraCard 记忆卡、EmptyState 空态/错误态、时间线结构、生活时光行。
void main() {
  late FakeApiAdapter api;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = FakeApiAdapter();
    ApiClient().dio.httpClientAdapter = api;
    ApiClient().configure(baseUrl: 'http://127.0.0.1:9', token: 'test-token');
    _mockAll(api);
  });

  Widget host(Widget child) => ChangeNotifierProvider(
      create: (_) => SettingsProvider(),
      child: MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          ...AppLocalizations.localizationsDelegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: child,
      ));

  group('MemoryBookScreen', () {
    testWidgets('glass AppBar + AuroraCard memory card with stars/source',
        (tester) async {
      await tester.pumpWidget(host(
          const MemoryBookScreen(characterId: 1, characterName: 'Alpha')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Alpha'), findsWidgets); // AppBar 标题
      expect(find.textContaining('remembered content'), findsOneWidget);
      expect(find.byType(AuroraCard), findsAtLeastNWidgets(1));
      expect(find.byIcon(Icons.star), findsWidgets); // 星标
    });

    testWidgets('error -> EmptyState loadFailed + retry recovers',
        (tester) async {
      api.json('GET', '/api/v1/memories', {'detail': 'boom'}, status: 500);
      await tester.pumpWidget(host(
          const MemoryBookScreen(characterId: 1, characterName: 'Alpha')));
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(
          tester.element(find.byType(MemoryBookScreen)))!;

      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.text(l10n.loadFailed), findsOneWidget);
      expect(find.text(l10n.retry), findsOneWidget);

      _mockAll(api);
      await tester.tap(find.text(l10n.retry));
      await tester.pumpAndSettle();
      expect(find.byType(EmptyState), findsNothing);
    });

    testWidgets('empty -> EmptyState with noMemories', (tester) async {
      api.json('GET', '/api/v1/memories', {
        'memories': [],
        'total': 0,
      });
      await tester.pumpWidget(host(
          const MemoryBookScreen(characterId: 1, characterName: 'Alpha')));
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(
          tester.element(find.byType(MemoryBookScreen)))!;

      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.text(l10n.noMemories), findsOneWidget);
    });
  });

  group('WeaveLibraryScreen', () {
    testWidgets('card and its detail are both on paper', (tester) async {
      await tester.pumpWidget(host(const WeaveLibraryScreen()));
      await tester.pumpAndSettle();
      expect(find.text('weave card title'), findsOneWidget);
      expect(find.byType(BookPaperSection), findsOneWidget);

      await tester.tap(find.text('weave card title'));
      await tester.pumpAndSettle();
      expect(find.byType(WeaveDetailSheet), findsOneWidget);
      expect(find.byType(ShelfWorkbook), findsNWidgets(2));
      expect(find.text('weave card title'), findsWidgets);

      await tester.tap(find.text('A related memory on paper'));
      await tester.pumpAndSettle();
      final memory = find.byType(MemoryDetailScreen);
      expect(find.descendant(of: memory, matching: find.byType(ShelfWorkbook)), findsOneWidget);
      final l10n = AppLocalizations.of(tester.element(memory))!;
      await tester.tap(find.descendant(of: memory, matching: find.byTooltip(l10n.delete)));
      await tester.pumpAndSettle();
      expect(find.byType(SceneDialog), findsOneWidget);
      RoomCardGate.dismissTop();
      await tester.pumpAndSettle();
      expect(find.byType(SceneDialog), findsNothing);
      expect(memory, findsOneWidget);
      expect(api.requests.where((request) => request.method == 'DELETE'), isEmpty);
      await tester.tapAt(const Offset(4, 300));
      await tester.pumpAndSettle();
      expect(memory, findsNothing);
      expect(find.byType(WeaveDetailSheet), findsOneWidget);
    });

    testWidgets('dedup preview and confirmation preserve the selected domain', (tester) async {
      final domains = <String>[];
      api.handle('POST', '/api/v1/weave/cards/dedup-check', (request) {
        domains.add(request.queryParameters['domain'] as String);
        return FakeApiAdapter.body({
          'groups': [
            {
              'keeper': {'title': 'First card', 'memory_count': 2},
              'duplicates': [{'title': 'Second card', 'memory_count': 1}],
            },
          ],
        });
      });
      api.handle('POST', '/api/v1/weave/cards/dedup', (request) {
        domains.add(request.queryParameters['domain'] as String);
        return FakeApiAdapter.body({'groups': 1, 'removed': 1});
      });
      await tester.pumpWidget(host(const WeaveLibraryScreen(initialDomain: 'private')));
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(tester.element(find.byType(WeaveLibraryScreen)))!;

      await tester.tap(find.text(l10n.weaveCheckDup));
      await tester.pumpAndSettle();
      expect(find.textContaining('First card'), findsOneWidget);
      expect(find.textContaining('Second card'), findsOneWidget);
      expect(domains, ['private']);
      await tester.tap(find.text(l10n.weaveExecuteDedup));
      await tester.pumpAndSettle();
      expect(domains, ['private']);
      await tester.tap(find.text(l10n.weaveExecuteDedup));
      await tester.pumpAndSettle();
      expect(domains, ['private', 'private']);
    });
  });

  group('TimelineScreen', () {
    testWidgets('glass AppBar + days card + timeline entries in AuroraCard',
        (tester) async {
      await tester.pumpWidget(host(
          const TimelineScreen(characterId: 1, characterName: 'Alpha')));
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(
          tester.element(find.byType(TimelineScreen)))!;

      expect(find.text(l10n.daysKnown('Alpha', 300)), findsOneWidget);
      expect(find.text('first meeting milestone'), findsOneWidget);
      expect(find.byType(AuroraCard), findsAtLeastNWidgets(1));
    });
  });

  group('LifeTimelineScreen', () {
    testWidgets('glass AppBar + AuroraCard rows render', (tester) async {
      await tester.pumpWidget(host(
          const LifeTimelineScreen(characterId: 1, characterName: 'Alpha')));
      await tester.pumpAndSettle();

      expect(find.textContaining('life moment content'), findsOneWidget);
      expect(find.byType(AuroraCard), findsAtLeastNWidgets(1));
    });
  });
}

void _mockAll(FakeApiAdapter api) {
  api.json('GET', '/api/v1/memories', {
    'memories': [
      {
        'id': 1,
        'character_id': 1,
        'memory_type': 'event',
        'content': 'remembered content',
        'importance': 4,
        'speaker_type': 'user',
        'is_locked': false,
      },
    ],
    'total': 1,
  });
  api.json('GET', '/api/v1/weave/cards', {
    'cards': [
      {
        'id': 1,
        'character_id': 1,
        'title': 'weave card title',
        'summary': 'weave card summary text',
        'memory_count': 3,
        'created_at': '2026-08-28T02:00:00Z',
      },
    ],
    'total': 1,
  });
  api.json('GET', '/api/v1/weave/cards/1', {
    'id': 1,
    'character_id': 1,
    'title': 'weave card title',
    'summary': 'weave card summary text',
    'memory_count': 3,
    'memories': [
      {'id': 10, 'memory_type': 'event', 'content': 'A related memory on paper'},
    ],
    'created_at': '2026-08-28T02:00:00Z',
  });
  api.json('GET', '/api/v1/timeline/1', {
    'character_id': 1,
    'character_name': 'Alpha',
    'days_known': 300,
    'has_milestones': true,
    'items': [
      {
        'date': '2026-08-28',
        'type': 'first_chat',
        'title': 'first meeting milestone',
        'desc': 'the day we first talked',
      },
    ],
  });
  api.json('GET', '/api/v1/life/timeline', {
    'items': [
      {
        'id': 1,
        'sub_type': 'life_event',
        'content': 'life moment content',
        'created_at': '2026-08-28T02:00:00Z',
      },
    ],
  });
}
