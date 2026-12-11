import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_localizations.dart';
import 'catalog_strings.dart';
import 'bundled_catalog.dart';
import 'catalog_locale.dart';
import '../utils/service_l10n.dart';

dynamic _cachedJson(String? raw) {
  if (raw == null) return null;
  try {
    return jsonDecode(raw);
  } on FormatException {
    return null;
  }
}

const _defaults = bundledLanguages;

class _Names extends InheritedWidget {
  const _Names(this.names, {required super.child});
  final Map<String, String> names;
  @override
  bool updateShouldNotify(_Names old) => !mapEquals(names, old.names);
}

List<(String, String)> languageOptions(
    BuildContext context, AppLocalizations l) {
  final names =
      context.dependOnInheritedWidgetOfExactType<_Names>()?.names ?? _defaults;
  return [
    ('system', l.followSystem),
    for (final e in names.entries)
      (
        e.key,
        e.key == 'zh'
            ? l.simplifiedChinese
            : e.key == 'en'
                ? l.english
                : e.value
      )
  ];
}

class _PackDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _PackDelegate(this.code, this.messages);
  final String code;
  final Map<String, dynamic>? messages;
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<AppLocalizations> load(Locale locale) {
    final fallback = lookupAppLocalizations(
        Locale(locale.languageCode == 'zh' ? 'zh' : 'en'));
    final values = messages;
    return SynchronousFuture(
        values == null ? fallback : CatalogStrings(code, values, fallback));
  }

  @override
  bool shouldReload(_PackDelegate old) =>
      code != old.code || !identical(messages, old.messages);
}

typedef CatalogAppBuilder = Widget Function(Locale locale,
    List<Locale> supported, List<LocalizationsDelegate<dynamic>> delegates);

class UiLanguageHost extends StatefulWidget {
  const UiLanguageHost(
      {super.key,
      required this.server,
      required this.choice,
      required this.builder});
  final String server, choice;
  final CatalogAppBuilder builder;
  @override
  State<UiLanguageHost> createState() => _UiLanguageHostState();
}

class _UiLanguageHostState extends State<UiLanguageHost>
    with WidgetsBindingObserver {
  final client = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 8)));
  Map<String, String> names = _defaults;
  String code = 'zh', revision = '';
  Map<String, dynamic>? messages;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reset();
    _load();
  }

  void _reset() {
    names = _defaults;
    code = _wanted(names);
    revision = '';
    messages = null;
  }

  @override
  void didUpdateWidget(UiLanguageHost old) {
    super.didUpdateWidget(old);
    if (old.server != widget.server) _reset();
    if (old.server != widget.server || old.choice != widget.choice) _load();
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (widget.choice == 'system') _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    client.close(force: true);
    super.dispose();
  }

  String _wanted(Map<String, String> options) => resolveCatalogCode(
      widget.choice,
      WidgetsBinding.instance.platformDispatcher.locale,
      options.keys);

  Future<void> _load() async {
    final ticket = ++generation;
    bool current() => mounted && ticket == generation;
    final server = widget.server.replaceFirst(RegExp(r'/+$'), '');
    final prefix = 'ui-catalog.v1.$server/';
    if (server.isEmpty) {
      final pick = _wanted(_defaults);
      final local = await bundledMessages(pick);
      if (!current()) return;
      setState(() {
        names = _defaults;
        code = pick;
        revision = '';
        messages = local;
        ServiceL10n.activate(pick, local);
      });
      return;
    }
    final base = '$server/api/v1/system/languages';
    try {
      final prefs = await SharedPreferences.getInstance();
      Future<void> apply(List index, {required bool online}) async {
        if (!current()) return;
        final options = {..._defaults};
        final versions = <String, String>{};
        for (final item in index.whereType<Map>()) {
          final id = item['code'],
              name = item['name'],
              version = item['version'];
          if (id is! String ||
              name is! String ||
              version is! String ||
              !RegExp(r'^[a-z]{2,3}(-[A-Z][a-z]{3})?(-[A-Z]{2}|-[0-9]{3})?$')
                  .hasMatch(id)) {
            continue;
          }
          if (!GlobalMaterialLocalizations.delegate
              .isSupported(catalogLocale(id))) {
            continue;
          }
          options[id] = name;
          versions[id] = version;
        }
        final wanted = _wanted(options);
        void publish(
            String locale, String version, Map<String, dynamic>? pack) {
          if (!current() ||
              (messages != null &&
                  code == locale &&
                  revision == version &&
                  mapEquals(names, options))) {
            return;
          }
          setState(() {
            names = options;
            code = locale;
            revision = version;
            messages = pack;
            ServiceL10n.activate(code, pack);
          });
        }

        final cacheKey = '$prefix$wanted';
        if (code != wanted || messages == null) {
          final raw = prefs.getString(cacheKey);
          final cached = _cachedJson(raw);
          if (cached is Map &&
              cached['code'] == wanted &&
              cached['version'] is String &&
              cached['messages'] is Map<String, dynamic>) {
            publish(wanted, cached['version'],
                await withBundledDefaults(wanted, cached['messages']));
          } else if (_defaults.containsKey(wanted)) {
            publish(wanted, '', await bundledMessages(wanted));
          } else {
            if (messages != null) {
              publish(code, revision, messages);
            } else {
              final local = _wanted(_defaults);
              publish(local, '', await bundledMessages(local));
            }
          }
        } else {
          publish(code, revision, messages);
        }
        if (!online ||
            versions[wanted] == null ||
            (code == wanted && revision == versions[wanted])) {
          return;
        }
        final data = jsonDecode((await client.get<String>('$base/$wanted',
                options: Options(responseType: ResponseType.plain)))
            .data!);
        if (!current() ||
            data is! Map ||
            data['code'] != wanted ||
            data['version'] != versions[wanted] ||
            data['messages'] is! Map<String, dynamic>) {
          return;
        }
        final complete = await withBundledDefaults(wanted, data['messages']);
        if (!current()) return;
        publish(wanted, data['version'], complete);
        await prefs.setString(cacheKey, jsonEncode(data));
      }

      final cachedIndex = _cachedJson(prefs.getString('${prefix}index'));
      await apply(cachedIndex is List ? cachedIndex : [], online: false);
      if (!current()) return;
      final index = jsonDecode((await client.get<String>(base,
              options: Options(responseType: ResponseType.plain)))
          .data!);
      if (!current() || index is! List) return;
      await prefs.setString('${prefix}index', jsonEncode(index));
      await apply(index, online: true);
    } on Exception {
      if (current() && messages == null) {
        final pick = _wanted(_defaults);
        final pack = await bundledMessages(pick);
        if (!current()) return;
        setState(() {
          code = pick;
          messages = pack;
          ServiceL10n.activate(code, pack);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => messages == null
      ? const SizedBox.shrink()
      : _Names(names,
          child: widget.builder(
              catalogLocale(code), names.keys.map(catalogLocale).toList(), [
            _PackDelegate(code, messages),
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate
          ]));
}
