import 'package:flutter/material.dart';

/// 面板入场：按 [index] 错落淡入 + 轻微上移。
///
/// 用在底部弹层里，让一排图标/格子依次浮上来，而不是整块瞬间出现；
/// 退场交给弹层自身的下滑动画（`showModalBottomSheet` 的 reverse）。
/// 关闭系统动画（`disableAnimations`）时直接显示，不做位移。
class StaggeredEntrance extends StatefulWidget {
  final Widget child;

  /// 第几项，决定延迟（0 最先）。
  final int index;

  /// 每一项之间错开的时间。
  final Duration step;

  /// 单项自己的时长。
  final Duration base;

  /// 起始下移的距离（像素）。
  final double offsetY;

  /// 起始不透明度（0＝完全透明）。
  final double fromOpacity;

  const StaggeredEntrance({
    super.key,
    required this.child,
    this.index = 0,
    this.step = const Duration(milliseconds: 45),
    this.base = const Duration(milliseconds: 240),
    this.offsetY = 10,
    this.fromOpacity = 0,
  });

  @override
  State<StaggeredEntrance> createState() => _StaggeredEntranceState();
}

class _StaggeredEntranceState extends State<StaggeredEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _value;

  @override
  void initState() {
    super.initState();
    final delayMs = widget.step.inMilliseconds * widget.index;
    final totalMs = delayMs + widget.base.inMilliseconds;
    _controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: totalMs),
    );
    // 前段静默（等前面的项先起），后段自己淡入上浮
    final start = totalMs == 0 ? 0.0 : delayMs / totalMs;
    _value = CurvedAnimation(
      parent: _controller,
      curve: Interval(start.clamp(0.0, 0.8), 1.0, curve: Curves.easeOutCubic),
    );
    _controller.forward();
  }

  @override
  void dispose() {
    _value.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return AnimatedBuilder(
      animation: _value,
      child: widget.child,
      builder: (context, child) {
        final v = _value.value;
        return Opacity(
          opacity: widget.fromOpacity + (1 - widget.fromOpacity) * v,
          child: Transform.translate(
            offset: Offset(0, widget.offsetY * (1 - v)),
            child: child,
          ),
        );
      },
    );
  }
}
