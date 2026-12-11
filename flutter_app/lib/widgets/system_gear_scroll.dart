import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ai_companion/l10n/app_localizations.dart';

import '../features/agent/agent_runs_screen.dart';
import '../features/home/letter_cassette_controls.dart';
import 'book_paper.dart';
import '../features/phone/phone_perception_screen.dart';
import '../features/plugin/extensions_screen.dart';
import '../features/settings/account_admin_screen.dart';
import '../features/settings/account_linking_screen.dart';
import '../features/settings/api_config_screen.dart';
import '../features/settings/backup_screen.dart';
import '../features/settings/context_budget_screen.dart';
import '../features/settings/dnd_settings_screen.dart';
import '../features/settings/permission_admin_screen.dart';
import '../providers/settings_provider.dart';

/// 收纳盒「系统」展开面。
///
/// 齿轮、横杆、卷在杆上的布全部由房间 WebGL 场景 render 成真正的 3D 建模，
/// Flutter 只把文字行贴到场景上报的垂布矩形上，把手势换算成卷动量回传：
/// 上滑布卷起、下滑布放下，齿轮按咬合比反向转动。
class SystemGearScroll extends StatefulWidget {
  const SystemGearScroll({super.key, this.scrollScene, this.clothRect, this.onDismiss});

  final GearScrollScene? scrollScene;
  /// 场景上报的垂布矩形（屏幕 CSS 像素）。
  final ValueListenable<Rect?>? clothRect;
  final VoidCallback? onDismiss;

  @override
  State<SystemGearScroll> createState() => _SystemGearScrollState();
}

// Switch ink at the point where the cloth is wound around the spindle.
class _ClothRoute extends PageRouteBuilder<void> {
  _ClothRoute(WidgetBuilder builder, this.wind, bool still)
      : super(
          transitionDuration: Duration(milliseconds: still ? 0 : 520),
          reverseTransitionDuration: Duration(milliseconds: still ? 0 : 520),
          pageBuilder: (context, _, __) => builder(context),
          transitionsBuilder: (_, animation, secondary, child) => AnimatedBuilder(
            animation: Listenable.merge([animation, secondary]),
            builder: (_, __) => Visibility(
              visible: animation.value >= .5 && secondary.value < .5,
              maintainState: true, child: child),
          ),
        );
  final ValueChanged<double> wind;

  @override
  AnimationController createAnimationController() {
    final controller = super.createAnimationController();
    controller.addListener(() {
      final t = controller.status == AnimationStatus.reverse
          ? 1 - controller.value : controller.value;
      if (t < .36) {
        wind(1 - Curves.easeInOutCubic.transform(t / .36));
      } else if (t <= .5) {
        wind(0);
      } else {
        // Drop under the hem's weight, overshoot once and settle on the spindle.
        wind(const Cubic(.22, .78, .32, 1.17).transform((t - .5) * 2));
      }
    });
    return controller;
  }
}

class _SystemGearScrollState extends State<SystemGearScroll> {
  double _roll = 1.0;
  double _length = 1;
  final ScrollController _scroll = ScrollController();
  /// 卷轴锚点只投影一次；卷动只更新 roll，避免布面矩形与卷轴位置循环漂移。
  final _pages = GlobalKey<NavigatorState>();
  Size? _layoutSize;
  Offset? _anchor;
  double _anchorWidth = 0.0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    widget.scrollScene?.call(null);
    super.dispose();
  }

  void _project(Offset center, double width) {
    _anchor = center;
    _anchorWidth = width;
    widget.scrollScene?.call((center: center, width: width, roll: _roll, length: _length));
  }

  /// 列表滚动即卷布：滑到底＝布放下，滑到顶＝布卷起。
  void _onScroll() {
    final max = _scroll.position.maxScrollExtent;
    if (max <= 0) return;
    final next = (1 - _scroll.offset / max).clamp(0.0, 1.0);
    if ((next - _roll).abs() < 0.004) return;
    setState(() => _roll = next);
    _rollOnly(next);
  }

  void _rollOnly(double roll) {
    final a = _anchor;
    if (a == null) return;
    widget.scrollScene?.call((center: a, width: _anchorWidth, roll: roll, length: _length));
  }

  void _wind(double length) {
    _length = length;
    _rollOnly(_roll);
  }

  _ClothRoute _page(WidgetBuilder build) => _ClothRoute(build, _wind,
      context.read<SettingsProvider>().reduceMotion || MediaQuery.disableAnimationsOf(context));

  Widget _entriesList(List<(IconData, String, String, WidgetBuilder)> entries) {
    final list = ListView.separated(
      controller: _scroll,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      itemCount: entries.length,
      separatorBuilder: (_, __) => const Divider(
        height: 1, thickness: 1, color: Color(0x559a7a50)),
      itemBuilder: (context, i) {
        final (icon, title, hint, build) = entries[i];
        return InkWell(
          onTap: () => Navigator.of(context).push(_page(build)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(children: [
              Icon(icon, size: 18, color: const Color(0xff5b3d20)),
              const SizedBox(width: 10),
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600,
                      color: Color(0xff3f2a18))),
                  Text(hint, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: Color(0xff5f472f))),
                ],
              )),
              const Icon(Icons.chevron_right, size: 16, color: Color(0xff5b3d20)),
            ]),
          ),
        );
      },
    );
    // 透明 Material 放在裁剪框里面：给条目的 InkWell 一块能画涟漪的面，
    // 也给文字默认样式（否则落到 MaterialApp 的兜底样式：等宽粗体＋黄色双下划线）。
    // 放在 ClipRect 外的话，涟漪会画到卷布外面。
    return Material(type: MaterialType.transparency, child: list);
  }

  Widget _directory(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final settings = context.watch<SettingsProvider>();
    final entries = <(IconData, String, String, WidgetBuilder)>[
      if (settings.isAdmin)
        (Icons.supervisor_account_outlined, l10n.accountAdminTitle,
            l10n.accountAdminDrawerHint, (_) => const AccountAdminScreen())
      else
        (Icons.family_restroom, l10n.accountLinking, l10n.accountLinkingHint,
            (_) => const AccountLinkingScreen()),
      (Icons.admin_panel_settings_outlined, l10n.permissionManagementTitle,
          l10n.permissionManagementHint, (_) => const PermissionAdminScreen()),
      (Icons.key_outlined, l10n.apiConfig, l10n.apiConfigHint,
          (_) => const ApiConfigScreen()),
      (Icons.straighten, l10n.contextBudgetTitle, l10n.contextBudgetDrawerHint,
          (_) => const ContextBudgetScreen()),
      (Icons.extension_outlined, l10n.extensions, l10n.extensionsHint,
          (_) => const ExtensionsScreen()),
      (Icons.backup_outlined, l10n.backupTitle, l10n.backupSubtitle,
          (_) => const BackupScreen()),
      (Icons.monitor_heart_outlined, l10n.agentRunsTitle, l10n.agentRunsIdHint,
          (_) => const AgentRunsScreen()),
      (Icons.visibility_outlined, l10n.phonePerception, l10n.phonePerceptionHint,
          (_) => const PhonePerceptionScreen()),
      (Icons.do_not_disturb_on_outlined, l10n.dnd, l10n.dndHint,
          (_) => const DndSettingsScreen()),
    ];

    return _entriesList(entries);
  }

  void _back() {
    final pages = _pages.currentState;
    if (pages != null && pages.canPop()) {
      pages.maybePop();
    } else {
      widget.onDismiss?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final paper = BookPaper(
      containDialogs: true,
      frame: (body) => body,
      child: NavigatorPopHandler<Object?>(
        onPopWithResult: (_) => _pages.currentState?.maybePop(),
        child: Navigator(
          key: _pages,
          onGenerateRoute: (_) => _page(_directory),
        ),
      ),
    );
    return LayoutBuilder(builder: (context, bounds) {
      final size = bounds.biggest;
      if (size != _layoutSize) {
        _layoutSize = size;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _layoutSize != size) return;
          // Keep controls readable and both ends of the cloth inside the view.
          final width = math.min(math.min(size.width * 1.38, 525.0), size.height * .75);
          final top = (size.height - width * 1.18) / 2;
          _project(Offset(size.width / 2, top + width * .045), width);
        });
      }
      Widget surface(Rect rect, Widget child) {
        // Very narrow projections still need the logical width of a phone form.
        final scale = math.min(1.0, rect.width / 320);
        final pageHeight = rect.height == 0 || _length < .999 ? math.max(rect.height,rect.width * 1.95 / 1.18) : rect.height;
        return Positioned.fromRect(rect: rect, child: ClipRect(child: OverflowBox(
          alignment: Alignment.topLeft, minHeight: pageHeight, maxHeight: pageHeight,
          child: FittedBox(
          fit: BoxFit.fill,
          child: SizedBox(width: rect.width / scale, height: pageHeight / scale,
            child: MediaQuery.removePadding(context: context, removeTop: true,
              removeBottom: true, child: child)),
        ))));
      }
      final projection = widget.clothRect;
      return Stack(children: [
        Positioned.fill(child: GestureDetector(
          behavior: HitTestBehavior.opaque, onTap: _back,
        )),
        if (projection == null)
          surface(Rect.fromCenter(center: size.center(Offset.zero),
            width: math.min(340, size.width * .90), height: math.min(520, size.height * .90)),
            ColoredBox(color: const Color(0xffeedfc1), child: paper))
        else
          ValueListenableBuilder<Rect?>(valueListenable: projection, child: paper,
            // A fully wound cloth still owns its Navigator and any pending forms.
            builder: (context, rect, child) => rect == null || rect.width <= 0
                ? const SizedBox.shrink() : surface(rect, child!)),
      ]);
    });
  }
}
