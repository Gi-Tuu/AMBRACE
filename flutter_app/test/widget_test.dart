import 'package:ai_companion/features/auth/login_screen.dart';
import 'package:ai_companion/l10n/bundled_catalog.dart';
import 'package:ai_companion/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('离线冷启动从内置词包进入门廊登录页', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.runAsync(() => Future.wait([
      bundledMessages('en'),
      bundledMessages('zh'),
    ]));
    await tester.pumpWidget(const AICompanionApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).title, 'AMBRACE');
    expect(find.byType(LoginScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
