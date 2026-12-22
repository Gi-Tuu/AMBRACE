import 'dart:convert';
import 'dart:typed_data';

typedef Base64Chunk = ({String encoded, bool done});

/// Encodes bytes in bounded Base64 chunks without creating one full encoded copy.
/// Non-final raw chunks are divisible by three, so their encoded values can be
/// sent independently and the receiver can decode each chunk immediately.
Iterable<Base64Chunk> encodeBase64Chunks(
  Uint8List bytes, {
  int encodedChunkSize = 64 * 1024,
}) sync* {
  if (bytes.isEmpty) return;
  final rawChunkSize = (encodedChunkSize ~/ 4) * 3;
  if (rawChunkSize < 3) {
    throw ArgumentError.value(encodedChunkSize, 'encodedChunkSize',
        'must allow at least one complete Base64 quantum');
  }
  for (var start = 0; start < bytes.length; start += rawChunkSize) {
    final end = (start + rawChunkSize < bytes.length)
        ? start + rawChunkSize
        : bytes.length;
    yield (
      encoded: base64Encode(bytes.sublist(start, end)),
      done: end == bytes.length,
    );
  }
}
