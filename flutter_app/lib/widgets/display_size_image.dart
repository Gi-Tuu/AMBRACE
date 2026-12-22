import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

typedef DisplaySizeImageKey = ({
  Object source,
  int width,
  int height,
  BoxFit fit
});

/// Decodes enough pixels for the requested crop/contain box without upscaling.
/// The source provider still owns fetching, headers and animation frames.
class DisplaySizeImage extends ImageProvider<DisplaySizeImageKey> {
  const DisplaySizeImage(
    this.imageProvider, {
    required this.width,
    required this.height,
    this.fit = BoxFit.cover,
  })  : assert(width > 0),
        assert(height > 0),
        assert(fit == BoxFit.cover ||
            fit == BoxFit.contain ||
            fit == BoxFit.scaleDown);

  final ImageProvider<Object> imageProvider;
  final int width;
  final int height;
  final BoxFit fit;

  @override
  Future<DisplaySizeImageKey> obtainKey(ImageConfiguration configuration) {
    // Keep synchronous cache hits synchronous, as the source provider does.
    return imageProvider.obtainKey(configuration).then(
          (source) => (source: source, width: width, height: height, fit: fit),
        );
  }

  @override
  ImageStreamCompleter loadImage(
    DisplaySizeImageKey key,
    ImageDecoderCallback decode,
  ) {
    final completer = imageProvider.loadImage(key.source, (
      ui.ImmutableBuffer buffer, {
      ui.TargetImageSizeCallback? getTargetSize,
    }) {
      assert(getTargetSize == null);
      return decode(buffer, getTargetSize: (sourceWidth, sourceHeight) {
        final scale = math.min(
          1.0,
          (key.fit == BoxFit.contain || key.fit == BoxFit.scaleDown)
              ? math.min(key.width / sourceWidth, key.height / sourceHeight)
              : math.max(key.width / sourceWidth, key.height / sourceHeight),
        );
        return ui.TargetImageSize(
          width: math.min(sourceWidth, (sourceWidth * scale).ceil()),
          height: math.min(sourceHeight, (sourceHeight * scale).ceil()),
        );
      });
    });
    completer.addEphemeralErrorListener((error, stack) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
    });
    return completer;
  }
}

/// Display bounds are logical pixels; width/height still control layout only.
Image displayImage(
  ImageProvider<Object> provider, {
  required BuildContext context,
  double? displaySize,
  double? displayWidth,
  double? displayHeight,
  double? width,
  double? height,
  BoxFit fit = BoxFit.cover,
  ImageErrorWidgetBuilder? errorBuilder,
  ImageLoadingBuilder? loadingBuilder,
  bool gaplessPlayback = false,
}) {
  assert(displaySize != null || displayWidth != null || displayHeight != null);
  final logicalWidth = displayWidth ?? displaySize ?? displayHeight!;
  final logicalHeight = displayHeight ?? displaySize ?? displayWidth!;
  final dpr = MediaQuery.devicePixelRatioOf(context);
  return Image(
    image: DisplaySizeImage(
      provider,
      width: math.max(1, (logicalWidth * dpr).ceil()),
      height: math.max(1, (logicalHeight * dpr).ceil()),
      fit: fit,
    ),
    width: width,
    height: height,
    fit: fit,
    errorBuilder: errorBuilder,
    loadingBuilder: loadingBuilder,
    gaplessPlayback: gaplessPlayback,
  );
}

Image displayNetworkImage(
  String url, {
  required BuildContext context,
  double? displaySize,
  double? displayWidth,
  double? displayHeight,
  double? width,
  double? height,
  BoxFit fit = BoxFit.cover,
  Map<String, String>? headers,
  ImageErrorWidgetBuilder? errorBuilder,
  ImageLoadingBuilder? loadingBuilder,
  bool gaplessPlayback = false,
}) {
  return displayImage(
    NetworkImage(url, headers: headers),
    context: context,
    displaySize: displaySize,
    displayWidth: displayWidth,
    displayHeight: displayHeight,
    width: width,
    height: height,
    fit: fit,
    errorBuilder: errorBuilder,
    loadingBuilder: loadingBuilder,
    gaplessPlayback: gaplessPlayback,
  );
}
