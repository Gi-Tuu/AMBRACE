import 'package:ai_companion/services/shizuku_service.dart';
import 'package:ai_companion/utils/service_l10n.dart';
import 'package:ai_companion/features/game/cartridge_tv.dart';
import 'package:ai_companion/l10n/catalog_locale.dart';
import 'package:ai_companion/l10n/catalog_strings.dart';
import 'package:ai_companion/l10n/app_localizations_en.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ai_companion/utils/app_lang.dart';
import 'package:ai_companion/l10n/ui_language_host.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:ai_companion/l10n/bundled_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('first offline launch loads the shipped Traditional Chinese pack',
      (tester) async {
    await tester.runAsync(() => bundledMessages('zh-Hant'));
    ServiceL10n.activate('zh', null);
    await tester.pumpWidget(UiLanguageHost(
      server: '',
      choice: 'zh-Hant',
      builder: (locale, supported, delegates) => MaterialApp(
        locale: locale,
        supportedLocales: supported,
        localizationsDelegates: delegates,
        home: Builder(
            builder: (context) =>
                Text(AppLocalizations.of(context)!.appSettings)),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('設置'), findsOneWidget);
    expect(ServiceL10n.activeCode, 'zh-Hant');
    expect(ServiceL10n.current.strings.appSettings, '設置');
    addTearDown(() => ServiceL10n.activate('zh', null));
  });

  test('background notification isolate can start without a cached pack',
      () async {
    SharedPreferences.setMockInitialValues({'locale_code': 'zh-Hant'});
    ServiceL10n.activeCode = null;
    expect(await appLang(), 'zh-Hant');
    expect(ServiceL10n.current.strings.appSettings, '設置');
    addTearDown(() => ServiceL10n.activate('zh', null));
  });

  test('typed getters read server text and insert user values once', () {
    final l = CatalogStrings(
        'en',
        {
          'appName': 'Test House',
          'archiveTitle': '{b} / {a}',
          'gameHistoryPlayerCount': {
            '=1': 'Solo: {count}',
            'other': 'Group: {count}'
          },
        },
        AppLocalizationsEn());
    expect(l.appName, 'Test House');
    expect(l.archiveTitle('{b}', '林间'), '林间 / {b}');
    expect(l.gameHistoryPlayerCount(1), 'Solo: 1');
    expect(l.gameHistoryPlayerCount(3), 'Group: 3');
    expect(l.kitchenMilk, AppLocalizationsEn().kitchenMilk);
  });

  test(
      'room, game and phone labels follow the active pack without translating data',
      () {
    ServiceL10n.activate('fr', {
      'sepSemicolon': ' • ',
      'snapshotScreenOff': 'Écran éteint',
      'snapshotDndOff': 'Notifications actives',
      'snapshotForeground': 'Application {value}',
      'snapshotSummary': 'Téléphone | {value}',
      'gameFilterWerewolf': 'Loup-garou',
      'gameRoleSeer': 'Voyante',
      'service.aiFriend': 'Ami IA',
    });
    addTearDown(() => ServiceL10n.activate('zh', null));
    final l = ServiceL10n.current.strings;
    expect(ShizukuService.formatSnapshot({'foregroundApp': '日记{value}'}, l),
        'Téléphone | Écran éteint • Application 日记{value} • Notifications actives');
    expect(gameDisplayName('werewolf', l), 'Loup-garou');
    expect(gameRoleLabel('seer', l), 'Voyante');
    expect(gameDisplayName('custom', l, fallback: '用户作品'), '用户作品');
    expect(ServiceL10n.current.aiFriend, 'Ami IA');
  });

  test('system matches published script before the base language', () {
    const langs = ['zh', 'en', 'zh-Hant', 'ja'];
    expect(resolveCatalogCode('system', const Locale('zh', 'HK'), langs),
        'zh-Hant');
    expect(resolveCatalogCode('system', const Locale('ja', 'JP'), langs), 'ja');
    expect(resolveCatalogCode('system', const Locale('de'), langs), 'zh');
    expect(catalogLocale('zh-Hant').toLanguageTag(), 'zh-Hant');
  });
}
