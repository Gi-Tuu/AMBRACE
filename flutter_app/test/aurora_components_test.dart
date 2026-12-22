import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ai_companion/theme/app_theme.dart';
import 'package:ai_companion/theme/app_theme_colors.dart';
import 'package:ai_companion/theme/aurora_tokens.dart';
import 'package:ai_companion/providers/settings_provider.dart';
import 'package:ai_companion/widgets/aurora_card.dart';
import 'package:ai_companion/widgets/glass_bar.dart';

void main() {
  test('theme mode keeps system, light and dark choices', () {
    expect(AppTheme.modeFromIndex(0), ThemeMode.system);
    expect(AppTheme.modeFromIndex(1), ThemeMode.light);
    expect(AppTheme.modeFromIndex(2), ThemeMode.dark);
  });

  test('light and dark themes retain their brightness and chat colors', () {
    final light = AppTheme.build(brightness: Brightness.light);
    final dark = AppTheme.build(brightness: Brightness.dark);
    expect(light.brightness, Brightness.light);
    expect(dark.brightness, Brightness.dark);
    expect(light.extension<AppThemeColors>()?.bubbleUser, Colors.blue);
    expect(dark.extension<AppThemeColors>()?.bubbleUser, Colors.blue);
  });

  testWidgets('shared motion preferences default off and react to settings', (tester) async {
    Widget content() => Builder(builder: (context) => Text(
        '${maybeReduceBlur(context)}/${maybeReduceMotion(context)}'));
    await tester.pumpWidget(MaterialApp(home: content()));
    expect(find.text('false/false'), findsOneWidget);

    SharedPreferences.setMockInitialValues({});
    final settings = SettingsProvider();
    addTearDown(settings.dispose);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: settings, child: MaterialApp(home: content()),
    ));
    await settings.setReduceBlur(true);
    await tester.pump();
    expect(find.text('true/false'), findsOneWidget);
    await settings.setReduceMotion(true);
    await tester.pump();
    expect(find.text('true/true'), findsOneWidget);
  });

  testWidgets('AuroraCard uses the active theme surface', (tester) async {
    final theme = AppTheme.build(brightness: Brightness.light);
    await tester.pumpWidget(MaterialApp(
      theme: theme,
      home: const Scaffold(body: AuroraCard(child: Text('card'))),
    ));
    expect(find.text('card'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('GlassBar renders without a backdrop filter', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: GlassBar(child: Text('bar'))),
    ));
    expect(find.text('bar'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
  });
}
