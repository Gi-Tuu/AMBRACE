import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/catalog_locale.dart';
import '../l10n/bundled_catalog.dart';
import 'service_l10n.dart';

String? _cachedServiceKey;
bool _loadedInBackground = false;

/// Foreground services share the visible UI locale. Background isolates read
/// the selected server's saved pack without contacting it or loading a model.
Future<String> appLang() async {
  if (!_loadedInBackground && ServiceL10n.activeCode != null) {
    return ServiceL10n.activeCode!;
  }
  final device = PlatformDispatcher.instance.locale;
  var choice = 'system';
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    choice = prefs.getString('locale_code') ?? 'system';
    final server =
        (kIsWeb ? Uri.base.origin : prefs.getString('server_url') ?? '')
            .replaceFirst(RegExp(r'/+$'), '');
    final prefix = 'ui-catalog.v1.$server/';
    final stored = jsonDecode(prefs.getString('${prefix}index') ?? '[]');
    final index = stored is List ? stored : const [];
    final codes = [
      ...bundledLanguages.keys,
      for (final item in index.whereType<Map>())
        if (item['code'] is String) item['code'] as String
    ];
    final wanted = resolveCatalogCode(choice, device, codes);
    final version = index
        .whereType<Map>()
        .where((e) => e['code'] == wanted)
        .firstOrNull?['version'];
    final stamp = '$prefix$wanted/$version';
    if (_cachedServiceKey != stamp || ServiceL10n.activeCode != wanted) {
      final raw = prefs.getString('$prefix$wanted');
      final pack = raw == null ? null : jsonDecode(raw);
      final cached =
          pack is Map && pack['code'] == wanted ? pack['messages'] : null;
      final code =
          cached is Map<String, dynamic> || bundledLanguages.containsKey(wanted)
              ? wanted
              : resolveCatalogCode(choice, device, bundledLanguages.keys);
      ServiceL10n.activate(
          code,
          cached is Map<String, dynamic>
              ? await withBundledDefaults(code, cached)
              : await bundledMessages(code));
      _cachedServiceKey = stamp;
      _loadedInBackground = true;
    }
    return ServiceL10n.activeCode ?? 'zh';
  } on Exception {
    final code = resolveCatalogCode(choice, device, bundledLanguages.keys);
    ServiceL10n.activate(code, await bundledMessages(code));
    _loadedInBackground = true;
    return code;
  }
}
