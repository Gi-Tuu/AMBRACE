import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:ai_companion/features/life/life_room_3d_view.dart';
import 'package:ai_companion/utils/base64_chunks.dart';

void main() {
  test('GLB chunks reconstruct the original bytes within the command budget',
      () {
    final source = Uint8List.fromList([
      for (var i = 0; i < 200000; i++) (i * 31 + 7) & 0xff,
    ]);
    final chunks = encodeBase64Chunks(source).toList();

    expect(chunks.length, greaterThan(1));
    expect(chunks.where((chunk) => chunk.done), hasLength(1));
    expect(chunks.last.done, isTrue);
    expect(
        chunks.take(chunks.length - 1).every((chunk) => !chunk.done), isTrue);
    expect(chunks.every((chunk) => chunk.encoded.length <= 64 * 1024), isTrue);

    final rebuilt = base64Decode(chunks.map((chunk) => chunk.encoded).join());
    expect(rebuilt, orderedEquals(source));
  });

  test('empty GLB produces no JavaScript command chunks', () {
    expect(encodeBase64Chunks(Uint8List(0)), isEmpty);
  });

  test('different pets keep every model while transfers run in pairs', () {
    final assets = <String>{
      for (final species in ['cat', 'dog', 'rabbit']) ...[
        species,
        '$species-body',
      ],
    };
    final batches = batchPetAssets(assets).toList();

    expect(batches, hasLength(3));
    expect(batches.every((batch) => batch.length <= 2), isTrue);
    expect(batches.expand((batch) => batch), orderedEquals(assets));
  });
}
