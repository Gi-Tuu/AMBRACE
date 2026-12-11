import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'bundled_languages.g.dart';

export 'bundled_languages.g.dart';

final _loaded = <String, Map<String, dynamic>>{};

Future<Map<String, dynamic>> bundledMessages(String code) {
  if (!bundledLanguages.containsKey(code)) {
    throw ArgumentError.value(code, 'code');
  }
  final ready = _loaded[code];
  if (ready != null) return SynchronousFuture(ready);
  return _readPack(code);
}

Future<Map<String, dynamic>> _readPack(String code) async {
  final raw = await rootBundle.loadString('assets/ui_catalogs/$code.json');
  return _loaded[code] =
      (jsonDecode(raw) as Map)['messages'] as Map<String, dynamic>;
}

Future<Map<String, dynamic>> withBundledDefaults(
    String code, Map<String, dynamic> messages) async {
  if (!bundledLanguages.containsKey(code)) return messages;
  return {...await bundledMessages(code), ...messages};
}
