import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ai_companion/features/home/room_object_route.dart';
import 'package:ai_companion/features/home/shelf_workbook.dart';
import 'package:ai_companion/features/settings/account_admin_screen.dart';
import 'package:ai_companion/features/agent/agent_runs_screen.dart';
import 'package:ai_companion/features/plugin/extensions_screen.dart';
import 'package:ai_companion/widgets/book_paper.dart';
import 'package:ai_companion/features/settings/account_linking_screen.dart';
import 'package:ai_companion/features/settings/api_config_form_sheet.dart';
import 'package:ai_companion/features/settings/api_config_screen.dart';
import 'package:ai_companion/features/phone/phone_perception_screen.dart';
import 'package:ai_companion/features/settings/backup_screen.dart';
import 'package:ai_companion/features/settings/context_budget_screen.dart';
import 'package:ai_companion/features/settings/dnd_settings_screen.dart';
import 'package:ai_companion/features/settings/notification_whitelist_screen.dart';
import 'package:ai_companion/features/settings/permission_admin_screen.dart';
import 'package:ai_companion/services/api_client.dart';
import 'package:ai_companion/services/dnd_settings.dart';
import 'package:ai_companion/services/phone_perception_service.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:ai_companion/providers/settings_provider.dart';
import 'package:ai_companion/widgets/agreement_scroll_sheet.dart';
import 'package:ai_companion/widgets/system_gear_scroll.dart';

/// 文字贴在 3D 纸面上的两张房间卡片：用户协议卷轴、系统卷布。
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late BuildContext host;

  Future<void> pumpHost(WidgetTester tester, SettingsProvider settings) =>
      tester.pumpWidget(ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            ...AppLocalizations.localizationsDelegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(builder: (context) {
            host = context;
            return const Scaffold(body: SizedBox.expand());
          }),
        ),
      ));

  /// 照 character_list_screen 的打开方式：全屏 face、不套内嵌 Navigator。
  /// 场景一侧按 window_home._placeAgreement 的口径把展开进度换成贴字矩形。
  Future<List<double?>> openAgreement(WidgetTester tester,
      {SettingsProvider? settings, VoidCallback? onDismissed}) async {
    final opens = <double?>[];
    final rect = ValueNotifier<Rect?>(null);
    await pumpHost(tester, settings ?? SettingsProvider());
    final screen = MediaQuery.sizeOf(host);
    showRoomObject(host, paper: true, face: Offset.zero & screen,
        builder: (_) => AgreementScrollSheet(
              scrollScene: (pose) {
                opens.add(pose?.open);
                rect.value = pose == null
                    ? null
                    : Rect.fromCenter(center: pose.center, width: pose.width,
                        height: pose.height * pose.open);
              },
              paperRect: rect,
              onDismiss: () {
                onDismissed?.call();
                Navigator.of(host).pop();
              },
            ));
    await tester.pumpAndSettle();
    return opens;
  }

  TextStyle? styleOf(WidgetTester tester, Finder text) => tester
      .widget<RichText>(find.descendant(of: text, matching: find.byType(RichText)))
      .text
      .style;

  testWidgets('agreement text gets a real text style, not the fallback',
      (tester) async {
    await openAgreement(tester);
    final l10n = AppLocalizations.of(host)!;
    final style = styleOf(tester, find.text(l10n.agreeSection1Body));
    expect(style?.decoration, isNot(TextDecoration.underline));
    expect(style?.debugLabel ?? '', isNot(contains('fallback')));
  });

  testWidgets('tapping outside rolls the agreement up before the card closes',
      (tester) async {
    double? openAtDismiss;
    late List<double?> opens;
    opens = await openAgreement(tester,
        onDismissed: () => openAtDismiss = opens.whereType<double>().last);
    expect(opens.last, 1, reason: 'the paper must finish unrolling: $opens');

    opens.clear();
    await tester.tapAt(const Offset(4, 596));
    // 第一帧只是给卷起动画起表，第二帧才走过 120ms。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byType(AgreementScrollSheet), findsOneWidget,
        reason: 'the card must stay while the paper rolls up');
    expect(opens.whereType<double>().last, inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(find.byType(AgreementScrollSheet), findsNothing);
    expect(openAtDismiss, 0, reason: 'close only after rolling up: $opens');
    expect(opens.last, isNull, reason: 'the scene paper is released');
  });

  testWidgets('system back rolls the agreement up too', (tester) async {
    final opens = await openAgreement(tester);
    opens.clear();
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byType(AgreementScrollSheet), findsOneWidget);
    expect(opens.whereType<double>().last, inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(find.byType(AgreementScrollSheet), findsNothing);
  });

  testWidgets('reduce motion opens and closes the agreement in one step',
      (tester) async {
    final settings = SettingsProvider();
    await settings.setReduceMotion(true);
    final opens = await openAgreement(tester, settings: settings);
    expect(opens.whereType<double>().toSet(), {1.0});
    opens.clear();
    await tester.tapAt(const Offset(4, 596));
    await tester.pump();
    await tester.pump();
    expect(find.byType(AgreementScrollSheet), findsNothing);
    expect(opens.whereType<double>(), isEmpty);
  });

  testWidgets('system gear cloth entries sit on a Material inside the card',
      (tester) async {
    await pumpHost(tester, SettingsProvider());
    showRoomObject(host, paper: true, fullscreen: true,
        builder: (_) => SystemGearScroll(
              scrollScene: (_) {},
              clothRect: ValueNotifier<Rect?>(const Rect.fromLTWH(40, 80, 320, 420)),
              onDismiss: () => Navigator.of(host).pop(),
            ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final l10n = AppLocalizations.of(host)!;
    final style = styleOf(tester, find.text(l10n.apiConfig));
    expect(style?.decoration, isNot(TextDecoration.underline));
    expect(style?.debugLabel ?? '', isNot(contains('fallback')));
  });

  for (final admin in [false, true]) {
    testWidgets('system scroll opens operation sheets at 320px (admin=$admin)',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dio = ApiClient().dio;
      final previousPicker = FilePickerPlatform.instance;
      final picker = _ReviewFilePicker();
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = previousPicker);
      final requests = <RequestOptions>[];
      var budgetTier = 'standard';
      final fixture = InterceptorsWrapper(onRequest: (options, handler) {
        requests.add(options);
        if (options.path == '/api/v1/system/context-budget/tier') {
          budgetTier = (options.data as Map)['tier'] as String;
        }
        final data = switch (options.path) {
          '/api/v1/system/context-budget' => {
            'tier': budgetTier,
            'tier_options': [
              {'key': 'standard', 'budget_tokens': 9000, 'is_current': budgetTier == 'standard'},
              {'key': 'extended', 'budget_tokens': 13000, 'is_current': budgetTier == 'extended'},
            ],
          },
          '/api/v1/system/backup' => {'path': 'fixture.zip', 'size': 4},
          '/api/v1/system/backup/download' => <int>[80, 75, 3, 4],
          '/api/v1/admin/accounts' => {'accounts': <Map<String, dynamic>>[]},
          '/api/v1/account/family' => {'member_count': 1},
          '/api/v1/permissions' => {'global_level': 'allow', 'scopes': {}},
          '/api/v1/llm-configs' => {'items': <Map<String, dynamic>>[]},
          _ => <String, dynamic>{},
        };
        handler.resolve(Response(requestOptions: options, data: data));
      });
      dio.interceptors.add(fixture);
      addTearDown(() => dio.interceptors.remove(fixture));
      final settings = _ReviewSettings(admin);
      await settings.setReduceMotion(admin);
      await pumpHost(tester, settings);
      const cloth = Rect.fromLTWH(16, 90, 288, 520);
      final projection = ValueNotifier<Rect?>(cloth);
      addTearDown(projection.dispose);
      final lengths = <double>[];
      showRoomObject(host, paper: true, fullscreen: true,
          builder: (_) => SystemGearScroll(clothRect: projection,
            scrollScene: (pose) {
              if (pose == null) return;
              lengths.add(pose.length);
              // Match the WebGL projection, including a completely wound sheet.
              final height = pose.length <= .02 ? 0.0 : cloth.height * pose.length;
              projection.value = Rect.fromLTWH(cloth.left, cloth.top, cloth.width, height);
            }, onDismiss: () => Navigator.of(host).pop()));
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(host)!;
      for (final (label, screen) in [
        if (admin) (l10n.accountAdminTitle, AccountAdminScreen)
        else (l10n.accountLinking, AccountLinkingScreen),
        (l10n.permissionManagementTitle, PermissionAdminScreen),
        (l10n.apiConfig, ApiConfigScreen),
        (l10n.backupTitle, BackupScreen),
        (l10n.extensions, ExtensionsScreen),
        (l10n.agentRunsTitle, AgentRunsScreen),
        if (!admin) ...[
          (l10n.contextBudgetTitle, ContextBudgetScreen),
          (l10n.phonePerception, PhonePerceptionScreen),
          (l10n.dnd, DndSettingsScreen),
        ],
      ]) {
        final entry = find.descendant(
          of: find.byType(SystemGearScroll),
          matching: find.text(label),
        );
        final scroll = find.descendant(
          of: find.byType(SystemGearScroll),
          matching: find.byType(Scrollable),
        );
        await tester.scrollUntilVisible(entry, 100, scrollable: scroll);
        await tester.pumpAndSettle();
        lengths.clear();
        await tester.tap(entry.hitTestable());
        await tester.pump();
        if (!admin) {
          await tester.pump(const Duration(milliseconds: 90));
          expect(find.byType(screen), findsNothing);
          await tester.pump(const Duration(milliseconds: 90));
          expect(lengths.last, lessThan(.04));
          await tester.pump(const Duration(milliseconds: 45));
          expect(projection.value!.height, 0);
          await tester.pump(const Duration(milliseconds: 210));
          expect(lengths.last, greaterThan(1));
        }
        await tester.pumpAndSettle();
        if (!admin) expect(lengths.last, closeTo(1, .001));
        final page = find.byType(screen);
        expect(page, findsOneWidget);
        expect(BookPaper.active(tester.element(page)), isTrue);
        expect(tester.getRect(page), cloth);
        expect(find.ancestor(of: page, matching: find.byType(SystemGearScroll)), findsOneWidget);
        expect(find.byType(BackButton), findsOneWidget);
        expect(find.descendant(of: page, matching: find.byType(ShelfWorkbook)),
            findsOneWidget);

        if (screen == AccountAdminScreen) {
          await tester.tap(find.text(l10n.accountLinking));
          await tester.pumpAndSettle();
          expect(find.byType(AccountLinkingScreen), findsOneWidget);
          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
          expect(page, findsOneWidget);
        }
        if (screen == PermissionAdminScreen) {
          final defaults = find.byType(SegmentedButton<String>).first;
          await tester.tap(find.descendant(
            of: defaults,
            matching: find.text(l10n.permLevelForbid),
          ));
          await tester.pumpAndSettle();
          expect(requests.where((r) => r.method == 'PUT' &&
              r.path == '/api/v1/permissions').single.data,
              {'global_level': 'forbid'});
          await tester.tap(find.widgetWithText(Tab, l10n.accountAdminTitle));
          await tester.pumpAndSettle();
          expect(find.byType(AccountAdminScreen), findsOneWidget);
        }
        if (screen == ApiConfigScreen) {
          final newConfig = find.text(l10n.newLlmConfig);
          if (admin) {
            await tester.flingFrom(
                const Offset(150, 530), const Offset(0, -370), 1500);
            await tester.pumpAndSettle();
          }
          await tester.tap(newConfig.hitTestable());
          await tester.pumpAndSettle();
          expect(find.byType(LlmConfigFormSheet), findsOneWidget);
          await tester.tap(find.byIcon(Icons.close));
          await tester.pumpAndSettle();
          expect(find.byType(LlmConfigFormSheet), findsNothing);

          await tester.tap(find.text(l10n.apiTabSpeech));
          await tester.pumpAndSettle();
          expect(find.byType(TabBarView), findsOneWidget);
        }
        if (screen == BackupScreen) {
          expect(find.text(l10n.backupRestoreTitle), findsOneWidget);
          await tester.tap(find.text(l10n.backupExport));
          await tester.pumpAndSettle();
          expect(picker.savedName, 'ambrace-backup-fixture.zip');
          expect(picker.savedBytes, [80, 75, 3, 4]);
        }

        if (screen == ContextBudgetScreen) {
          await tester.tap(find.text(l10n.contextBudgetTierExtended));
          await tester.pumpAndSettle();
          expect(requests.where((r) =>
              r.path == '/api/v1/system/context-budget/tier').single.data,
              {'tier': 'extended'});
          expect(requests.where((r) =>
              r.path == '/api/v1/system/context-budget').length, 2);
        }
        if (screen == PhonePerceptionScreen) {
          await tester.tap(find.widgetWithText(SwitchListTile, l10n.phonePerception));
          await tester.pumpAndSettle();
          expect(await PhonePerceptionService.isEnabled(), isTrue);
          await PhonePerceptionService.setSubEnabled(
              PhonePerceptionService.notificationKey, true);
          // Reopen after granting the notification switch through the test fixture.
          await tester.tapAt(const Offset(2, 350));
          await tester.pumpAndSettle();
          await tester.tap(entry.hitTestable());
          await tester.pumpAndSettle();
          final list = find.descendant(of: page, matching: find.byType(Scrollable));
          final notification = find.text(l10n.ppNotificationTitle);
          await tester.scrollUntilVisible(notification, 140, scrollable: list);
          await tester.pumpAndSettle();
          await tester.tap(notification.hitTestable());
          await tester.pumpAndSettle();
          final whitelist = find.text(l10n.ppWhitelistTitle);
          await tester.scrollUntilVisible(whitelist, 100, scrollable: list);
          await tester.pumpAndSettle();
          await tester.tap(whitelist.hitTestable());
          await tester.pumpAndSettle();
          final whitelistPage = find.byType(NotificationWhitelistScreen);
          expect(find.descendant(of: whitelistPage, matching: find.byType(ShelfWorkbook)),
              findsOneWidget);
          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
          expect(page, findsOneWidget);
        }
        if (screen == DndSettingsScreen) {
          await tester.tap(find.widgetWithText(SwitchListTile, l10n.enableDnd));
          await tester.pumpAndSettle();
          expect((await DndSettings.get())['enabled'], isTrue);
          expect(requests.lastWhere((r) => r.path == '/api/v1/auth/dnd').data,
              containsPair('dnd_enabled', true));
          final start = find.text(l10n.dndStartLabel);
          final list = find.descendant(of: page, matching: find.byType(Scrollable));
          await tester.scrollUntilVisible(start, 120, scrollable: list);
          await tester.pumpAndSettle();
          await tester.tap(start.hitTestable());
          await tester.pumpAndSettle();
          expect(find.byType(TimePickerDialog), findsOneWidget);
          await tester.tap(find.text(MaterialLocalizations.of(host).okButtonLabel));
          await tester.pumpAndSettle();
          expect(find.byType(TimePickerDialog), findsNothing);
        }

        if (screen == ExtensionsScreen) {
          await tester.binding.handlePopRoute();
        } else if (screen == AgentRunsScreen) {
          await tester.tap(find.byType(BackButton));
        } else {
          await tester.tapAt(const Offset(2, 350));
        }
        await tester.pumpAndSettle();
        expect(page, findsNothing);
        expect(entry, findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  }
}

class _ReviewSettings extends SettingsProvider {
  _ReviewSettings(this.isAdmin);

  @override
  final bool isAdmin;
}

class _ReviewFilePicker extends FilePickerPlatform {
  String? savedName;
  Uint8List? savedBytes;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    savedName = fileName;
    savedBytes = bytes;
    return null;
  }
}
