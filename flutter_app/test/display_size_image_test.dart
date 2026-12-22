import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ai_companion/widgets/display_size_image.dart';
import 'package:ai_companion/services/api_client.dart';

Future<ImageInfo> resolveImage(ImageProvider provider) {
  final result = Completer<ImageInfo>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late ImageStreamListener listener;
  listener = ImageStreamListener((info, _) {
    stream.removeListener(listener);
    result.complete(info);
  }, onError: (Object error, StackTrace? stack) {
    stream.removeListener(listener);
    result.completeError(error, stack);
  });
  stream.addListener(listener);
  return result.future;
}

Future<Uint8List> fixture(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()..color = const Color(0xff14508c));
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('cover decoding preserves crop resolution and small originals',
      (tester) async {
    await tester.runAsync(() async {
      for (final dimensions in [
        (2048, 2048, 120, 120),
        (2400, 600, 480, 120),
        (600, 2400, 120, 480),
        (60, 30, 60, 30),
      ]) {
        final (width, height, expectedWidth, expectedHeight) = dimensions;
        final info = await resolveImage(DisplaySizeImage(
            MemoryImage(await fixture(width, height)),
            width: 120,
            height: 120));
        expect((info.image.width, info.image.height),
            (expectedWidth, expectedHeight));
        expect(info.image.width / info.image.height, width / height);
        info.dispose();
      }
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    });
  });

  testWidgets('same source at different display sizes has distinct cache keys',
      (tester) async {
    await tester.runAsync(() async {
      final source = MemoryImage(await fixture(600, 600));
      final small = DisplaySizeImage(source, width: 60, height: 60);
      final large = DisplaySizeImage(source, width: 120, height: 120);
      expect(await small.obtainKey(ImageConfiguration.empty),
          isNot(await large.obtainKey(ImageConfiguration.empty)));
      final smallInfo = await resolveImage(small);
      final largeInfo = await resolveImage(large);
      expect(smallInfo.image.width, 60);
      expect(largeInfo.image.width, 120);
      smallInfo.dispose();
      largeInfo.dispose();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    });
  });

  testWidgets('contain decoding fits both bounds without wasting pixels',
      (tester) async {
    await tester.runAsync(() async {
      for (final dimensions in [
        (2400, 600, 260, 65),
        (600, 2400, 45, 180),
        (60, 30, 60, 30),
      ]) {
        final (width, height, expectedWidth, expectedHeight) = dimensions;
        final info = await resolveImage(DisplaySizeImage(
          MemoryImage(await fixture(width, height)),
          width: 260,
          height: 180,
          fit: BoxFit.contain,
        ));
        expect((info.image.width, info.image.height),
            (expectedWidth, expectedHeight));
        info.dispose();
      }
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    });
  });

  testWidgets(
      'cover and contain of the same bytes do not share a decoded entry',
      (tester) async {
    await tester.runAsync(() async {
      final bytes = await fixture(2400, 600);
      final original = Uint8List.fromList(bytes);
      final source = MemoryImage(bytes);
      final cover = DisplaySizeImage(source, width: 260, height: 180);
      final contain = DisplaySizeImage(source,
          width: 260, height: 180, fit: BoxFit.contain);
      expect(await cover.obtainKey(ImageConfiguration.empty),
          isNot(await contain.obtainKey(ImageConfiguration.empty)));
      final cropped = await resolveImage(cover);
      final fitted = await resolveImage(contain);
      expect((cropped.image.width, cropped.image.height), (720, 180));
      expect((fitted.image.width, fitted.image.height), (260, 65));
      expect(bytes, orderedEquals(original),
          reason: 'Upload bytes stay unchanged');
      final baseline = await resolveImage(source);
      final before = (await baseline.image.toByteData())!.lengthInBytes;
      final after = (await fitted.image.toByteData())!.lengthInBytes;
      expect(before, 5760000);
      expect(after, 67600);
      debugPrint('contain RGBA bytes: $before -> $after');
      cropped.dispose();
      fitted.dispose();
      baseline.dispose();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    });
  });

  testWidgets(
      'rectangular memory preview forwards bounds, DPR and loading builder',
      (tester) async {
    final bytes = Uint8List.fromList([0]);
    var loadingCalls = 0;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      return displayImage(MemoryImage(bytes),
          context: context,
          displayWidth: 260,
          displayHeight: 180,
          fit: BoxFit.contain,
          loadingBuilder: (_, child, progress) {
            loadingCalls++;
            return child;
          },
          errorBuilder: (_, __, ___) => const SizedBox());
    })));
    final image = tester.widget<Image>(find.byType(Image));
    final provider = image.image as DisplaySizeImage;
    expect((provider.width, provider.height, provider.fit),
        (780, 540, BoxFit.contain));
    expect(identical((provider.imageProvider as MemoryImage).bytes, bytes),
        isTrue);
    expect(loadingCalls, greaterThan(0));
    await tester.pump();
  });

  testWidgets('decoded RGBA memory comparison uses identical original bytes',
      (tester) async {
    await tester.runAsync(() async {
      final source = MemoryImage(await fixture(2048, 2048));
      final baseline = await resolveImage(source);
      final resized =
          await resolveImage(DisplaySizeImage(source, width: 120, height: 120));
      final before = (await baseline.image.toByteData())!.lengthInBytes;
      final after = (await resized.image.toByteData())!.lengthInBytes;
      expect(before, 2048 * 2048 * 4);
      expect(after, 120 * 120 * 4);
      // Records decoded storage only, not process peak memory or GPU use.
      debugPrint('decoded RGBA bytes: $before -> $after');
      baseline.dispose();
      resized.dispose();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    });
  });

  testWidgets('local photo decoding leaves the file used for upload intact',
      (tester) async {
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('display-photo-');
      try {
        final bytes = await fixture(2400, 600);
        final file = await File('${dir.path}/photo.png').writeAsBytes(bytes);
        final preview = await resolveImage(
            DisplaySizeImage(FileImage(file), width: 160, height: 160));
        expect((preview.image.width, preview.image.height), (640, 160));
        expect(await file.readAsBytes(), orderedEquals(bytes));
        preview.dispose();
      } finally {
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
        await dir.delete(recursive: true);
      }
    });
  });

  testWidgets('session changes clear decoded image cache entries',
      (tester) async {
    await tester.runAsync(() async {
      final bytes = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');
      final provider = MemoryImage(bytes);
      final info = await resolveImage(provider);
      final key = await provider.obtainKey(ImageConfiguration.empty);
      expect(PaintingBinding.instance.imageCache.containsKey(key), isTrue);

      final api = ApiClient();
      api.configure(baseUrl: 'http://cache-test-a.invalid', token: 'token-a');
      api.configure(baseUrl: 'http://cache-test-a.invalid', token: 'token-b');
      expect(PaintingBinding.instance.imageCache.containsKey(key), isFalse);

      info.dispose();
      api.clearAuth();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    });
  });

  testWidgets('network authorization headers and fallback are preserved',
      (tester) async {
    const headers = {'Authorization': 'Bearer synthetic-test-token'};
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      return displayNetworkImage('https://example.invalid/image.png',
          context: context,
          displaySize: 36,
          width: 36,
          height: 36,
          headers: headers,
          errorBuilder: (_, __, ___) => const Text('fallback'));
    })));
    final image = tester.widget<Image>(find.byType(Image));
    final provider = image.image as DisplaySizeImage;
    expect((provider.imageProvider as NetworkImage).headers, headers);
    await tester.pump();
    expect(find.text('fallback'), findsOneWidget);
  });
}
