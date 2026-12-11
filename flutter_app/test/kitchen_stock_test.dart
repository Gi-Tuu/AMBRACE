import 'package:ai_companion/features/home/pocket_shopping.dart';
import 'package:ai_companion/features/life/kitchen_stock.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:ai_companion/providers/settings_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('each recipe can be ordered, cooked once and eaten', () async {
    expect(kitchenIngredients.toSet().length, 16);
    expect(kitchenRecipes.length, 24);
    final used = <String>{};
    for (final entry in kitchenRecipes.entries) {
      final recipe = entry.value;
      used.addAll(recipe.needs.keys);
      final stock = KitchenStock('recipe-test-${entry.key}', 1);
      await stock.order(recipe.needs);
      final cooked = await stock.prepare(recipe.station, entry.key);
      expect(cooked[entry.key], 1);
      expect(recipe.needs.keys.every((id) => cooked[id] == 0), isTrue);
      await expectLater(
          stock.prepare(recipe.station, entry.key), throwsStateError);
      await stock.eat(entry.key);
      expect(await stock.read(), isEmpty);
    }
    expect(used, kitchenIngredients.toSet());
  });

  testWidgets('shopping basket delivers exact quantities once', (tester) async {
    final settings = SettingsProvider();
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: settings,
        child: const MaterialApp(
            locale: Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: PocketShopping())));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('+ 番茄'));
    await tester.tap(find.byTooltip('+ 鸡蛋'));
    await tester.tap(find.byTooltip('+ 鸡蛋'));
    await tester.pump();
    await tester.tap(find.text('订购食材 · 3'));
    await tester.pumpAndSettle();
    expect(find.text('食材已送到冰箱'), findsOneWidget);
    expect(
        await KitchenStock.forUser(settings).read(), {'tomato': 1, 'egg': 2});
  });

  test(
      'atomic recipe, wrong station, repeat taps, persistence and account isolation',
      () async {
    final kitchen = KitchenStock('https://home/', 7);
    await kitchen.order({'tomato': 2, 'egg': 2, 'potato': 1, 'mushroom': 2});
    expect(() => kitchen.prepare('micro', 'scramble'), throwsArgumentError);
    final attempts = await Future.wait(List.generate(
        2,
        (_) => kitchen
            .prepare('stove', 'scramble')
            .then((_) => true, onError: (Object _) => false)));
    expect(attempts, [true, false]);
    await kitchen.prepare('stove', 'soup');
    await kitchen.prepare('micro', 'jacket');
    await kitchen.eat('scramble');
    await expectLater(kitchen.eat('scramble'), throwsStateError);
    final restored = await KitchenStock('https://home', 7).read();
    expect(restored['soup'], 1);
    expect(restored['jacket'], 1);
    for (final id in [...kitchenIngredients, 'scramble']) {
      expect(restored[id] ?? 0, 0);
    }
    expect(await KitchenStock('https://home', 8).read(), isEmpty);
    expect(await KitchenStock('https://other', 7).read(), isEmpty);
  });
}
