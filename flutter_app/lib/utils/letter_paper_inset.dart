import 'dart:ui';

/// 信纸模式下，消息列表要给纸的两侧让出多少（CSS 逻辑像素）。
///
/// 读信时的纸在 3D 场景里（`presented === "letter"`），Flutter 这一层是铺满整屏的，
/// 拿不到纸的边界，气泡就会压出纸边。场景按纸的真实投影上报一个矩形 [paper]，
/// 这里把它的左右外边距换成本层要留的边距；[fallback] 是没有上报时的默认边距。
///
/// 纸比屏还宽（或数据明显不合理）时，结果不会小于 [fallback]，也不会超过半屏，
/// 免得布局塌成一条缝。
class LetterPaperInset {
  const LetterPaperInset({required this.left, required this.right});

  final double left;
  final double right;

  /// 字与纸边之间留的书写边距：卡片比 3D 纸略窄，再加这一点才不会贴着纸沿。
  static const double pad = 16;

  static LetterPaperInset resolve(Rect? paper, double screenWidth,
      {double fallback = 8}) {
    if (paper == null || screenWidth <= 0 || paper.width <= 0) {
      return LetterPaperInset(left: fallback, right: fallback);
    }
    final maxInset = screenWidth * 0.5;
    final left = (paper.left + pad).clamp(fallback, maxInset).toDouble();
    final right =
        (screenWidth - paper.right + pad).clamp(fallback, maxInset).toDouble();
    return LetterPaperInset(left: left, right: right);
  }
}
