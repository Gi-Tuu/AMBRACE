import 'dart:convert';

import 'package:flutter/services.dart';

export 'room_surface_native.dart'
    if (dart.library.js_interop) 'room_surface_web.dart';

Future<Map<String, String>> loadRoomTextureDataUrls(
  Map<String, String> assetPaths, {
  Future<ByteData> Function(String path)? loadAsset,
}) async {
  final load = loadAsset ?? rootBundle.load;
  final entries = await Future.wait([
    for (final entry in assetPaths.entries)
      () async {
        final bytes = await load(entry.value);
        final data = bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
        return MapEntry(entry.key, 'data:image/webp;base64,${base64Encode(data)}');
      }(),
  ]);
  return Map.fromEntries(entries);
}

List<String> roomTextureCommands(String name, Map<String, String> textures) {
  final commands = <String>[];
  final batch = <String, String>{};
  var size = 0;
  void flush() {
    commands.add('void Object.assign(window.$name || (window.$name = {}), ${jsonEncode(batch)});');
    batch.clear();
    size = 0;
  }

  for (final entry in textures.entries) {
    if (batch.isNotEmpty && size + entry.value.length > 192 * 1024) flush();
    batch[entry.key] = entry.value;
    size += entry.value.length;
  }
  if (batch.isNotEmpty) flush();
  return commands;
}
