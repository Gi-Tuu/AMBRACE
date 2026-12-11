import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../providers/settings_provider.dart';
import '../life/kitchen_stock.dart';
import 'pocket_phone_system.dart';

class PocketShopping extends StatefulWidget {
  const PocketShopping({super.key});

  @override
  State<PocketShopping> createState() => _PocketShoppingState();
}

class _PocketShoppingState extends State<PocketShopping> {
  final basket = <String, int>{};
  Map<String, int> stock = {};
  bool busy = true;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data =
          await KitchenStock.forUser(context.read<SettingsProvider>()).read();
      if (mounted) {
        setState(() {
          stock = data;
          failed = false;
          busy = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          failed = true;
          busy = false;
        });
      }
    }
  }

  Future<void> _order() async {
    if (busy || basket.isEmpty) return;
    final l = AppLocalizations.of(context)!;
    setState(() => busy = true);
    try {
      final data = await KitchenStock.forUser(context.read<SettingsProvider>())
          .order(basket);
      if (!mounted) return;
      setState(() {
        stock = data;
        basket.clear();
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l.kitchenDelivered)));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l.opFailedRetry)));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final labels = kitchenLabels(l10n);
    final total = basket.values.fold(0, (a, b) => a + b);
    return Scaffold(
      appBar: pocketAppBar(l10n.kitchenShopping, PocketApp.shopping),
      bottomNavigationBar: failed
          ? null
          : SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: FilledButton.icon(
                onPressed: busy || total == 0 ? null : _order,
                icon: const Icon(Icons.shopping_basket_outlined),
                label: Text('${l10n.kitchenBasket} · $total'),
              ),
            ),
      body: failed
          ? Center(child: TextButton(onPressed: _load, child: Text(l10n.retry)))
          : GridView.extent(maxCrossAxisExtent: 255, mainAxisExtent: 132,
              mainAxisSpacing: 8, crossAxisSpacing: 8, padding: const EdgeInsets.all(10), children: [
              for (final id in kitchenIngredients)
                Padding(
                    padding: EdgeInsets.zero,
                    child: Material(
                        color: PocketPhoneSystem.panel,
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                            padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Expanded(
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                    Text(labels[id]!,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600)),
                                    Text(
                                        '${l10n.kitchenPantry} · ${stock[id] ?? 0}',
                                        style: const TextStyle(
                                            color: PocketPhoneSystem.muted,
                                            fontSize: 12)),
                                  ])),
                              FittedBox(fit: BoxFit.scaleDown, child: Row(children: [
                              IconButton(
                                  tooltip: '− ${labels[id]}',
                                  icon: const Icon(Icons.remove),
                                  onPressed: busy || !basket.containsKey(id)
                                      ? null
                                      : () => setState(() {
                                            if (basket[id] == 1) {
                                              basket.remove(id);
                                            } else {
                                              basket[id] = basket[id]! - 1;
                                            }
                                          })),
                              Text('${basket[id] ?? 0}'),
                              IconButton(
                                  tooltip: '+ ${labels[id]}',
                                  icon: const Icon(Icons.add),
                                  onPressed: busy || basket[id] == 99
                                      ? null
                                      : () => setState(() =>
                                          basket[id] = (basket[id] ?? 0) + 1)),
                            ])),
                            ])))),
            ]),
    );
  }
}
