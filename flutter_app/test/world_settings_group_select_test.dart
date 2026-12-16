import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ai_companion/features/character/world_settings_screen.dart';
import 'package:ai_companion/providers/settings_provider.dart';
import 'package:ai_companion/services/api_client.dart';

import 'fake_api_adapter.dart';

/// 世界设定页分组＋批量勾选删除（A8 / 2026-10-11 用户点名「加上批量勾选删除」）。
///
/// 钉住的行为：
/// - 旧版按作者分组，新版支持原文确认并单列实时状态。
/// - 多选模式下行首是勾选框、编辑/删除按钮收起（防误触），顶栏显示已选数量并可全选/取消；
/// - 批量删除＝对每条各发一个 DELETE（逐条实测 0.01–0.05 秒，不为它加后端批量端点），
///   单条失败不中断整批，末尾如实提示「有 N 条没删掉」；
/// - 多选模式下返回键先退出多选，不会直接把整页关掉；
/// - 副标题不露后端字段名（原来是 "author: system · curated"）。
void main() {
  late FakeApiAdapter api;

  const int charId = 1;
  const String listPath = '/api/v1/characters/1/world-facts';

  Map<String, dynamic> fact({
    required int id,
    required String value,
    required String author,
    String predicate = 'curated',
  }) =>
      {
        'id': id,
        'subject_type': 'character',
        'subject_id': charId,
        'predicate': predicate,
        'object_value': value,
        'author': author,
        'is_authoritative': author == 'user',
        'epistemic_status': 'FACT',
        'asserted_at': '2026-10-11T10:00:00',
      };

  final mine = fact(id: 11, value: '我住在杭州', author: 'user', predicate: 'setting');
  final pendingA = fact(id: 12, value: '用户腰有旧伤', author: 'system');
  final pendingB = fact(id: 13, value: '用户喜欢安静', author: 'system');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = FakeApiAdapter();
    ApiClient().dio.httpClientAdapter = api;
    ApiClient().configure(baseUrl: 'http://127.0.0.1:9', token: 'test-token');
    api.json('GET', '/api/v1/characters/1/lorebook', {'items': []});
    api.json('GET', listPath, {
      'items': [mine, pendingA, pendingB],
    });
  });

  Widget app([String language = 'zh']) => ChangeNotifierProvider<SettingsProvider>(
        create: (_) => SettingsProvider(),
        child: MaterialApp(
          locale: Locale(language),
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            ...AppLocalizations.localizationsDelegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const WorldSettingsScreen(characterId: charId),
        ),
      );

  AppLocalizations l10nOf(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(WorldSettingsScreen)))!;

  Future<void> enterSelect(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.checklist));
    await tester.pumpAndSettle();
  }

  /// 顶栏那个批量删除按钮（`find.byIcon` 命中的是里面的 Icon，要往上取 IconButton 才拿得到 onPressed）。
  IconButton batchDeleteButton(WidgetTester tester) => tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.pause_circle_outline),
          matching: find.byType(IconButton),
        ),
      );

  const keywordPath = '/api/v1/characters/1/lorebook';
  const trigger = {
    'id': 11, 'title': 'Harbour', 'content': 'Only accepts coins',
    'keywords': ['port.{2,4}station'], 'exclude_keywords': ['airport'],
    'active': true, 'is_regex': true, 'probability': 65, 'inclusion_group': 'travel',
    'sticky_rounds': 1, 'cooldown_rounds': 2, 'revision': 'trigger-v1',
  };

  testWidgets('narrow English sheet keeps the reviewed keyword version on delete', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 610));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    api.json('GET', listPath, {
      'items': [], 'lorebook': [trigger], 'omitted_lorebook_ids': [11],
      'suggestions_enabled': false, 'suggestions_available': true,
    });
    String? revision;
    api.handle('DELETE', '$keywordPath/11', (r) {
      revision = r.queryParameters['revision'] as String?;
      return FakeApiAdapter.body({'ok': true});
    });
    await tester.pumpWidget(app('en'));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    expect(l10n.localeName, 'en');
    expect(find.text(l10n.worldOmitted), findsOneWidget);
    await tester.longPress(find.text('Harbour'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.delete));
    await tester.pumpAndSettle();
    expect(revision, 'trigger-v1');
    expect(tester.takeException(), isNull);
  });

  testWidgets('nonrecoverable machine entries show delete and stay out of batch pause', (tester) async {
    api.json('GET', listPath, {
      'items': [
        {...mine, 'can_restore': true},
        {...pendingA, 'can_restore': false, 'pending_review': false},
      ],
      'lorebook': [],
    });
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    await tester.tap(find.byTooltip(l10n.delete));
    await tester.pumpAndSettle();
    expect(find.text(l10n.confirmDelete), findsOneWidget);
    await tester.tap(find.text(l10n.cancel));
    await tester.pumpAndSettle();
    await enterSelect(tester);
    await tester.tap(find.text(l10n.worldFactSelectAll));
    await tester.pumpAndSettle();
    expect(find.text(l10n.worldFactSelectedCount(1)), findsOneWidget);
    expect(find.text(pendingA['object_value']), findsNothing);
    expect(api.requests.any((r) => r.method != 'GET'), isFalse);
  });

  testWidgets('the permanent setting limit never truncates a draft or original proposal', (tester) async {
    final old = 'x' * 201;
    api.json('GET', listPath, {
      'items': [{...pendingA, 'object_value': old, 'pending_review': true, 'revision': 'v1'}],
      'lorebook': [],
    });
    api.json('POST', '$listPath/12/conflicts', {'items': []});
    late Map body;
    api.handle('PUT', '$listPath/12', (r) {
      body = r.data as Map;
      return FakeApiAdapter.body({'ok': true});
    });
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    final editor = find.byType(TextFormField);
    await tester.enterText(editor, old);
    await tester.pumpAndSettle();
    expect(find.text('201 / 200'), findsOneWidget);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, l10n.save)).onPressed, isNull);
    await tester.enterText(editor, '😃' * 200);
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, l10n.save)).onPressed, isNotNull);
    await tester.tap(find.text(l10n.cancel));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.worldFactReview));
    await tester.pumpAndSettle();
    await tester.enterText(editor, 'z' * 201);
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, l10n.confirm)).onPressed, isNull);
    await tester.enterText(editor, old);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.confirm));
    await tester.pumpAndSettle();
    expect(body['content'], old);
    expect(body.containsKey('retire_memories'), isFalse);
  });

  testWidgets('same ID in the two stores stays separate when pausing', (tester) async {
    api.json('GET', listPath, {
      'items': [{...mine, 'revision': 'manual-v1'}],
      'lorebook': [trigger], 'omitted_lorebook_ids': [11],
    });
    api.json('DELETE', '$listPath/11', {'ok': true});
    late Map payload;
    api.handle('PATCH', '$keywordPath/11', (r) {
      payload = r.data as Map;
      return FakeApiAdapter.body({'ok': true});
    });
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    expect(find.text(l10n.worldOmitted), findsOneWidget);
    await enterSelect(tester);
    await tester.tap(find.text('Harbour'));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox).first).value, isFalse);
    expect(tester.widget<Checkbox>(find.byType(Checkbox).last).value, isTrue);
    await tester.tap(find.text(l10n.worldFactSelectAll));
    await tester.pumpAndSettle();
    expect(find.text(l10n.worldFactSelectedCount(2)), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.worldPauseSelected));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.worldPause));
    await tester.pumpAndSettle();
    expect(payload, {'active': false, 'revision': 'trigger-v1'});
    expect(api.requests.singleWhere((r) => r.method == 'DELETE').path, '$listPath/11');
  });

  testWidgets('auto suggestions are per character and leave saved entries intact', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const path = '/api/v1/characters/1/world-suggestions';
    var enabled = false;
    api.handle('GET', listPath, (r) => FakeApiAdapter.body({
      'items': [mine], 'lorebook': [trigger],
      'suggestions_enabled': enabled, 'suggestions_available': true,
    }));
    api.handle('PUT', path, (r) {
      enabled = r.data['enabled'] as bool;
      return FakeApiAdapter.body({'ok': true});
    });
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    for (final next in [true, false]) {
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, !next);
      await tester.tap(find.text(l10n.worldSuggestions));
      await tester.pumpAndSettle();
      expect(enabled, next);
      expect(find.text('Harbour'), findsOneWidget);
      expect(find.text(mine['object_value']), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('review asks before archiving, cancel keeps draft and clears selection', (tester) async {
    api.json('GET', listPath, {
      'items': [{...pendingA, 'revision': 'proposal-v1', 'pending_review': true}],
      'lorebook': [],
    });
    api.json('POST', '$listPath/12/conflicts', {'items': [
      {'id': 21, 'content': 'Previous street', 'source': 'chat', 'revision': 'a'},
      {'id': 22, 'content': 'Second address', 'source': 'diary', 'revision': 'b'},
    ]});
    late Map payload;
    api.handle('PUT', '$listPath/12', (r) {
      payload = r.data as Map;
      return FakeApiAdapter.body({'ok': true});
    });
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    await tester.tap(find.text(pendingA['object_value']));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'New street');
    for (final submit in [false, true]) {
      await tester.tap(find.text(l10n.confirm));
      await tester.pumpAndSettle();
      expect(find.text(l10n.worldConflictsHint), findsOneWidget);
      expect(find.byType(Checkbox), findsNWidgets(2));
      for (final box in tester.widgetList<Checkbox>(find.byType(Checkbox))) {
        expect(box.value, isFalse);
      }
      await tester.tap(find.text(submit ? 'Second address' : 'Previous street'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(submit ? l10n.confirm : l10n.cancel).last);
      await tester.pumpAndSettle();
      if (!submit) {
        expect(api.requests.any((r) => r.method == 'PUT'), isFalse);
        expect(find.text('New street'), findsOneWidget);
      }
    }
    expect(payload['content'], 'New street');
    expect(payload['revision'], 'proposal-v1');
    expect(payload['retire_memories'], [{'id': 22, 'revision': 'b'}]);
  });

  testWidgets('a failed conflict check never silently writes the setting', (tester) async {
    api.json('GET', listPath, {
      'items': [{...mine, 'revision': 'manual-v1'}], 'lorebook': [],
    });
    api.json('POST', '$listPath/11/conflicts', {}, status: 503);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    await tester.tap(find.text(mine['object_value']));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Keep my draft');
    await tester.tap(find.text(l10n.save));
    await tester.pumpAndSettle();
    expect(api.requests.any((r) => r.method == 'PUT'), isFalse);
    expect(find.text(l10n.saveFailed), findsOneWidget);
    expect(find.text('Keep my draft'), findsOneWidget);
  });

  testWidgets('the same editor defaults to always on and creates keyword entries on request', (tester) async {
    api.json('GET', listPath, {'items': [], 'lorebook': []});
    late Map manual, keyword;
    api.handle('POST', listPath, (r) {
      manual = r.data as Map;
      return FakeApiAdapter.body({'ok': true});
    });
    api.handle('POST', keywordPath, (r) {
      keyword = r.data as Map;
      return FakeApiAdapter.body({'ok': true});
    });
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    for (final useTrigger in [false, true]) {
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      expect(find.text(l10n.worldAlways), findsOneWidget);
      expect(find.text(l10n.lorebookKeywords), findsNothing);
      await tester.enterText(find.byType(TextFormField), 'My setting');
      await tester.pumpAndSettle();
      if (useTrigger) {
        await tester.tap(find.text(l10n.worldTrigger));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).at(1), 'Test title');
        await tester.enterText(find.byType(TextField).at(2), 'alpha，beta');
      }
      await tester.tap(find.text(l10n.save));
      await tester.pumpAndSettle();
    }
    expect(manual['content'], 'My setting');
    expect(keyword['content'], 'My setting');
    expect(keyword['keywords'], ['alpha', 'beta']);
    expect(keyword['title'], 'Test title');
  });

  for (final code in [409, 404]) {
    testWidgets('stale keyword editor reloads once after $code without replay', (tester) async {
      api.json('GET', listPath, {'items': [], 'lorebook': [trigger]});
      api.json('PUT', '$keywordPath/11', {}, status: code);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      final l10n = l10nOf(tester);
      await tester.tap(find.text('Harbour'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'My pending change');
      api.json('GET', listPath, {
        'items': [],
        'lorebook': [
          if (code == 409) {...trigger, 'title': 'Pier', 'revision': 'trigger-v2'},
        ],
      });
      await tester.tap(find.text(l10n.save));
      await tester.pumpAndSettle();
      expect(find.text(l10n.worldFactChanged), findsOneWidget);
      expect(find.text('Harbour'), findsNothing);
      expect(api.requests.where((r) => r.method == 'PUT'), hasLength(1));
      expect(api.requests.where((r) => r.method == 'GET'), hasLength(2));
      if (code == 409) {
        late Map sent;
        api.handle('PUT', '$keywordPath/11', (r) {
          sent = r.data as Map;
          return FakeApiAdapter.body({'ok': true});
        });
        await tester.tap(find.text('Pier'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField), 'Checked the revision');
        await tester.tap(find.text(l10n.save));
        await tester.pumpAndSettle();
        final writes = api.requests.where((r) => r.method == 'PUT').toList();
        expect(writes, hasLength(2));
        expect(sent['revision'], 'trigger-v2');
      }
    });
  }

  testWidgets('legacy JSON keyword strings survive cancel and a content edit', (tester) async {
    api.json('GET', listPath, {'items': []});
    final item = {...trigger}..remove('revision');
    api.json('GET', keywordPath, {'items': [
      {...item, 'keywords': '["port.{2,4}station"]', 'exclude_keywords': '["airport"]'},
    ]});
    late Map sent;
    api.handle('PUT', '$keywordPath/11', (r) {
      sent = r.data as Map;
      return FakeApiAdapter.body({'ok': true});
    });
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    await tester.tap(find.text('Harbour'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.cancel));
    await tester.pumpAndSettle();
    expect(api.requests, hasLength(2));
    await tester.tap(find.text('Harbour'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Changed');
    await tester.tap(find.text(l10n.save));
    await tester.pumpAndSettle();
    expect(api.requests.where((r) => r.method == 'PUT'), hasLength(1));
    expect(sent, {...item, 'content': 'Changed'}..remove('id'));
  });

  testWidgets('incomplete 4.0 response never submits default conditions without review', (tester) async {
    api.json('GET', listPath, {'items': []});
    api.json('GET', keywordPath, {'items': [
      {'id': 11, 'title': 'Harbour', 'content': 'Old', 'keywords': '["port"]',
        'exclude_keywords': '[]', 'active': true},
    ]});
    api.json('PUT', '$keywordPath/11', {'ok': true});
    await tester.pumpWidget(app('en'));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    await tester.tap(find.text('Harbour'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Changed');
    await tester.pumpAndSettle();
    final save = find.widgetWithText(TextButton, l10n.save);
    expect(tester.widget<TextButton>(save).onPressed, isNull);
    expect(api.requests.where((r) => r.method == 'PUT'), isEmpty);
    final review = find.text(l10n.worldReplaceUnknown);
    await tester.ensureVisible(review);
    await tester.pumpAndSettle();
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(save).onPressed, isNotNull);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(api.requests.where((r) => r.method == 'PUT'), hasLength(1));
  });

  testWidgets('editing a keyword entry preserves regex and all advanced options', (tester) async {
    api.json('GET', listPath, {'items': [], 'lorebook': [trigger]});
    late Map payload;
    api.handle('PUT', '$keywordPath/11', (r) {
      payload = r.data as Map;
      return FakeApiAdapter.body({'ok': true});
    });
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    await tester.tap(find.text('Harbour'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Coins and notes');
    await tester.tap(find.text(l10n.save));
    await tester.pumpAndSettle();
    expect(payload, {...trigger, 'content': 'Coins and notes'}..remove('id'));
  });

  testWidgets('inactive entries require explicit restore with the right version', (tester) async {
    api.json('GET', listPath, {
      'items': [], 'inactive': [{...mine, 'revision': 'manual-v1'}],
      'lorebook': [{...trigger, 'active': false}],
    });
    late Map manual, keyword;
    api.handle('POST', '$listPath/11/restore', (r) {
      manual = r.data as Map;
      return FakeApiAdapter.body({'ok': true});
    });
    api.handle('PATCH', '$keywordPath/11', (r) {
      keyword = r.data as Map;
      return FakeApiAdapter.body({'ok': true});
    });
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    expect(find.byTooltip(l10n.worldRestore), findsNWidgets(2));
    expect(api.requests.where((r) => r.method != 'GET'), isEmpty);
    await tester.tap(find.byTooltip(l10n.worldRestore).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.worldRestore).last);
    await tester.pumpAndSettle();
    expect(manual, {'revision': 'manual-v1'});
    expect(keyword, {'revision': 'trigger-v1', 'active': true});
  });

  testWidgets('review original wording with its version and leave live state alone', (tester) async {
    api.json('GET', listPath, {
      'items': [
        {...pendingA, 'pending_review': true, 'is_transient': false},
        {...pendingB, 'pending_review': false, 'is_transient': true},
      ],
    });
    late Map putData;
    api.handle('PUT', '$listPath/12', (request) {
      putData = request.data as Map;
      return FakeApiAdapter.body({'ok': true});
    });
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    expect(find.text(l10n.worldFactsGroupPending), findsOneWidget);
    expect(find.text(l10n.worldFactsTransient), findsOneWidget);
    await tester.tap(find.text(pendingA['object_value']));
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsOneWidget);
    await tester.tap(find.text(l10n.confirm));
    await tester.pumpAndSettle();
    final put = api.requests.singleWhere((request) => request.method == 'PUT');
    expect(put.path, '$listPath/12');
    expect(putData, {'content': pendingA['object_value'], 'previous_value': pendingA['object_value']});
  });

  testWidgets('a stale review is refreshed without silently retrying', (tester) async {
    api.json('PUT', '$listPath/12', {}, status: 409);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    await tester.tap(find.text(pendingA['object_value']));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Edited draft');
    api.json('GET', listPath, {
      'items': [{...pendingA, 'object_value': 'New revision'}],
    });
    await tester.tap(find.text(l10n.confirm));
    await tester.pumpAndSettle();
    expect(find.text(l10n.worldFactChanged), findsOneWidget);
    expect(find.text('New revision'), findsOneWidget);
    expect(api.requests.where((r) => r.method == 'PUT'), hasLength(1));
  });

  testWidgets('旧版按作者分成两组，待确认组带提示', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);

    expect(find.text(l10n.worldFactsGroupMine), findsOneWidget);
    expect(find.text(l10n.worldFactsGroupPending), findsOneWidget);
    expect(find.text(l10n.worldFactsPendingHint), findsOneWidget);
    expect(find.text('我住在杭州'), findsOneWidget);      // 我写的
    expect(find.text('用户腰有旧伤'), findsOneWidget);     // TA 记下的
    // 界面上不露后端字段名
    expect(find.textContaining('author:'), findsNothing);
    expect(find.textContaining('curated'), findsNothing);
  });

  testWidgets('多选：行首变勾选框、编辑与删除按钮收起，未选中时删除不可点', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);

    expect(find.byType(Checkbox), findsNothing);
    await enterSelect(tester);

    expect(find.byType(Checkbox), findsNWidgets(3));
    expect(find.byIcon(Icons.edit_outlined), findsNothing);   // 防误触
    expect(find.byIcon(Icons.pause_circle_outline), findsNWidgets(1)); // 只剩顶栏那一个批量删除
    expect(tester.widget<Checkbox>(find.byType(Checkbox).first).value, isFalse);
    expect(batchDeleteButton(tester).onPressed, isNull,
        reason: '一条都没选就不该能点删除');
    expect(find.text(l10n.worldFactSelectedCount(0)), findsOneWidget);

    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(find.text(l10n.worldFactSelectedCount(1)), findsOneWidget);
    expect(batchDeleteButton(tester).onPressed, isNotNull);
  });

  testWidgets('全选与取消全选', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);

    await enterSelect(tester);
    await tester.tap(find.text(l10n.worldFactSelectAll));
    await tester.pumpAndSettle();
    expect(find.text(l10n.worldFactSelectedCount(3)), findsOneWidget);
    for (final box in tester.widgetList<Checkbox>(find.byType(Checkbox))) {
      expect(box.value, isTrue);
    }

    await tester.tap(find.text(l10n.worldFactDeselectAll));
    await tester.pumpAndSettle();
    expect(find.text(l10n.worldFactSelectedCount(0)), findsOneWidget);
  });

  testWidgets('批量删除：选中两条 → 确认 → 各发一条 DELETE 并重拉列表', (tester) async {
    api.json('DELETE', '$listPath/12', {'ok': true});
    api.json('DELETE', '$listPath/13', {'ok': true});
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);

    await enterSelect(tester);
    await tester.tap(find.text('用户腰有旧伤'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('用户喜欢安静'));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.pause_circle_outline));
    await tester.pumpAndSettle();
    expect(find.text(l10n.worldPauseSelectedTitle(2)), findsOneWidget);

    api.requests.clear();
    await tester.tap(find.text(l10n.worldPause));
    await tester.pumpAndSettle();

    final deleted = api.requests
        .where((r) => r.method == 'DELETE')
        .map((r) => r.path)
        .toList();
    expect(deleted, containsAll(<String>['$listPath/12', '$listPath/13']));
    expect(deleted.length, 2, reason: '只删选中的两条，不碰「我的设定」');
    expect(api.requests.where((r) => r.method == 'GET' && r.path == listPath), isNotEmpty,
        reason: '删完要重新拉一次，列表不能停在旧快照');
    // 删除成功后退出多选模式，不留下半截勾选状态
    expect(find.byType(Checkbox), findsNothing);
  });

  testWidgets('批量删除：单条失败不中断整批，并如实报「有 N 条没删掉」', (tester) async {
    api.json('DELETE', '$listPath/11', {'ok': true});
    api.json('DELETE', '$listPath/13', {'ok': true});
    // 12 号不注册 → FakeApiAdapter 回 404（这一条删除会抛异常）
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);

    await enterSelect(tester);
    await tester.tap(find.text(l10n.worldFactSelectAll));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.pause_circle_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.worldPause));
    await tester.pumpAndSettle();

    final deleted = api.requests.where((r) => r.method == 'DELETE').map((r) => r.path).toList();
    expect(deleted, contains('$listPath/13'), reason: '排在失败那条后面的条目必须照删');
    expect(deleted, contains('$listPath/11'));
    expect(deleted, contains('$listPath/12'));
    expect(deleted.length, 3);
    expect(find.text(l10n.worldPauseFailed(1)), findsOneWidget);
  });

  testWidgets('多选模式下系统返回键先退出多选，不直接离开这一页', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await enterSelect(tester);
    expect(find.byType(Checkbox), findsNWidgets(3));

    await tester.binding.handlePopRoute();   // 系统返回：不点返回按钮（本页是 home，没有返回按钮）
    await tester.pumpAndSettle();
    // 勾选框收起＝回到普通浏览态，页面还在
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byType(WorldSettingsScreen), findsOneWidget);
    expect(find.byIcon(Icons.checklist), findsOneWidget);
  });
}
