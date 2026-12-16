import 'package:ai_companion/features/character/memory_trace_screen.dart';
import 'package:ai_companion/features/memory/memory_detail_screen.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:ai_companion/models/memory.dart';
import 'package:ai_companion/providers/settings_provider.dart';
import 'package:ai_companion/services/api_client.dart';
import 'package:ai_companion/widgets/book_paper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_api_adapter.dart';

const _path = '/api/v1/memories/11/correction';
const _wrong = 'Search is unavailable forever.';
const _fixed = 'Search timed out yesterday.';

Map<String, dynamic> _preview(
        {String content = _wrong, String revision = 'm1'}) =>
    {
      'status': 'ok',
      'memory': {
        'id': 11,
        'character_id': 7,
        'content': content,
        'source_label': 'Original chat',
        'revision': revision,
      },
      'related': [
        {
          'id': 12,
          'content': 'Old inference',
          'revision': 'a',
          'relation': 'derived'
        },
        {
          'id': 13,
          'content': 'Another fact',
          'revision': 'b',
          'relation': 'same_source'
        },
      ],
      'truncated': false,
    };

void main() {
  late FakeApiAdapter api;
  late Map posted;
  late AppLocalizations l10n;
  final memory = Memory(
    id: 11,
    memoryType: 'event',
    content: _wrong,
    importance: 1,
    createdAt: '2026-12-12T00:00:00Z',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = FakeApiAdapter();
    ApiClient().dio.httpClientAdapter = api;
    ApiClient().configure(baseUrl: 'http://127.0.0.1:9', token: 'tester');
    api.json('GET', _path, _preview());
    api.handle('POST', _path, (request) {
      posted = request.data as Map;
      return FakeApiAdapter.body({
        'status': 'ok',
        'memory_id': 11,
        'content': posted['content'],
        'retired_ids': [for (final row in posted['retire']) row['id']],
      });
    });
  });

  Future<void> open(WidgetTester tester, {bool trace = false}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(340, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => SettingsProvider(),
      child: BookPaper(
        frame: (child) => child,
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: trace
              ? const MemoryTraceScreen(characterId: 7, characterName: 'Lee')
              : MemoryDetailScreen(memory: memory, inHandset: true),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    if (trace) {
      await tester.tap(find.text('Search issue'));
      await tester.pumpAndSettle();
    }
    l10n = AppLocalizations.of(tester
        .element(find.byType(trace ? MemoryTraceScreen : MemoryDetailScreen)))!;
    await tester.ensureVisible(find.text(l10n.memoryCorrection));
    await tester.tap(find.text(l10n.memoryCorrection));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'only selected related memories are retired and the original updates',
      (tester) async {
    await open(tester);
    expect(find.textContaining('Original chat'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNWidgets(2));
    expect(
        tester
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .every((e) => e.value == false),
        isTrue);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull);
    await tester.enterText(find.byType(TextField), _fixed);
    await tester.tap(find.text('Old inference'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.memorySaveEdit));
    await tester.pumpAndSettle();
    expect(posted, {
      'revision': 'm1',
      'content': _fixed,
      'retire': [
        {'id': 12, 'revision': 'a'}
      ],
    });
    expect(find.byType(MemoryDetailScreen), findsOneWidget);
    expect(find.text(_fixed), findsOneWidget);
    expect(api.requests.where((r) => r.path == '/api/v1/memories/11/history'),
        hasLength(2));
  });

  testWidgets('independent choices are opt-in and disambiguate the same id', (tester) async {
    api.json('GET', _path, {
      ..._preview(),
      'related': [],
      'conflicts': [
        for (final kind in ['user_fact', 'world_setting', 'relationship_summary', 'pinned'])
          {
            'kind': kind,
            'scope': kind == 'user_fact' ? 'account' : 'character',
            'content': 'data $kind',
            'id': 12,
            'revision': 'version $kind',
            'source': 'chat',
          },
      ],
    });
    api.handle('POST', _path, (request) {
      posted = request.data as Map;
      return FakeApiAdapter.body({
        'status': 'ok', 'memory_id': 11, 'content': _wrong,
        'retired_conflicts': [{'kind': 'user_fact', 'id': 12}],
        'remaining_conflicts': 3,
      });
    });
    await open(tester);
    expect(find.text('data user_fact'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    await tester.ensureVisible(find.text('data user_fact'));
    await tester.tap(find.text('data user_fact'));
    await tester.pumpAndSettle();
    expect(tester.widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
        .where((e) => e.value == true), hasLength(1));
    await tester.tap(find.text(l10n.memorySaveEdit));
    await tester.pumpAndSettle();
    expect(posted['retire'], isEmpty);
    expect(posted['retire_conflicts'], [
      {'kind': 'user_fact', 'id': 12, 'revision': 'version user_fact'},
    ]);
    expect(find.byType(MemoryDetailScreen), findsOneWidget);
  });

  testWidgets('account scope must be explicit and a stale selection is cleared', (tester) async {
    Map<String, dynamic> review(String revision) => {
      ..._preview(),
      'related': [],
      'conflicts': [
        {
          'kind': 'user_fact', 'scope': 'account', 'id': 10,
          'content': 'Shared info', 'revision': revision,
        },
      ],
    };
    api.json('GET', _path, review('initial'));
    api.json('POST', _path, {}, status: 409);
    await open(tester);
    expect(find.text(l10n.memoryCorrectionShared), findsOneWidget);
    expect(find.text(l10n.memoryCorrectionRemaining), findsOneWidget);
    await tester.tap(find.text('Shared info'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.memoryCorrectionRemaining), findsNothing);
    await tester.tap(find.text(l10n.memorySaveEdit));
    await tester.pumpAndSettle();
    api.json('GET', _path, review('newer'));
    await tester.tap(find.text(l10n.refresh));
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isFalse);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
  });

  testWidgets('returning without saving sends no write', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), _fixed);
    await tester.tap(find.text(l10n.cancel));
    await tester.pumpAndSettle();
    expect(find.text(_wrong), findsOneWidget);
    expect(api.requests.where((r) => r.method == 'POST'), isEmpty);
  });

  testWidgets(
      'on conflict preserve draft, discard selections and require review',
      (tester) async {
    api.json('POST', _path, {}, status: 409);
    await open(tester);
    await tester.enterText(find.byType(TextField), _fixed);
    await tester.tap(find.text('Old inference'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.memorySaveEdit));
    await tester.pumpAndSettle();
    expect(find.text(l10n.memoryCorrectionChanged), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
    api.json(
        'GET', _path, _preview(content: 'A different draft', revision: 'm2'));
    await tester.tap(find.text(l10n.refresh));
    await tester.pumpAndSettle();
    expect(find.text(l10n.memoryCorrectionReview), findsOneWidget);
    expect(find.text('A different draft'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        _fixed);
    expect(
        tester
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .every((e) => e.value == false),
        isTrue);
    expect(api.requests.where((r) => r.method == 'POST'), hasLength(1));
  });

  testWidgets(
      'trace hit opens the current record, can retire without changing the root',
      (tester) async {
    api.json('GET', '/api/v1/characters/7/memory-trace', {
      'character_id': 7,
      'traces': [
        {
          'steps': {
            'query': 'Search issue',
            'returned': [
              {'id': 11, 'preview': 'Historical excerpt'}
            ],
          }
        },
      ],
    });
    await open(tester, trace: true);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        _wrong);
    await tester.tap(find.text('Old inference'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.memorySaveEdit));
    await tester.pumpAndSettle();
    expect(posted['content'], _wrong);
    expect(posted['retire'], [
      {'id': 12, 'revision': 'a'}
    ]);
    expect(find.textContaining('Historical excerpt'), findsOneWidget);
    expect(find.text(l10n.memoryUpdatedOk), findsOneWidget);
  });

  testWidgets('inactive memory blocks edits', (tester) async {
    api.json('GET', _path, {}, status: 409);
    await open(tester);
    expect(find.text(l10n.memoryCorrectionInactive), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('cannot submit a draft after switching accounts', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), _fixed);
    await tester.pumpAndSettle();
    ApiClient().configure(baseUrl: 'http://127.0.0.1:9', token: 'new-session');
    await tester.tap(find.text(l10n.memorySaveEdit));
    await tester.pumpAndSettle();
    expect(api.requests.where((r) => r.method == 'POST'), isEmpty);
    expect(find.byType(TextField), findsNothing);
  });
}
