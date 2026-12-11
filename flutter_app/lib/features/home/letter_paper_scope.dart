import 'package:flutter/widgets.dart';

/// 信纸卡（`showRoomObject(paper: true)`）在屏幕上占的位置。
///
/// 读信时的纸是 3D 场景画的一张纸，Flutter 这一层只负责往上面写字：
/// 卡片本身是居中的一个透明底盒子（宽 81%、高 73%）。把这个盒子告诉里面的
/// 聊天页，消息气泡才知道该在哪收边——否则它会按整屏宽度排，压出纸外。
///
/// 传的是屏幕坐标（含安全区偏移），聊天页直接乘/减即可。
class LetterPaperScope extends InheritedWidget {
  const LetterPaperScope({super.key, required this.rect, required super.child});

  final Rect rect;

  static Rect? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LetterPaperScope>()?.rect;

  @override
  bool updateShouldNotify(LetterPaperScope oldWidget) =>
      oldWidget.rect != rect;
}
