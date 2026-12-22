import 'package:flutter/services.dart';

const _sharedScripts = <String, String>{
  'keys': 'assets/room_keys/room_keys.js',
  'hits': 'assets/scene_materials/model_hits.js',
  'finishes': 'assets/scene_materials/finishes.js',
  'lighting': 'assets/scene_materials/window_light.js',
  'audio': 'assets/scene_materials/room_audio.js',
};

Future<Map<String, String>> loadSharedRoomScripts({
  bool includeBedTextiles = false,
}) async {
  final paths = {
    ..._sharedScripts,
    if (includeBedTextiles)
      'bedTextiles': 'assets/scene_materials/bed_textiles.js',
  };
  final values = await Future.wait(paths.values.map(rootBundle.loadString));
  return {
    for (var i = 0; i < paths.length; i++) paths.keys.elementAt(i): values[i],
  };
}

String inlineRoomScripts(String html, Map<String, String?> scripts) {
  for (final entry in scripts.entries) {
    final replacement = entry.value == null
        ? ''
        : '<script>${entry.value}</script>';
    html = html.replaceFirst(entry.key, replacement);
  }
  return html;
}
