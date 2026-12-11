import 'dart:ui';

Locale catalogLocale(String code) {
  final parts = code.split('-');
  return Locale.fromSubtags(
      languageCode: parts.first,
      scriptCode: parts.length > 1 && parts[1].length == 4 ? parts[1] : null,
      countryCode:
          parts.length > 1 && parts.last.length != 4 ? parts.last : null);
}

String resolveCatalogCode(
    String choice, Locale device, Iterable<String> available) {
  final wanted = choice == 'system' ? device : catalogLocale(choice);
  final tag = wanted.toLanguageTag();
  if (available.contains(tag)) return tag;
  final script = wanted.scriptCode ??
      (wanted.languageCode == 'zh' &&
              ['TW', 'HK', 'MO'].contains(wanted.countryCode)
          ? 'Hant'
          : null);
  final family = '${wanted.languageCode}-$script';
  if (script != null && available.contains(family)) return family;
  return available.contains(wanted.languageCode) ? wanted.languageCode : 'zh';
}
