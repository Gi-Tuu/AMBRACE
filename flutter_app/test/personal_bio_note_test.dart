import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ai_companion/features/home/identity_card_screen.dart';
import 'package:ai_companion/services/api_client.dart';

import 'fake_api_adapter.dart';

/// 镜前「个人描述」＝贴在镜框左下角的一张手撕便签：
/// 没有输入框轮廓，铅笔字写在横线格上；写完按一下图钉保存并收起。
void main() {
  late FakeApiAdapter api;
  Map<String, dynamic>? putBody;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    putBody = null;
    api = FakeApiAdapter();
    ApiClient().dio.httpClientAdapter = api;
    ApiClient().configure(baseUrl: 'http://127.0.0.1:9', token: 'test-token');
    api.json('GET', '/api/v1/auth/profile', {'bio': '欢迎来到窗边书桌。'});
    api.handle('PUT', '/api/v1/auth/profile', (options) {
      putBody = Map<String, dynamic>.from(options.data as Map);
      return FakeApiAdapter.body({'ok': true});
    });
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
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const Scaffold(
                      body: Center(
                        child: SizedBox(
                          width: 200,
                          height: 240,
                          child: PersonalBioScreen(),
                        ),
                      ),
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

  testWidgets('便签显示已有描述，没有系统输入框轮廓与保存按钮', (tester) async {
    await tester.pumpWidget(app());
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byType(PersonalBioScreen), findsOneWidget);
    expect(find.text('欢迎来到窗边书桌。'), findsOneWidget);
    // 旧版是系统输入框 + 棕色胶囊「保存」，现在都没有。
    expect(find.byType(OutlineInputBorder), findsNothing);
    expect(find.text('保存'), findsNothing);
    expect(find.byKey(const Key('bio-pin')), findsOneWidget);
  });

  testWidgets('改写后按图钉保存（去掉首尾空格）并收起', (tester) async {
    await tester.pumpWidget(app());
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '  新的描述  ');
    await tester.tap(find.byKey(const Key('bio-pin')));
    await tester.pumpAndSettle();

    expect(putBody?['bio'], '新的描述');
    expect(find.byType(PersonalBioScreen), findsNothing);
  });
}
