import 'package:intl/intl.dart';

final _parameter = RegExp(r'\{(\w+)\}');

String? formatCatalog(
    dynamic message, Map<String, Object> args, String locale) {
  if (message is Map && args['count'] is num) {
    final n = args['count'] as num;
    final forms = message;
    final exact = n.isFinite && n == n.truncateToDouble()
        ? n.toInt().toString()
        : n.toString();
    message = forms['=$exact'] ??
        Intl.pluralLogic<String>(n,
            locale: locale,
            zero: forms['zero'],
            one: forms['one'],
            two: forms['two'],
            few: forms['few'],
            many: forms['many'],
            other: forms['other']);
  }
  if (message is! String) return null;
  return message.replaceAllMapped(
      _parameter, (m) => args[m[1]]?.toString() ?? m[0]!);
}
