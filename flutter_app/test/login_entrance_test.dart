import 'package:ai_companion/features/auth/entrance_door.dart';
import 'package:ai_companion/features/auth/login_screen.dart';
import 'package:ai_companion/features/auth/onboarding_screen.dart';
import 'package:ai_companion/features/auth/pair_server_screen.dart';
import 'package:ai_companion/features/auth/register_screen.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:ai_companion/providers/settings_provider.dart';
import 'package:ai_companion/services/api_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const url = 'http://test-server.invalid:8000';
  const locale = Locale('zh');
  final l10n = lookupAppLocalizations(locale);
  late Dio client;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    client = Dio();
    client.interceptors.add(InterceptorsWrapper(
      onRequest: (request, handler) {
        final data = request.path.endsWith('/health')
            ? {'status': 'ok'}
            : {
                'access_token': 'test-token',
                'user_id': 8,
                'nickname': 'Reader'
              };
        handler.resolve(
            Response(requestOptions: request, data: data, statusCode: 200));
      },
    ));
  });

  tearDown(() {
    ApiClient().clearAuth();
    client.close(force: true);
  });

  Widget app({
    Locale language = locale,
    ThemeMode themeMode = ThemeMode.light,
    double textScale = 1,
    bool disableAnimations = false,
  }) =>
      ChangeNotifierProvider(
        create: (_) => SettingsProvider(),
        child: MaterialApp(
          locale: language,
          theme: ThemeData.light(),
          darkTheme: ThemeData.dark(),
          themeMode: themeMode,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              disableAnimations: disableAnimations,
            ),
            child: child!,
          ),
          home: LoginScreen(client: client),
          routes: {
            '/home': (_) => const Scaffold(body: Text('Home destination')),
          },
        ),
      );

  void size(WidgetTester tester, Size viewport) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = viewport;
    addTearDown(tester.view.reset);
  }

  testWidgets('first launch shows the facade and opens the setup wizard',
      (tester) async {
    size(tester, const Size(320, 640));
    await tester.pumpWidget(app(textScale: 1.3));
    await tester.pumpAndSettle();

    final scene = find.byType(EntranceDoor);
    final setup = find.text(l10n.entranceSetup);
    expect(scene, findsOneWidget);
    expect(
        tester.getBottomLeft(scene).dy, lessThan(tester.getTopLeft(setup).dy));
    await tester.ensureVisible(setup);
    await tester.pump();
    await tester.tap(setup);
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<OnboardingScreen>(find.byType(OnboardingScreen))
            .fromEntrance,
        isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('entrance door mailbox hit area triggers callback', (tester) async {
    // 门外信箱（2026-11-29）：找回密码的信件入口。纯 EntranceDoor 单测，不依赖服务器。
    var tapped = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 350,
            height: 269,
            child: EntranceDoor(
              opening: const AlwaysStoppedAnimation(0),
              onMailbox: () => tapped++,
              mailboxLabel: '信箱',
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final mailbox = find.descendant(
      of: find.byType(EntranceDoor),
      matching: find.bySemanticsLabel('信箱'),
    );
    expect(mailbox, findsOneWidget);
    await tester.tap(mailbox, warnIfMissed: false);
    await tester.pump();
    expect(tapped, 1);

    // closeUp（进门特写）不显示信箱热区
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: EntranceDoor(
          opening: const AlwaysStoppedAnimation(0),
          closeUp: true,
          onMailbox: () => tapped++,
          mailboxLabel: '信箱',
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(EntranceDoor),
        matching: find.bySemanticsLabel('信箱'),
      ),
      findsNothing,
    );
    expect(tapped, 1);
  });

  testWidgets(
      'wide dark entrance keeps the door beside the form and carries the server to pairing',
      (tester) async {
    size(tester, const Size(1180, 820));
    const english = Locale('en');
    final text = lookupAppLocalizations(english);
    await tester.pumpWidget(app(language: english, themeMode: ThemeMode.dark));
    await tester.pumpAndSettle();
    final server = find.widgetWithText(TextField, text.serverAddress);
    expect(tester.getTopRight(find.byType(EntranceDoor)).dx,
        lessThan(tester.getTopLeft(server).dx));
    await tester.enterText(server, url);
    await tester.tap(find.text(text.serverIdentityEntryPair));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<PairServerScreen>(find.byType(PairServerScreen))
            .initialServerUrl,
        url);
    expect(tester.takeException(), isNull);
  });

  testWidgets('registration returns to the door before opening the home',
      (tester) async {
    size(tester, const Size(320, 640));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, l10n.serverAddress), url);
    final registerLink = find.text(l10n.noAccountRegister);
    await tester.ensureVisible(registerLink);
    await tester.pump();
    await tester.tap(registerLink);
    await tester.pumpAndSettle();
    expect(find.byType(RegisterScreen), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, l10n.username), 'reader');
    await tester.enterText(find.widgetWithText(TextField, l10n.password), 'test-password');
    await tester.tap(find.widgetWithText(FilledButton, l10n.register));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text(l10n.loginEntering), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('Home destination'), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
  });

  testWidgets('a stored session reaches home without the door close-up',
      (tester) async {
    SharedPreferences.setMockInitialValues({'server_url': url, 'user_id': 8});
    FlutterSecureStorage.setMockInitialValues({'auth_token': 'test-token'});
    await tester.pumpWidget(app());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text(l10n.loginEntering), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('Home destination'), findsOneWidget);
  });

  for (final reduced in [false, true]) {
    testWidgets(
        'a verified login opens the home with reduced motion = $reduced',
        (tester) async {
      size(tester, const Size(320, 640));
      await tester.pumpWidget(app(disableAnimations: reduced));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(TextField, l10n.serverAddress), url);
      await tester.enterText(
          find.widgetWithText(TextField, l10n.username), 'reader');
      await tester.enterText(
          find.widgetWithText(TextField, l10n.password), 'test-password');
      final enter = find.widgetWithText(FilledButton, l10n.login);
      await tester.ensureVisible(enter);
      await tester.pump();
      await tester.tap(enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pump(const Duration(milliseconds: 80));
      if (reduced) {
        expect(find.text(l10n.loginEntering), findsNothing);
      } else {
        expect(find.text(l10n.loginEntering), findsOneWidget);
        final door = tester.widget<EntranceDoor>(find.byType(EntranceDoor));
        expect(door.closeUp, isTrue);
        expect(door.opening.value, inExclusiveRange(0.0, 1.0));
        expect(find.text('Home destination'), findsNothing);
      }
      await tester.pumpAndSettle();
      expect(find.text('Home destination'), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
