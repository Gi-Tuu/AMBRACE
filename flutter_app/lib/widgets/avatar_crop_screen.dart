import '../features/home/shelf_workbook.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:crop_your_image/crop_your_image.dart';
import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';

/// 头像裁剪页：圆形裁剪区域，可拖动/双指缩放，确定后返回裁剪结果 bytes。
/// 用法：Navigator.push 携带 AvatarCropScreen(imageBytes: bytes)，返回 Uint8List；
/// 取消返回 null。
class AvatarCropScreen extends StatefulWidget {
  final Uint8List imageBytes;

  const AvatarCropScreen({super.key, required this.imageBytes});

  @override
  State<AvatarCropScreen> createState() => _AvatarCropScreenState();
}

class _AvatarCropScreenState extends State<AvatarCropScreen> {
  final _controller = CropController();
  bool _cropping = false;
  bool _ready = false;
  Timer? _timeout;

  void _confirm() {
    final l10n = AppLocalizations.of(context)!;
    if (_cropping) return;
    if (!_ready) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.cropLoadingImage)),
      );
      return;
    }
    setState(() => _cropping = true);
    // 兜底：裁剪回调 15 秒内未返回则恢复按钮，避免永久卡在「处理中…」
    _timeout = Timer(const Duration(seconds: 15), () {
      if (!mounted) return;
      setState(() => _cropping = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.cropTimeoutRetry)),
      );
    });
    _controller.crop();
  }

  @override
  void dispose() {
    _timeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ShelfWorkbook(
      title: l10n.cropTitle,
      showBack: false,
      actions: [
        TextButton(
          onPressed: _cropping ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        TextButton(
          onPressed: _cropping ? null : _confirm,
          child: Text(_cropping ? l10n.cropProcessing : l10n.furnitureConfirm),
        ),
      ],
      body: Column(
        children: [
          Expanded(
            child: Crop(
              image: widget.imageBytes,
              controller: _controller,
              onStatusChanged: (status) {
                if (status == CropStatus.ready && mounted) {
                  setState(() => _ready = true);
                }
              },
              onCropped: (result) {
                _timeout?.cancel();
                if (!mounted) return;
                if (result is CropSuccess) {
                  Navigator.of(context).pop(result.croppedImage);
                } else {
                  setState(() => _cropping = false);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(l10n.cropFailedRetry)),
                  );
                }
              },
              aspectRatio: 1,
              withCircleUi: true,
              interactive: true,
              baseColor: ShelfWorkbook.paperColor,
              maskColor: const Color(0xaa49392e),
              radius: 6,
              progressIndicator: const CircularProgressIndicator(),
              cornerDotBuilder: (size, alignment) => Container(
                width: size,
                height: size,
                decoration: const BoxDecoration(
                    color: Colors.white, shape: BoxShape.circle),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Text(
              l10n.cropDragHint,
              textAlign: TextAlign.center,
              style:
                  const TextStyle(color: ShelfWorkbook.paperInk, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
