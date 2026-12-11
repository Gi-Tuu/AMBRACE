import 'dart:convert';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';

/// Global Flutter coordinates for the cassette in the room's foreground.
typedef LetterCassettePose = ({Offset center, double width, double lift});
typedef LetterCassetteScene = ValueChanged<LetterCassettePose?>;

/// 系统卷轴位置与卷动量；roll=0 布放下，roll=1 布卷起。
typedef GearScrollPose = ({Offset center, double width, double roll, double length});
typedef GearScrollScene = ValueChanged<GearScrollPose?>;

/// 编辑好友的 3D 纸面位置与翻面状态。
/// [turn] 为纸的真实旋转弧度，与 Flutter 文字共用同一动画量，保证纸字同翻。
typedef EditPaperPose = ({Offset center, double width, double height,
  bool back, double turn, double formT});
typedef EditPaperScene = ValueChanged<EditPaperPose?>;

/// 用户协议卷轴：飞入到屏幕上方后展开的纸面位置与展开进度。
typedef AgreementScrollPose = ({Offset center, double width, double height, double open});
typedef AgreementScrollScene = ValueChanged<AgreementScrollPose?>;

/// 3D 磁带的真实屏幕轮廓（归一化 0–1，原点在视口左上角）。
/// 由 room.js 每帧投影凸包后经桥回传，Flutter 用它裁掉轮廓内的纸上文字。
class TapeSilhouette {
  const TapeSilhouette._();

  static final ValueNotifier<List<Offset>?> hull = ValueNotifier(null);

  /// 3D 画布在屏幕上的位置与尺寸；轮廓坐标以它为参照。
  static final ValueNotifier<Rect?> canvasRect = ValueNotifier(null);

  static void update(String payload) {
    final raw = payload.trim();
    if (raw.isEmpty || raw == 'null') {
      hull.value = null;
      return;
    }
    try {
      final list = jsonDecode(raw) as List;
      hull.value = [
        for (final point in list)
          Offset((point[0] as num).toDouble(), (point[1] as num).toDouble()),
      ];
    } catch (_) {
      hull.value = null;
    }
  }
}

class LetterCassetteControls extends StatelessWidget {
  const LetterCassetteControls({
    super.key,
    required this.onClose,
    required this.storageKey,
    required this.controls,
  });

  final VoidCallback onClose;
  final String storageKey;
  final List<Widget> controls;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Listener(
      behavior: HitTestBehavior.opaque,
      child: Column(children: [
        Row(children: [
          const SizedBox(width: 12),
          Expanded(
            child: Text(l10n.voiceGroup,
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          IconButton(
            onPressed: onClose,
            icon: const Icon(Icons.check),
            tooltip: l10n.done,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 40, minHeight: 36),
          ),
        ]),
        Expanded(
          child: ListView(
            key: PageStorageKey(storageKey),
            primary: false,
            padding: const EdgeInsets.only(bottom: 4),
            children: controls,
          ),
        ),
      ]),
    );
  }
}
