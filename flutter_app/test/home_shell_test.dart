import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ai_companion/providers/pets_provider.dart';
import 'package:ai_companion/providers/settings_provider.dart';
import 'package:ai_companion/features/home/home_screen.dart';
import 'package:ai_companion/features/home/character_list_screen.dart';
import 'package:ai_companion/features/social/moments_screen.dart';
import 'package:ai_companion/widgets/home_drawer.dart';

/// Home shell tests: immersive navigation and drawer behavior.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget l10nApp({
    required Widget home,
    Map<String, WidgetBuilder> routes = const {},
  }) => MaterialApp(
        locale: const Locale('zh'),
        routes: routes,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          ...AppLocalizations.localizationsDelegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      );

  /// Full home shell with the minimal provider set.
  Widget shell() => MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => SettingsProvider()),
          ChangeNotifierProvider(create: (_) => PetsProvider()),
        ],
        child: l10nApp(home: const HomeScreen()),
      );

  group('HomeScreen shell', () {
    testWidgets('immersive room: swiping does not open legacy moments',
        (tester) async {
      await tester.pumpWidget(shell());
      await tester.pump(); // first frame + post-frame side effects
      await tester.pump(const Duration(milliseconds: 50));

      expect(tester.widget<Scaffold>(find.byType(Scaffold).first).bottomNavigationBar,
          isNull);
      expect(find.byType(PageView), findsNothing);
      await tester.flingFrom(const Offset(380, 380), const Offset(-300, 0), 1200);
      await tester.pumpAndSettle();
      expect(find.byType(MomentsScreen), findsNothing);

      // Dispose HomeScreen so its polling timers are cancelled.
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Home drawer', () {
    testWidgets('drawer animation keeps the room subtree stable', (tester) async {
      await tester.pumpWidget(shell());
      await tester.pumpAndSettle();
      AppDrawerController.open();
      await tester.pump();

      var roomBuilds = 0;
      final previous = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        previous?.call(element, builtOnce);
        if (element.widget is CharacterListScreen) roomBuilds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = previous);
      final room = find.byType(CharacterListScreen);
      final before = tester.getRect(room);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 24));
      }
      expect(tester.getRect(room).width, lessThan(before.width));
      expect(roomBuilds, 0);
      debugOnRebuildDirtyWidget = previous;
      AppDrawerController.close();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    });

    // ListView 懒加载并回收屏外条目：先双向滚到可见再断言。
    Future<void> reveal(WidgetTester tester, Finder finder) async {
      for (final step in [const Offset(0, -140), const Offset(0, 140)]) {
        for (var i = 0; i < 8; i++) {
          if (finder.evaluate().isNotEmpty) return;
          await tester.drag(find.byType(Scrollable).first, step);
          await tester.pump();
        }
      }
    }

    testWidgets('room settings sections show their own entries and keep the panel on return',
        (tester) async {
      final l10n = lookupAppLocalizations(const Locale('zh'));
      final settings = SettingsProvider();
      addTearDown(settings.dispose);
      var closeCount = 0;
      Widget section(String title) => ChangeNotifierProvider.value(
        value: settings,
        child: l10nApp(
          routes: {
            '/pair-server': (_) => const Scaffold(body: Text('Pair route')),
          },
          home: Scaffold(
            body: HomeDrawer(
              settings: settings,
              section: title,
              onClose: () => closeCount++,
            ),
          ),
        ),
      );

      await tester.pumpWidget(section(l10n.groupExperience));
      await reveal(tester, find.text(l10n.reduceMotionLabel));
      expect(find.text(l10n.reduceMotionLabel), findsOneWidget);
      await reveal(tester, find.text(l10n.language));
      expect(find.text(l10n.language), findsOneWidget);
      expect(find.text(l10n.dnd), findsNothing);
      expect(find.text(l10n.appearanceTitle), findsNothing);
      expect(find.text(l10n.apiConfig), findsNothing);

      await tester.pumpWidget(section(l10n.groupSystem));
      await reveal(tester, find.text(l10n.apiConfig));
      expect(find.text(l10n.apiConfig), findsOneWidget);
      await reveal(tester, find.text(l10n.extensions));
      expect(find.text(l10n.extensions), findsOneWidget);
      await reveal(tester, find.text(l10n.permissionManagementTitle));
      expect(find.text(l10n.permissionManagementTitle), findsOneWidget);
      await reveal(tester, find.text(l10n.dnd));
      expect(find.text(l10n.dnd), findsOneWidget);
      expect(find.text(l10n.updateAnnouncement), findsNothing);

      await tester.pumpWidget(section(l10n.groupAbout));
      await reveal(tester, find.text(l10n.updateAnnouncement));
      expect(find.text(l10n.updateAnnouncement), findsOneWidget);
      await reveal(tester, find.text(l10n.supportAuthor));
      expect(find.text(l10n.supportAuthor), findsOneWidget);

      // 连接组属于覆盖层抽屉（section == null），不走分块设置页。
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: settings,
        child: l10nApp(
          routes: {
            '/pair-server': (_) => const Scaffold(body: Text('Pair route')),
          },
          home: Scaffold(
            body: HomeDrawer(
              settings: settings,
              section: null,
              onClose: () => closeCount++,
            ),
          ),
        ),
      ));
      await tester.tap(find.text(l10n.groupConnection));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.serverIdentityEntryPair));
      await tester.pumpAndSettle();
      final pair = find.text('Pair route');
      expect(pair, findsOneWidget);
      Navigator.of(tester.element(pair)).pop();
      await tester.pumpAndSettle();
      expect(find.text(l10n.serverIdentityEntryPair), findsOneWidget);
      // 覆盖层跳全应用流程前会先关抽屉；分块设置页内跳转不触发 onClose。
      expect(closeCount, 1);
    });
    testWidgets('swiping from the home edge still opens the drawer', (tester) async {
      await tester.pumpWidget(shell());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.timedDragFrom(const Offset(12, 300), const Offset(460, 0),
          const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(AppDrawerController.isOpen.value, isTrue);
      AppDrawerController.close();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('opens and closes via AppDrawerController', (tester) async {
      await tester.pumpWidget(shell());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(AppDrawerController.isOpen.value, isFalse);

      AppDrawerController.open();
      await tester.pump(const Duration(milliseconds: 400));
      expect(AppDrawerController.isOpen.value, isTrue);
      expect(find.byType(HomeDrawer), findsOneWidget);
      expect(find.byKey(const Key('homeDrawerOverlay')), findsOneWidget);

      // Tap the scrim to close.
      await tester.tapAt(const Offset(700, 300));
      await tester.pump(const Duration(milliseconds: 400));
      expect(AppDrawerController.isOpen.value, isFalse);

      AppDrawerController.close();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('drawer width is 76% of screen', (tester) async {
      await tester.pumpWidget(shell());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      AppDrawerController.open();
      await tester.pump(const Duration(milliseconds: 400));

      final drawerFinder = find.byType(HomeDrawer);
      expect(drawerFinder, findsOneWidget);
      final size = tester.getSize(drawerFinder);
      final screenWidth =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      expect(size.width, closeTo(screenWidth * 0.76, 1.0));

      AppDrawerController.close();
      await tester.pumpWidget(const SizedBox());
    });
  });
}
