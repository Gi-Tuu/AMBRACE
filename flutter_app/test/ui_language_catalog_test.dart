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
  const reviewedNames = {
    'ja': '日本語',
    'ko': '한국어',
    'ru': 'Русский',
    'fr': 'Français',
    'de': 'Deutsch',
    'es': 'Español',
  };
  for (final entry in reviewedNames.entries) {
    testWidgets('${entry.key} starts offline without a saved language pack',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final messages = await tester.runAsync(() => bundledMessages(entry.key));
      expect(messages!.length, 3493);
      expect(messages['llmCompatibility'], isNotEmpty);
      expect(bundledLanguages[entry.key], entry.value);
      ServiceL10n.activate('zh', null);
      addTearDown(() => ServiceL10n.activate('zh', null));
      await tester.pumpWidget(UiLanguageHost(
        server: '',
        choice: entry.key,
        builder: (locale, supported, delegates) => MaterialApp(
          locale: locale,
          supportedLocales: supported,
          localizationsDelegates: delegates,
          home: Builder(builder: (context) {
            final l10n = AppLocalizations.of(context)!;
            final options = languageOptions(context, l10n);
            return Column(children: [
              Text(l10n.appSettings),
              Text(options.singleWhere((item) => item.$1 == entry.key).$2),
              Text(l10n.archiveTitle('{b}', 'User content')),
            ]);
          }),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text(messages['appSettings'] as String), findsOneWidget);
      expect(find.text(entry.value), findsOneWidget);
      expect(find.textContaining('User content'), findsOneWidget);
      expect(find.textContaining('{b}'), findsOneWidget);
      expect(ServiceL10n.activeCode, entry.key);
      expect(ServiceL10n.current.strings.appSettings, messages['appSettings']);
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    });

    test('${entry.key} background startup uses the offline system pack',
        () async {
      SharedPreferences.setMockInitialValues({'locale_code': entry.key});
      ServiceL10n.activeCode = null;
      addTearDown(() => ServiceL10n.activate('zh', null));
      expect(await appLang(), entry.key);
      final messages = await bundledMessages(entry.key);
      expect(ServiceL10n.current.strings.appSettings, messages['appSettings']);
    });
  }

  test('reviewed player counts select local singular and plural forms',
      () async {
    final expected = {
      'ja': ['1人', '2人', '5人', '21人'],
      'ko': ['1명', '2명', '5명', '21명'],
      'ru': ['1 игрок', '2 игрока', '5 игроков', '21 игрок'],
      'fr': ['1 joueur', '2 joueurs', '5 joueurs', '21 joueurs'],
      'de': ['1 Person', '2 Personen', '5 Personen', '21 Personen'],
      'es': ['1 jugador', '2 jugadores', '5 jugadores', '21 jugadores'],
    };
    for (final code in reviewedNames.keys) {
      final l = CatalogStrings(
          code, await bundledMessages(code), AppLocalizationsEn());
      expect([
        for (final n in [1, 2, 5, 21]) l.gameHistoryPlayerCount(n)
      ], expected[code]);
      expect(l.ppSummaryHoursMinutes('2', '35'), isNot('235'));
    }
  });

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
