import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';
import 'package:ai_companion/providers/settings_provider.dart';
import 'package:ai_companion/features/home/shelf_workbook.dart';
import 'package:ai_companion/widgets/scene_dialog.dart';

import 'package:ai_companion/features/diary/diary_screen.dart';
import 'package:ai_companion/features/diary/journal_paper_sheet.dart';
import 'package:ai_companion/features/diary/my_diary_screen.dart';
import 'package:ai_companion/features/diary/my_memos_screen.dart';
import 'package:ai_companion/services/api_client.dart';
import 'package:ai_companion/widgets/aurora_card.dart';
import 'package:ai_companion/widgets/character_calendar_faces.dart';
import 'package:ai_companion/widgets/empty_state.dart';
import 'package:ai_companion/widgets/photo_stack.dart';

import 'fake_api_adapter.dart';

/// Aurora Phase 3 P7 日记四页测试：
/// 角色日记（玻璃 AppBar + AuroraCard 条目 + 空态）、我的日记（列表/FAB/空态）、
/// 日记编辑（分组/输入框）、我的备忘（列表/空态）。
void main() {
  late FakeApiAdapter api;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = FakeApiAdapter();
    ApiClient().dio.httpClientAdapter = api;
    ApiClient().configure(baseUrl: 'http://127.0.0.1:9', token: 'test-token');
    final today =
        '${DateTime.now().year.toString().padLeft(4, '0')}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}';
    api.json('GET', '/api/v1/diary/1', {
      'entries': [
        {
          'id': 1,
          'diary_date': today, // 日记树只自动展开今天
          'content': 'diary content for today',
          'character_id': 1,
        },
      ],
    });
    api.json('GET', '/api/v1/privacy/1/diary', {'enabled': false});
    api.json('GET', '/api/v1/user/diaries', {
      'diaries': [
        {
          'id': 1,
          'diary_date': '2026-08-28',
          'content': 'my own diary entry',
        },
      ],
    });
    api.json('GET', '/api/v1/user/memos', {
      'memos': [
        {
          'id': 1,
          'title': 'shopping list',
          'content': 'milk and eggs',
        },
      ],
    });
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

  group('DiaryScreen (character diary)', () {
    testWidgets('AppBar + AuroraCard diary entry render', (tester) async {
      await tester.pumpWidget(host(
          const DiaryScreen(characterId: 1, characterName: 'Alpha')));
      await tester.pumpAndSettle();

      expect(find.text('Alpha的日记'), findsOneWidget);
      // 修复后：今天分区自动展开，条目无需手动点击即可见。
      expect(find.textContaining('diary content for today'), findsOneWidget);
      expect(find.byType(AuroraCard), findsOneWidget);
    });

    testWidgets(
        'today group auto-expands, MM-dd label, collapse/expand works',
        (tester) async {
      final todayLabel =
          '${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}';
      await tester.pumpWidget(host(
          const DiaryScreen(characterId: 1, characterName: 'Alpha')));
      await tester.pumpAndSettle();

      // 今天分区自动展开：条目无需点击即可见。
      expect(find.textContaining('diary content for today'), findsOneWidget);
      expect(find.byType(AuroraCard), findsOneWidget);

      // 日期标签为 MM-dd，绝不出现重复拼接形如「2026-08-2026-08-29」。
      expect(find.textContaining('2026-08-2026-08-29'), findsNothing);
      expect(find.text(todayLabel), findsWidgets);

      // 点击收起：条目隐藏。
      await tester.tap(find.widgetWithText(InkWell, todayLabel));
      await tester.pumpAndSettle();
      expect(find.textContaining('diary content for today'), findsNothing);

      // 点击展开：条目重新可见。
      await tester.tap(find.widgetWithText(InkWell, todayLabel));
      await tester.pumpAndSettle();
      expect(find.textContaining('diary content for today'), findsOneWidget);
    });

    testWidgets('empty -> EmptyState with noDiary', (tester) async {
      api.json('GET', '/api/v1/diary/1', {'entries': []});
      await tester.pumpWidget(host(
          const DiaryScreen(characterId: 1, characterName: 'Alpha')));
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(
          tester.element(find.byType(DiaryScreen)))!;

      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.text(l10n.noDiary), findsOneWidget);
    });
  });

  group('MyDiaryScreen', () {
    testWidgets('history is printed on the journal paper', (tester) async {
      await tester.pumpWidget(host(const MyDiaryScreen()));
      await tester.pumpAndSettle();

      expect(find.text('2026-08-28'), findsOneWidget);
      expect(find.textContaining('my own diary entry'), findsOneWidget);
      final l10n = AppLocalizations.of(tester.element(find.byType(MyDiaryScreen)))!;
      expect(find.byType(ShelfWorkbook), findsOneWidget);
      expect(find.byTooltip(l10n.writeTodayDiary), findsOneWidget);
    });

    testWidgets('empty -> EmptyState with noDiaryHint', (tester) async {
      api.json('GET', '/api/v1/user/diaries', {'diaries': []});
      await tester.pumpWidget(host(const MyDiaryScreen()));
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(tester.element(find.byType(MyDiaryScreen)))!;

      expect(find.text(l10n.noDiaryHint), findsOneWidget);
    });
  });

  group('日记纸页（手账撕下来的一页）', () {
    testWidgets('签名动画逐字绘制并在最后落款后提交', (tester) async {
      var signed = false;
      await tester.pumpWidget(host(Material(
        child: SignatureLine(
          name: 'Sample',
          onSigned: () => signed = true,
        ),
      )));
      await tester.tap(find.byType(SignatureLine));
      await tester.pump();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(signed, isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(signed, isTrue);
    });

    testWidgets('月历＋铅笔格＋签名落款，不含系统表单与火漆章', (tester) async {
      await tester.pumpWidget(host(const DiaryPaperSheet()));
      await tester.pumpAndSettle(); // 日记列表接口（fake）返回后月历才出现
      final l10n =
          AppLocalizations.of(tester.element(find.byType(DiaryPaperSheet)))!;

      expect(find.text(l10n.diary), findsOneWidget);
      // 内容照记忆本「日记」页：顶部月历（纸墨样式），有日记的日子带点。
      expect(find.byType(PaperCalendar), findsOneWidget);
      expect(find.byType(DiaryCalendarFace), findsNothing);
      // 正文仍写在铅笔横线格上（无边框输入框），不是灰色圆角表单。
      expect(find.byType(RuledPaperField), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      // 保存＝右下角签名；没有火漆章，也没有「取消」按钮（点纸外空白收纸）。
      expect(find.byType(SignatureLine), findsOneWidget);
      expect(find.text(l10n.signatureLabel), findsOneWidget);
      expect(find.byType(WaxSealButton), findsNothing);
      expect(find.text(l10n.cancel), findsNothing);
      expect(find.text(l10n.save), findsNothing);
      expect(find.byType(AuroraCard), findsNothing);
    });

    testWidgets('备忘录纸页：标题一行＋铅笔格＋签名落款', (tester) async {
      await tester.pumpWidget(host(const MemoPaperSheet()));
      await tester.pump();
      final l10n =
          AppLocalizations.of(tester.element(find.byType(MemoPaperSheet)))!;

      expect(find.text(l10n.memoTitle), findsOneWidget);
      expect(find.text(l10n.memoTitleHint), findsOneWidget);
      expect(find.byType(RuledPaperField), findsOneWidget);
      expect(find.byType(TextField), findsNWidgets(2));
      expect(find.byType(SignatureLine), findsOneWidget);
      expect(find.byType(WaxSealButton), findsNothing);
      expect(find.text(l10n.cancel), findsNothing);
      expect(find.byType(AuroraCard), findsNothing);
    });
  });

  group('MyMemosScreen', () {
    testWidgets('history is printed on the journal paper', (tester) async {
      await tester.pumpWidget(host(const MyMemosScreen()));
      await tester.pumpAndSettle();

      expect(find.text('shopping list'), findsOneWidget);
      expect(find.textContaining('milk and eggs'), findsOneWidget);
      final l10n = AppLocalizations.of(tester.element(find.byType(MyMemosScreen)))!;
      expect(find.byType(ShelfWorkbook), findsOneWidget);
      expect(find.byTooltip(l10n.newMemo), findsOneWidget);
    });

    testWidgets('can open an existing memo and cancel or confirm deletion', (tester) async {
      api.handle('DELETE', '/api/v1/user/memos/1', (_) {
        api.json('GET', '/api/v1/user/memos', {'memos': []});
        return FakeApiAdapter.body({'ok': true});
      });
      await tester.pumpWidget(host(const MyMemosScreen()));
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(tester.element(find.byType(MyMemosScreen)))!;
      await tester.tap(find.text('shopping list'));
      await tester.pumpAndSettle();
      expect(find.byType(MemoPaperSheet), findsOneWidget);
      expect(find.text('milk and eggs'), findsWidgets);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('shopping list'));
      await tester.pumpAndSettle();
      expect(find.byType(SceneDialog), findsOneWidget);
      expect(tester.widget<Dialog>(find.byType(Dialog)).backgroundColor, ShelfWorkbook.paperColor);
      await tester.tap(find.text(l10n.cancel));
      await tester.pumpAndSettle();
      expect(find.text('shopping list'), findsOneWidget);
      expect(api.requests.where((item) => item.method == 'DELETE'), isEmpty);

      await tester.tap(find.byTooltip(l10n.delete));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.delete));
      await tester.pumpAndSettle();
      expect(find.text(l10n.noMemosHint), findsOneWidget);
      expect(api.requests.where((item) => item.method == 'DELETE'), hasLength(1));
    });

    testWidgets('empty -> EmptyState with noMemosHint', (tester) async {
      api.json('GET', '/api/v1/user/memos', {'memos': []});
      await tester.pumpWidget(host(const MyMemosScreen()));
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(tester.element(find.byType(MyMemosScreen)))!;

      expect(find.text(l10n.noMemosHint), findsOneWidget);
    });
  });
}
