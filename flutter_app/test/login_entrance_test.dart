import 'support/porch_platform.dart';
import 'package:ai_companion/features/auth/entrance_door.dart';
import 'package:ai_companion/features/auth/login_screen.dart';
import 'package:ai_companion/features/auth/onboarding_screen.dart';
import 'package:ai_companion/features/auth/pair_server_screen.dart';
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
  late List<RequestOptions> requests;

  setUp(() {
    installPorchPlatform();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    requests = [];
    client = Dio();
    client.interceptors.add(InterceptorsWrapper(
      onRequest: (request, handler) {
        requests.add(request);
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

  Future<void> openLedger(WidgetTester tester, AppLocalizations text) async {
    expect(find.byType(TextField), findsNothing);
    sendPorchMessage('ledger');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, text.username), findsOneWidget);
  }

  testWidgets('first launch shows the facade and opens the setup wizard',
      (tester) async {
    size(tester, const Size(320, 640));
    await tester.pumpWidget(app(textScale: 1.3));
    await tester.pumpAndSettle();

    await openLedger(tester, l10n);
    final address = find.widgetWithText(TextField, l10n.serverAddress);
    await tester.enterText(address, url);
    final setup = find.text(l10n.entranceSetup);
    await tester.ensureVisible(setup);
    await tester.pump();
    await tester.tap(setup);
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<OnboardingScreen>(find.byType(OnboardingScreen))
            .fromEntrance,
        isTrue);
    final door = find.byType(EntranceDoor);
    expect(tester.widget<EntranceDoor>(door).page, LedgerPage.setup);
    expect(ModalRoute.of(tester.element(door))!.isCurrent, isTrue);
    expect(find.byType(Scaffold), findsOneWidget);
    expect(tester.widget<TextField>(address).controller!.text, url);
    await tester.enterText(address, 'http://other.invalid');
    final pair = find.text(l10n.serverIdentityEntryPair);
    await tester.ensureVisible(pair);
    await tester.tap(pair);
    await tester.pumpAndSettle();
    expect(tester.widget<EntranceDoor>(door).page, LedgerPage.pairing);
    expect(tester.widget<TextField>(address).controller!.text, 'http://other.invalid');
    await tester.tap(find.text(l10n.back));
    await tester.pumpAndSettle();
    expect(tester.widget<EntranceDoor>(door).page, LedgerPage.setup);
    expect(tester.widget<TextField>(address).controller!.text, 'http://other.invalid');
    await tester.tap(find.text(l10n.back));
    await tester.pumpAndSettle();
    expect(tester.widget<EntranceDoor>(door).page, LedgerPage.login);
    expect(tester.widget<TextField>(address).controller!.text, url);
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaving the ledger hides its fields and keeps the draft on the page', (tester) async {
    size(tester, const Size(390, 844));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await openLedger(tester, l10n);
    final username = find.widgetWithText(TextField, l10n.username);
    await tester.enterText(username, 'reader');
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await openLedger(tester, l10n);
    expect(tester.widget<TextField>(username).controller!.text, 'reader');
  });

  testWidgets('entrance door mailbox hit area triggers callback', (tester) async {
    // 门外信箱（2026-11-29）：找回密码的信件入口。纯 EntranceDoor 单测，不依赖服务器。
    var tapped = 0;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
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

    sendPorchMessage('mail');
    await tester.pump();
    expect(tapped, 1);

    // closeUp（进门特写）不显示信箱热区
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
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
    sendPorchMessage('mail');
    expect(tapped, 1);
  });

  testWidgets(
      'wide dark entrance carries the server from the ledger to pairing',
      (tester) async {
    size(tester, const Size(1180, 820));
    const english = Locale('en');
    final text = lookupAppLocalizations(english);
    await tester.pumpWidget(app(language: english, themeMode: ThemeMode.dark));
    await tester.pumpAndSettle();
    await openLedger(tester, text);
    final server = find.widgetWithText(TextField, text.serverAddress);
    await tester.ensureVisible(server);
    await tester.enterText(server, url);
    await tester.ensureVisible(find.text(text.serverIdentityEntryPair));
    await tester.tap(find.text(text.serverIdentityEntryPair));
    await tester.pumpAndSettle();
    expect(find.byType(PairServerScreen), findsNothing);
    expect(tester.widget<EntranceDoor>(find.byType(EntranceDoor)).page, LedgerPage.pairing);
    expect(tester.widget<TextField>(server).controller!.text, url);
    final pair = find.widgetWithText(FilledButton, text.serverIdentityPair);
    await tester.ensureVisible(pair);
    await tester.tap(pair);
    await tester.pumpAndSettle();
    expect(find.text(text.serverIdentityCodeInvalid), findsOneWidget);
    await tester.ensureVisible(find.text(text.back));
    await tester.tap(find.text(text.back));
    await tester.pumpAndSettle();
    expect(tester.widget<EntranceDoor>(find.byType(EntranceDoor)).page, LedgerPage.login);
    expect(tester.widget<TextField>(server).controller!.text, url);
    expect(tester.takeException(), isNull);
  });

  testWidgets('registration on the next ledger page opens the same door',
      (tester) async {
    var rejectFirst = true;
    client.interceptors.insert(0, InterceptorsWrapper(onRequest: (request, handler) {
      if (rejectFirst && request.path.endsWith('/auth/register')) {
        rejectFirst = false;
        handler.reject(DioException.badResponse(
          statusCode: 409, requestOptions: request,
          response: Response(requestOptions: request, statusCode: 409,
            data: {'detail': 'Username already exists'}),
        ));
      } else {
        handler.next(request);
      }
    }));
    size(tester, const Size(320, 640));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await openLedger(tester, l10n);
    await tester.enterText(find.widgetWithText(TextField, l10n.serverAddress), url);
    final registerLink = find.text(l10n.noAccountRegister);
    await tester.ensureVisible(registerLink);
    await tester.pump();
    await tester.tap(registerLink);
    await tester.pumpAndSettle();
    expect(tester.widget<EntranceDoor>(find.byType(EntranceDoor)).page, LedgerPage.registration);
    expect(ModalRoute.of(tester.element(find.byType(EntranceDoor)))!.isCurrent, isTrue);
    expect(find.widgetWithText(TextField, l10n.nicknameOptional), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, l10n.username), 'reader');
    await tester.enterText(find.widgetWithText(TextField, l10n.password), 'test-password');
    await tester.tap(find.widgetWithText(FilledButton, l10n.register));
    await tester.pumpAndSettle();
    expect(find.text('Username already exists'), findsOneWidget);
    expect(tester.widget<EntranceDoor>(find.byType(EntranceDoor)).page, LedgerPage.registration);
    expect(tester.widget<TextField>(find.widgetWithText(TextField, l10n.username)).controller!.text, 'reader');
    await tester.enterText(find.widgetWithText(TextField, l10n.username), 'reader-2');
    await tester.ensureVisible(find.widgetWithText(FilledButton, l10n.register));
    await tester.tap(find.widgetWithText(FilledButton, l10n.register));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pump(const Duration(milliseconds: 80));
    final registration = requests.singleWhere((r) => r.path.endsWith('/auth/register'));
    expect(registration.data, {'username': 'reader-2', 'password': 'test-password', 'nickname': 'reader-2'});
    expect(find.text(l10n.loginEntering), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('Home destination'), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
  });

  testWidgets('turning back keeps the login and registration drafts separate', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await openLedger(tester, l10n);
    final username = find.widgetWithText(TextField, l10n.username);
    await tester.enterText(username, 'existing');
    Future<void> turn(String text) async {
      final link = find.widgetWithText(TextButton, text);
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();
    }
    await turn(l10n.noAccountRegister);
    expect(tester.widget<TextField>(username).controller!.text, isEmpty);
    await tester.enterText(username, 'new-reader');
    await turn(l10n.login);
    expect(tester.widget<TextField>(username).controller!.text, 'existing');
    await turn(l10n.noAccountRegister);
    expect(tester.widget<TextField>(username).controller!.text, 'new-reader');
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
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
      await openLedger(tester, l10n);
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
