import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_companion/features/home/room_surface.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('texture loading preserves byte views and names regardless of load order', () async {
    final bytes = Uint8List.fromList([99, 1, 2, 3, 88]);
    final paths = <String>[];
    final textures = await loadRoomTextureDataUrls(
      {'window.webp': 'room/window.webp', 'floor.webp': 'shared/floor.webp'},
      loadAsset: (path) async {
        paths.add(path);
        return ByteData.view(bytes.buffer, 1, 3);
      },
    );
    expect(paths, ['room/window.webp', 'shared/floor.webp']);
    expect(textures.keys, ['window.webp', 'floor.webp']);
    for (final value in textures.values) {
      expect(base64Decode(value.split(',').last), [1, 2, 3]);
    }
    final commands = roomTextureCommands('roomTextures', textures);
    expect(commands.single, contains('window.roomTextures'));
    expect(commands.single, contains(jsonEncode(textures)));
  });
}
