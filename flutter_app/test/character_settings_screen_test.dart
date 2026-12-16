import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ai_companion/features/character/character_settings_screen.dart';
import 'package:ai_companion/services/api_client.dart';
import 'package:ai_companion/features/home/shelf_workbook.dart';
import 'package:ai_companion/features/character/memory_trace_screen.dart';
import 'package:ai_companion/features/character/world_settings_screen.dart';

import 'fake_api_adapter.dart';

/// 角色设置纸页的七组入口、写回、展开和子纸页返回。
void main() {
  late FakeApiAdapter api;
  late _CapturingAdapter capture;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    capture = _CapturingAdapter();
    api = capture;
    ApiClient().dio.httpClientAdapter = capture;
    ApiClient().configure(baseUrl: 'http://127.0.0.1:9', token: 'test-token');
    api.json('GET', '/api/v1/scheduler/settings/1', {
      'enable_proactive': true,
      'memory_review_enabled': true,
      'diary_enabled': true,
      'moments_enabled': true,
      'moments_comment_enabled': true,
      'state_trigger_enabled': true,
      'cold_war_enabled': true,
      'mood_badge_enabled': true,
      'image_gen_enabled': false,
      'privacy_enabled': true,
      'privacy_lock_enabled': true,
      'reasoning_level': 0,
      'life_enabled': true,
      'life_share_enabled': true,
      'life_intensity': 'low',
      'frequency': 'medium',
      'dnd_enabled': false,
      'check_in_enabled': false,
    });
    api.json('GET', '/api/v1/characters/1', {
      'id': 1,
      'name': 'Alpha',
      'cognitive_loop_enabled': false,
    });
    api.json('PUT', '/api/v1/scheduler/settings/1', {});
    for (final child in ['lorebook', 'world-facts', 'memory-trace']) {
      api.json('GET', '/api/v1/characters/1/$child', {'items': []});
    }
  });

  Widget app() => MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          ...AppLocalizations.localizationsDelegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: const CharacterSettingsScreen(characterId: 1, characterName: 'Alpha'),
      );

  AppLocalizations l10nOf(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(CharacterSettingsScreen)))!;

  Future<void> selectSection(WidgetTester tester, String label) async {
    await tester.tap(find.widgetWithText(ChoiceChip, label));
    await tester.pumpAndSettle();
  }

  testWidgets('shows seven bookmarks and opens the daily section first',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);

    expect(find.text(l10n.charSettings), findsOneWidget);
    expect(find.byType(ShelfWorkbook), findsOneWidget);
    for (final tab in [
      l10n.dailyGroup,
      l10n.creationGroup,
      l10n.worldGroup,
      l10n.socialGroup,
      l10n.privacyGroup,
      l10n.statusGroup,
      l10n.memoryTraceGroup,
    ]) {
      expect(find.widgetWithText(ChoiceChip, tab), findsOneWidget);
    }
    expect(tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, l10n.dailyGroup)).selected, isTrue);
    expect(find.text(l10n.aiDiary), findsOneWidget);
  });

  testWidgets('tapping a switch row PUTs the field and updates UI',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);


    await tester.tap(find.text(l10n.aiDiary));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final body = capture.bodies['PUT /api/v1/scheduler/settings/1'];
    expect(body, isNotNull, reason: 'PUT should be called');
    expect(body!, contains('diary_enabled'));
    expect(body, contains('false'));
    // UI 更新：Switch 关闭（组内 SwitchListTile 的 value 反转）；
    // 这里通过再次点击恢复 true 验证状态机
    await tester.tap(find.text(l10n.aiDiary));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final body2 = capture.bodies['PUT /api/v1/scheduler/settings/1'];
    expect(body2!, contains('true'));
  });

  testWidgets('expansion switch: tapping aiOfflineLife reveals children',
      (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);

    // 展开前子项不可见
    expect(find.text(l10n.lifeShare), findsNothing);

    await tester.tap(find.text(l10n.aiOfflineLife));
    await tester.pumpAndSettle();

    // 子项出现：自然分享开关 + 生活强度 SegmentedButton
    expect(find.text(l10n.lifeShare), findsOneWidget);
    expect(find.text(l10n.lifeIntensity), findsOneWidget);
    expect(find.byType(SegmentedButton<String>), findsOneWidget);
  });

  testWidgets('child pages open on paper and return to the selected bookmark',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);

    for (final (section, label, screen) in [
      (l10n.worldGroup, l10n.worldFactsTitle, WorldSettingsScreen),
      (l10n.memoryTraceGroup, l10n.memoryTraceTitle, MemoryTraceScreen),
    ]) {
      await selectSection(tester, section);
      if (section == l10n.worldGroup) {
        expect(find.text(l10n.lorebookTitle), findsNothing);
        expect(find.text(l10n.worldFactsTitle), findsOneWidget);
      }
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.descendant(
        of: find.byType(screen),
        matching: find.byType(ShelfWorkbook),
      ), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(
          find.widgetWithText(ChoiceChip, section)).selected, isTrue);
    }
    expect(tester.takeException(), isNull);
  });
}

/// 捕获 PUT/POST body 的适配器（同 character_edit_screen_test 的方案）。
class _CapturingAdapter extends FakeApiAdapter {
  final Map<String, String> bodies = {};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (requestStream != null) {
      final bytes = <int>[];
      await for (final chunk in requestStream) {
        bytes.addAll(chunk);
      }
      bodies['${options.method} ${options.uri.path}'] = utf8.decode(bytes);
      return super.fetch(
          options, Stream<Uint8List>.value(Uint8List.fromList(bytes)), cancelFuture);
    }
    if (options.method != 'GET' && options.data != null) {
      final d = options.data;
      bodies['${options.method} ${options.uri.path}'] =
          d is String ? d : jsonEncode(d);
    }
    return super.fetch(options, requestStream, cancelFuture);
  }
}
