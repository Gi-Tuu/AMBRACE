import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'letter_paper_scope.dart';
import 'package:provider/provider.dart';

import '../../providers/settings_provider.dart';
import 'pocket_phone_system.dart';

/// Web platform views swallow taps that land on the transparent barrier, so
/// `barrierDismissible` never fires there. While any room card is open the
/// scene locks its own input and reports outside taps as `card:dismiss`;
/// [RoomCardGate] routes that report to the topmost card. Android keeps using
/// the real barrier and never sends the event.
class RoomCardGate {
  RoomCardGate._();

  static final List<VoidCallback> _dismissers = [];
  static void Function(bool locked)? _sink;

  static bool get locked => _dismissers.isNotEmpty;

  /// Web 上卡片打开期间房间 iframe 不得抢点击（2026-12-01 二批）：
  /// window_home 监听它把 iframe 的 pointer-events 关掉。
  static final ValueNotifier<bool> lockedListenable = ValueNotifier<bool>(false);

  /// The room scene registers here so the gate can lock/unlock its input.
  static void attach(void Function(bool locked) sink) {
    _sink = sink;
    sink(locked);
  }

  static void detach(void Function(bool locked) sink) {
    if (identical(_sink, sink)) _sink = null;
  }

  static void dismissTop() {
    if (_dismissers.isNotEmpty) _dismissers.last();
  }

  /// 卡片自己接管「点纸外关闭」：协议卷轴要先让纸卷回去再关卡片，
  /// 就把自己的关闭动作叠到最上面，[dismissTop] 先命中它。
  static void pushDismisser(VoidCallback dismiss) {
    _dismissers.add(dismiss);
    _sink?.call(locked);
    lockedListenable.value = locked;
  }

  static void removeDismisser(VoidCallback dismiss) {
    _dismissers.remove(dismiss);
    _sink?.call(locked);
    lockedListenable.value = locked;
  }
}

/// Chat and handset routes occupy the model's face while the room stays visible.
///
/// `handset`＝内嵌 Navigator 容器（页面可再 push 子页，留在卡片内）；传它的页面
/// 必须容忍"在内层栈根被关闭"（根页返回交系统返回/遮罩）。页面若在根页
/// `Navigator.pop(context, result)`（如 CharacterEditScreen 保存），不要传 handset，
/// 让 pop 直接关掉本卡片并带回结果。
Future<Object?> showRoomObject(
  BuildContext context, {
  required bool paper,
  bool handset = false,
  bool pocketSystem = false,
  /// 整屏透明浮层（不套手机壳、不裁成卡片）：房间物件直接盖在虚化的场景上。
  bool fullscreen = false,
  /// 手机外壳（黑边 + 挖孔前摄）。收纳盒里的设置三件套用木质圆角卡，不再套手机壳。
  bool bezel = true,
  bool television = false,
  Rect? face,
  ValueListenable<Rect?>? liveFace,
  required WidgetBuilder builder,
}) async {
  final still = (context.read<SettingsProvider?>()?.reduceMotion ?? false) ||
      MediaQuery.disableAnimationsOf(context);
  final inner = GlobalKey<NavigatorState>();
  ModalRoute<Object?>? route;
  void dismiss() {
    final current = route;
    // Only close this card when it is the topmost route: a full-screen page
    // pushed above it must not be popped by an outside tap.
    if (current != null && current.isCurrent) current.navigator?.maybePop();
  }

  RoomCardGate._dismissers.add(dismiss);
  if (RoomCardGate._dismissers.length == 1) RoomCardGate._sink?.call(true);
  RoomCardGate.lockedListenable.value = RoomCardGate.locked;
  try {
    return await showGeneralDialog<Object?>(
      context: context,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      transitionDuration:
          still ? Duration.zero : const Duration(milliseconds: 180),
      transitionBuilder: (_, animation, __, child) =>
          FadeTransition(opacity: animation, child: child),
      pageBuilder: (context, _, __) {
        route = ModalRoute.of<Object?>(context);
        final phoneNavigator = NavigatorPopHandler<Object?>(
          onPopWithResult: (_) => inner.currentState?.maybePop(),
          child: Navigator(
            key: inner,
            onGenerateRoute: (_) => MaterialPageRoute<void>(builder: builder),
          ),
        );
        final framedCard = handset && !bezel;
        final shellRadius =
            paper ? 3.0 : (framedCard ? 20.0 : handset ? 34.0 : 20.0);
        final content = DecoratedBox(
          decoration: BoxDecoration(
            color: paper
                ? Colors.transparent
                : framedCard
                    ? const Color(0xff30221a)
                    : handset
                        ? const Color(0xff0b0e0d)
                        : const Color(0xff30221a),
            borderRadius: BorderRadius.circular(shellRadius),
            boxShadow: paper
                ? null
                : const [BoxShadow(color: Color(0x55160e08), blurRadius: 18)],
          ),
          child: ClipRRect(
            clipBehavior: paper ? Clip.none : Clip.antiAlias,
            borderRadius: BorderRadius.circular(shellRadius),
            child: handset
                // 信纸卡（2026-12-01 三批）：去掉中间手机壳，控件直接落在信纸上；
                // 仍保留内嵌 Navigator，背面详情的子页不下钻到全屏。
                ? paper
                    ? Theme(
                        data: ThemeData(
                          brightness: Brightness.light,
                          colorSchemeSeed: const Color(0xff86613d),
                          fontFamily: Theme.of(context)
                              .textTheme
                              .bodyMedium
                              ?.fontFamily,
                        ),
                        child: NavigatorPopHandler<Object?>(
                          onPopWithResult: (_) => inner.currentState?.maybePop(),
                          child: Navigator(
                            key: inner,
                            // Paper clips and the quill can cross the page edge.
                            clipBehavior: Clip.none,
                            onGenerateRoute: (_) =>
                                MaterialPageRoute<void>(builder: builder),
                          ),
                        ),
                      )
                    : framedCard
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: phoneNavigator,
                          )
                        : Stack(
                            children: [
                              Padding(
                                padding: const EdgeInsets.all(7),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(27),
                                  child: pocketSystem
                                      ? PocketPhoneSystem(
                                          navigator: inner, child: phoneNavigator)
                                      : phoneNavigator,
                                ),
                              ),
                              // 挖孔前摄：屏顶中央小点，窄边框＋大圆角效仿当代手机。
                              Positioned(
                                top: 13,
                                left: 0,
                                right: 0,
                                child: Center(
                                  child: Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: const Color(0xff05070a),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                          color: const Color(0x33ffffff), width: 1),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          )
                : paper
                    ? Theme(
                        data: ThemeData(
                          brightness: Brightness.light,
                          colorSchemeSeed: const Color(0xff86613d),
                          fontFamily: Theme.of(context)
                              .textTheme
                              .bodyMedium
                              ?.fontFamily,
                        ),
                        child: Builder(builder: builder),
                      )
                    : Builder(builder: builder),
          ),
        );
        Widget paperScope(Rect rect, Widget child) => paper
            ? LetterPaperScope(rect: rect, child: child)
            : child;
        if (fullscreen) {
          // 整屏浮层：内容自己铺满，背景透明，房间在下面虚化。
          return Builder(builder: builder);
        }
        if (television) {
          return LayoutBuilder(builder: (_, bounds) {
            final aspect = 1.60 / .87;
            final width = (bounds.maxHeight * .82 * aspect).clamp(0.0, bounds.maxWidth * .92);
            return Center(child: SizedBox(width: width, height: width / aspect,
              child: ClipRect(child: Theme(
                data: ThemeData(colorScheme: ColorScheme.fromSeed(
                  seedColor: const Color(0xff89baad), brightness: Brightness.dark)),
                child: phoneNavigator))));
          });
        }
        if (face != null) {
          Widget place(Rect rect, Widget child) =>
              Stack(children: [Positioned.fromRect(rect: rect, child: child)]);
          final changes = liveFace;
          if (changes == null) return place(face, content);
          return ValueListenableBuilder(
            valueListenable: changes,
            child: content,
            builder: (_, rect, child) => place(rect ?? face, child!),
          );
        }
        if (!paper) {
          return SafeArea(
            child: LayoutBuilder(builder: (context, bounds) {
              final width = (bounds.maxWidth * .70).clamp(0.0, 460.0);
              final height = (bounds.maxHeight * .73).clamp(0.0, 780.0);
              return Center(
                  child: SizedBox(width: width, height: height, child: content));
            }),
          );
        }
        return SafeArea(
          child: LayoutBuilder(builder: (context, bounds) {
            // 信纸：卡片的实际位置就是纸面（聊天文字要收进它里面）。
            final width = (bounds.maxWidth * .81).clamp(0.0, 460.0);
            final height = (bounds.maxHeight * .73).clamp(0.0, 780.0);
            final pad = MediaQuery.paddingOf(context);
            final rect = Rect.fromLTWH(
              (bounds.maxWidth - width) / 2 + pad.left,
              (bounds.maxHeight - height) / 2 + pad.top,
              width,
              height,
            );
            return paperScope(
              rect,
              Center(
                  child: SizedBox(width: width, height: height, child: content)),
            );
          }),
        );
      },
    );
  } finally {
    RoomCardGate._dismissers.remove(dismiss);
    if (RoomCardGate._dismissers.isEmpty) RoomCardGate._sink?.call(false);
    RoomCardGate.lockedListenable.value = RoomCardGate.locked;
  }
}
