import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_localizations.dart';
import '../../providers/settings_provider.dart';

const kitchenIngredients = [
  'tomato',
  'egg',
  'potato',
  'mushroom',
  'carrot',
  'broccoli',
  'corn',
  'pumpkin',
  'shrimp',
  'tofu',
  'rice',
  'noodles',
  'cheese',
  'milk',
  'bread',
  'apple',
];
const kitchenRecipes = {
  'scramble': (station: 'stove', needs: {'tomato': 1, 'egg': 2}),
  'soup': (station: 'stove', needs: {'tomato': 1, 'mushroom': 2}),
  'jacket': (station: 'micro', needs: {'potato': 1}),
  'friedRice': (station: 'stove', needs: {'rice': 1, 'shrimp': 2, 'egg': 1}),
  'risotto': (station: 'stove', needs: {'rice': 1, 'mushroom': 2, 'milk': 1}),
  'pumpkinRice': (station: 'stove', needs: {'pumpkin': 1, 'rice': 1}),
  'tomatoNoodles': (
    station: 'stove',
    needs: {'tomato': 1, 'egg': 1, 'noodles': 1}
  ),
  'shrimpNoodles': (
    station: 'stove',
    needs: {'shrimp': 2, 'carrot': 1, 'noodles': 1}
  ),
  'mushroomNoodles': (station: 'stove', needs: {'mushroom': 2, 'noodles': 1}),
  'broccoliShrimp': (station: 'stove', needs: {'broccoli': 1, 'shrimp': 2}),
  'braisedTofu': (station: 'stove', needs: {'tomato': 1, 'tofu': 1}),
  'cornEgg': (station: 'stove', needs: {'egg': 2, 'corn': 1}),
  'pumpkinSoup': (station: 'stove', needs: {'pumpkin': 1, 'milk': 1}),
  'chowder': (station: 'stove', needs: {'corn': 1, 'potato': 1, 'milk': 1}),
  'tofuSoup': (station: 'stove', needs: {'shrimp': 2, 'tofu': 1}),
  'frenchToast': (station: 'stove', needs: {'bread': 1, 'egg': 1, 'milk': 1}),
  'rosti': (station: 'stove', needs: {'potato': 1, 'carrot': 1}),
  'cheesePotato': (
    station: 'micro',
    needs: {'potato': 1, 'cheese': 1, 'milk': 1}
  ),
  'cheeseToast': (
    station: 'micro',
    needs: {'bread': 1, 'cheese': 1, 'tomato': 1}
  ),
  'cheeseBroccoli': (station: 'micro', needs: {'cheese': 1, 'broccoli': 1}),
  'custard': (station: 'micro', needs: {'milk': 1, 'egg': 1}),
  'bakedApple': (station: 'micro', needs: {'apple': 1, 'bread': 1}),
  'butteredCorn': (station: 'micro', needs: {'corn': 1, 'cheese': 1}),
  'pumpkinMilk': (station: 'micro', needs: {'pumpkin': 1, 'milk': 1}),
};

Map<String, String> kitchenLabels(AppLocalizations l) => {
      'carrot': l.kitchenCarrot,
      'broccoli': l.kitchenBroccoli,
      'corn': l.kitchenCorn,
      'pumpkin': l.kitchenPumpkin,
      'shrimp': l.kitchenShrimp,
      'tofu': l.kitchenTofu,
      'rice': l.kitchenRice,
      'noodles': l.kitchenNoodles,
      'cheese': l.kitchenCheese,
      'milk': l.kitchenMilk,
      'bread': l.kitchenBread,
      'apple': l.kitchenApple,
      'friedRice': l.kitchenFriedRice,
      'risotto': l.kitchenRisotto,
      'pumpkinRice': l.kitchenPumpkinRice,
      'tomatoNoodles': l.kitchenTomatoNoodles,
      'shrimpNoodles': l.kitchenShrimpNoodles,
      'mushroomNoodles': l.kitchenMushroomNoodles,
      'broccoliShrimp': l.kitchenBroccoliShrimp,
      'braisedTofu': l.kitchenBraisedTofu,
      'cornEgg': l.kitchenCornEgg,
      'pumpkinSoup': l.kitchenPumpkinSoup,
      'chowder': l.kitchenChowder,
      'tofuSoup': l.kitchenTofuSoup,
      'frenchToast': l.kitchenFrenchToast,
      'rosti': l.kitchenRosti,
      'cheesePotato': l.kitchenCheesePotato,
      'cheeseToast': l.kitchenCheeseToast,
      'cheeseBroccoli': l.kitchenCheeseBroccoli,
      'custard': l.kitchenCustard,
      'bakedApple': l.kitchenBakedApple,
      'butteredCorn': l.kitchenButteredCorn,
      'pumpkinMilk': l.kitchenPumpkinMilk,
      'previous': l.kitchenPrevious,
      'inspect': l.kitchenInspect,
      'tomato': l.kitchenTomato,
      'egg': l.kitchenEgg,
      'potato': l.kitchenPotato,
      'mushroom': l.kitchenMushroom,
      'scramble': l.kitchenScramble,
      'soup': l.kitchenSoup,
      'jacket': l.kitchenJacket,
      'shopping': l.kitchenShopping,
      'basket': l.kitchenBasket,
      'delivered': l.kitchenDelivered,
      'cook': l.kitchenCook,
      'eat': l.kitchenEat,
      'next': l.kitchenNext,
      'recipe': l.kitchenRecipe,
      'empty': l.kitchenEmpty,
      'missing': l.kitchenMissing,
      'served': l.kitchenServed,
      'noDish': l.kitchenNoDish,
      'pantry': l.kitchenPantry,
      'menu': l.kitchenMenu,
      'busy': l.kitchenBusy,
    };

class KitchenStock {
  KitchenStock(String server, int user)
      : _key = 'kitchen.v1.${server.replaceFirst(RegExp(r'/+$'), '')}.$user';

  factory KitchenStock.forUser(SettingsProvider settings) =>
      KitchenStock(settings.serverUrl, settings.userId);

  final String _key;
  static Future<void>? _queue;

  Future<Map<String, int>> read() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return {};
    final data = jsonDecode(raw) as Map<String, dynamic>;
    return {
      for (final key in [...kitchenIngredients, ...kitchenRecipes.keys])
        if (data[key] is int && data[key] > 0) key: data[key] as int
    };
  }

  Future<Map<String, int>> _change(Map<String, int> delta) {
    final commit = (_queue ?? Future<void>.value()).then((_) async {
      final stock = await read();
      for (final entry in delta.entries) {
        final next = (stock[entry.key] ?? 0) + entry.value;
        if (next < 0) throw StateError('insufficient stock');
        stock[entry.key] = next;
      }
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_key, jsonEncode(stock))) {
        throw StateError('stock write failed');
      }
      return stock;
    });
    final tail = commit.then<void>((_) {}, onError: (Object _) {});
    _queue = tail;
    tail.whenComplete(() {
      if (identical(_queue, tail)) _queue = null;
    });
    return commit;
  }

  Future<Map<String, int>> order(Map<String, int> basket) {
    if (basket.isEmpty ||
        basket.entries.any((e) =>
            !kitchenIngredients.contains(e.key) ||
            e.value < 1 ||
            e.value > 99)) {
      throw ArgumentError('invalid basket');
    }
    return _change(Map.of(basket));
  }

  Future<Map<String, int>> prepare(String station, String dish) {
    final recipe = kitchenRecipes[dish];
    if (recipe == null || recipe.station != station) {
      throw ArgumentError('invalid recipe');
    }
    return _change(
        {for (final e in recipe.needs.entries) e.key: -e.value, dish: 1});
  }

  Future<Map<String, int>> eat(String dish) {
    if (!kitchenRecipes.containsKey(dish)) throw ArgumentError('invalid dish');
    return _change({dish: -1});
  }
}
