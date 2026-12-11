import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:ai_companion/l10n/ui_language_host.dart';

import '../features/agent/agent_runs_screen.dart';
import '../features/auth/onboarding_screen.dart';
import '../features/auth/user_agreement_screen.dart';
import '../features/phone/phone_perception_screen.dart';
import '../features/plugin/extensions_screen.dart';
import '../features/settings/account_admin_screen.dart';
import '../features/settings/account_linking_screen.dart';
import '../features/settings/api_config_screen.dart';
import '../features/settings/backup_screen.dart';
import '../features/settings/context_budget_screen.dart';
import '../features/settings/dnd_settings_screen.dart';
import '../features/settings/permission_admin_screen.dart';
import '../features/settings/support_screen.dart';
import '../features/settings/update_announcement_screen.dart';
import '../providers/settings_provider.dart';
import '../services/background_polling_service.dart';
import '../services/dnd_settings.dart';
import '../services/fcm_push_service.dart';
import '../services/phone_perception_service.dart';
import 'app_page_route.dart';
import 'scene_dialog.dart';

/// 收纳盒里「体验 / 系统 / 关于」三张设置页。
///
/// 房间 3D 摆件本身就是三件实物：体验＝黄铜刻度表盘，系统＝拨杆控制面板，
/// 关于＝铜框信息牌。这里不再套手机设置列表，而是按这三件实物各自的语言排版：
/// 表盘选主题档位、拨杆控动效模糊、挂签进设备子页；面板排口进系统子页；
/// 铭牌压印应用身份。功能入口与跳转关系保持不变。
class SettingsSectionPage extends StatefulWidget {
  const SettingsSectionPage({super.key, required this.section});

  final String section;

  @override
  State<SettingsSectionPage> createState() => _SettingsSectionPageState();
}

class _SettingsSectionPageState extends State<SettingsSectionPage> {
  // 包信息全进程只取一次，避免 build 内联 Future 导致版本号闪空
  static final Future<PackageInfo> _packageInfo = PackageInfo.fromPlatform();

  bool _perceptionOn = false;
  bool _dndOn = false;
  TimeOfDay _dndStart = const TimeOfDay(hour: 22, minute: 0);
  TimeOfDay _dndEnd = const TimeOfDay(hour: 8, minute: 0);

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  /// 状态标签读的是各自页面写进本地存储的值，进子页改完回来要重读一次。
  Future<void> _refresh() async {
    final perception = await PhonePerceptionService.isEnabled();
    final dnd = await DndSettings.get();
    if (!mounted) return;
    setState(() {
      _perceptionOn = perception;
      _dndOn = dnd['enabled'] as bool? ?? false;
      _dndStart = TimeOfDay(
          hour: dnd['startHour'] as int, minute: dnd['startMinute'] as int);
      _dndEnd = TimeOfDay(
          hour: dnd['endHour'] as int, minute: dnd['endMinute'] as int);
    });
  }

  Future<void> _open(WidgetBuilder builder) async {
    await Navigator.of(context).push(AppPageRoute(builder: builder));
    if (mounted) await _refresh();
  }

  Future<void> _logout(SettingsProvider s) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    await BackgroundPollingService.stop();
    try {
      await FcmPushService.instance.unregister();
    } catch (_) {}
    await s.logout();
    if (navigator.mounted) {
      navigator.pushNamedAndRemoveUntil('/login', (route) => false);
    }
  }

  Future<void> _rerunOnboarding() async {
    final l10n = AppLocalizations.of(context)!;
    final navigator = Navigator.of(context);
    final rootNavigator = Navigator.of(context, rootNavigator: true);
    final ok = await showSceneDialog<bool>(
      context: navigator.context,
      builder: (ctx) => SceneDialog(
        title: Text(l10n.onboardingReRun),
        content: Text(l10n.onboardingReRunConfirm),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.confirm)),
        ],
      ),
    );
    // 重跑向导是全应用流程，走根导航器（不留在卡片里）。
    if (ok == true && rootNavigator.mounted) {
      rootNavigator.push(AppPageRoute(builder: (_) => const OnboardingScreen()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final settings = context.watch<SettingsProvider>();
    final isExperience = widget.section == l10n.groupExperience;
    final isSystem = widget.section == l10n.groupSystem;

    return Theme(
      data: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
        colorSchemeSeed: const Color(0xffbd9866),
      ),
      child: Material(
        color: _C.background,
        child: SafeArea(
          right: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
            children: [
              if (isExperience || isSystem)
                _PageHeader(
                  title: widget.section,
                  caption: isExperience
                      ? l10n.settingsExperienceCaption
                      : l10n.settingsSystemCaption,
                ),
              if (isExperience)
                ..._experience(context, l10n, settings)
              else if (isSystem)
                ..._system(context, l10n, settings)
              else
                ..._about(context, l10n, settings),
            ],
          ),
        ),
      ),
    );
  }

  // ── 体验：拨杆 + 挂签 ────────────────────────────────────────────────────
  List<Widget> _experience(
      BuildContext context, AppLocalizations l10n, SettingsProvider s) {
    return [
      _Panel(
        child: Column(children: [
          _LeverSlot(
            icon: Icons.motion_photos_off_outlined,
            title: l10n.reduceMotionLabel,
            hint: l10n.reduceMotionHint,
            value: s.reduceMotion,
            onChanged: s.setReduceMotion,
          ),
          const _SlotDivider(),
          _LeverSlot(
            icon: Icons.blur_on_outlined,
            title: l10n.reduceBlurLabel,
            hint: l10n.reduceBlurHint,
            value: s.reduceBlur,
            onChanged: s.setReduceBlur,
          ),
          const _SlotDivider(),
          _LangSlot(
            title: l10n.language,
            value: s.localeCode,
            onChanged: s.setLocale,
          ),
        ]),
      ),
    ];
  }

  // ── 系统：面板排口 ─────────────────────────────────────────────────────────
  List<Widget> _system(
      BuildContext context, AppLocalizations l10n, SettingsProvider s) {
    return [
      _Panel(
        child: _PortGrid(entries: [
          if (s.isAdmin)
            _PortEntry(
              icon: Icons.supervisor_account_outlined,
              title: l10n.accountAdminTitle,
              hint: l10n.accountAdminDrawerHint,
              onTap: () =>
                  _open((_) => const AccountAdminScreen(inHandset: true)),
            )
          else
            _PortEntry(
              icon: Icons.family_restroom,
              title: l10n.accountLinking,
              hint: l10n.accountLinkingHint,
              onTap: () =>
                  _open((_) => const AccountLinkingScreen(inHandset: true)),
            ),
          _PortEntry(
            icon: Icons.admin_panel_settings_outlined,
            title: l10n.permissionManagementTitle,
            hint: l10n.permissionManagementHint,
            onTap: () =>
                _open((_) => const PermissionAdminScreen(inHandset: true)),
          ),
          _PortEntry(
            icon: Icons.key_outlined,
            title: l10n.apiConfig,
            hint: l10n.apiConfigHint,
            onTap: () => _open((_) => const ApiConfigScreen(inHandset: true)),
          ),
          _PortEntry(
            icon: Icons.straighten,
            title: l10n.contextBudgetTitle,
            hint: l10n.contextBudgetDrawerHint,
            onTap: () =>
                _open((_) => const ContextBudgetScreen(inHandset: true)),
          ),
          _PortEntry(
            icon: Icons.extension_outlined,
            title: l10n.extensions,
            hint: l10n.extensionsHint,
            onTap: () =>
                _open((_) => const ExtensionsScreen(inHandset: true)),
          ),
          _PortEntry(
            icon: Icons.backup_outlined,
            title: l10n.backupTitle,
            hint: l10n.backupSubtitle,
            onTap: () => _open((_) => const BackupScreen(inHandset: true)),
          ),
          _PortEntry(
            icon: Icons.monitor_heart_outlined,
            title: l10n.agentRunsTitle,
            hint: l10n.agentRunsIdHint,
            onTap: () =>
                _open((_) => const AgentRunsScreen(inHandset: true)),
          ),
          _PortEntry(
            icon: Icons.visibility_outlined,
            title: l10n.phonePerception,
            hint: l10n.phonePerceptionHint,
            trailing: _StateChip(
              label: _perceptionOn
                  ? l10n.settingsStatusOn
                  : l10n.settingsStatusOff,
              active: _perceptionOn,
            ),
            onTap: () =>
                _open((_) => const PhonePerceptionScreen(inHandset: true)),
          ),
          _PortEntry(
            icon: Icons.do_not_disturb_on_outlined,
            title: l10n.dnd,
            hint: l10n.dndHint,
            trailing: _StateChip(
              label: _dndOn
                  ? l10n.settingsDndRange(
                      _dndStart.format(context), _dndEnd.format(context))
                  : l10n.settingsDndOff,
              active: _dndOn,
            ),
            onTap: () =>
                _open((_) => const DndSettingsScreen(inHandset: true)),
          ),
        ]),
      ),
    ];
  }

  // ── 关于：铜框铭牌 + 蚀刻条目 ─────────────────────────────────────────────
  List<Widget> _about(
      BuildContext context, AppLocalizations l10n, SettingsProvider s) {
    return [
      _Plaque(
        name: l10n.appName,
        tagline: l10n.aboutTagline,
        version: FutureBuilder<PackageInfo>(
          future: _packageInfo,
          builder: (context, snap) {
            final info = snap.data;
            if (info == null) return const SizedBox(height: 16);
            return Text(
              'v${info.version}'
              '${info.buildNumber.isNotEmpty ? ' (${info.buildNumber})' : ''}',
              style: const TextStyle(
                  fontSize: 12.5, color: _C.inkSub, letterSpacing: .4),
            );
          },
        ),
      ),
      const SizedBox(height: 14),
      _Panel(
        child: Column(children: [
          _EtchedLine(
            icon: Icons.campaign_outlined,
            title: l10n.updateAnnouncement,
            hint: l10n.updateAnnouncementHint,
            onTap: () =>
                _open((_) => const UpdateAnnouncementScreen(inHandset: true)),
          ),
          const _LineDivider(),
          _EtchedLine(
            icon: Icons.favorite_outline,
            title: l10n.supportAuthor,
            hint: l10n.supportAuthorHint,
            onTap: () => _open((_) => const SupportScreen(inHandset: true)),
          ),
          const _LineDivider(),
          _EtchedLine(
            icon: Icons.description_outlined,
            title: l10n.userAgreementTitle,
            hint: l10n.userAgreementHint,
            onTap: () =>
                _open((_) => const UserAgreementScreen(inHandset: true)),
          ),
          if (s.isLoggedIn) ...[
            const _LineDivider(),
            _EtchedLine(
              icon: Icons.restart_alt,
              title: l10n.onboardingReRun,
              onTap: _rerunOnboarding,
            ),
            const _LineDivider(),
            _EtchedLine(
              icon: Icons.logout,
              title: l10n.logout,
              danger: true,
              onTap: () => _logout(s),
            ),
          ],
        ]),
      ),
    ];
  }
}

// ── 配色：胡桃木底 + 房间 3D 同款黄铜 / 象牙 / 墨色 ──────────────────────────
class _C {
  static const background = Color(0xff30221a);
  static const panel = Color(0xff493226);
  static const inset = Color(0xff2a1f18);
  static const border = Color(0xff786047);
  static const divider = Color(0xff644b39);
  static const text = Color(0xfff6e9d1);
  static const sub = Color(0xffd4bea0);
  static const brass = Color(0xff967447);
  static const brassLight = Color(0xffe3c69a);
  static const ivory = Color(0xffe8dac2);
  static const ink = Color(0xff3a2a1e);
  static const inkSub = Color(0xff6b5244);
  static const on = Color(0xffa9d08f);
  static const danger = Color(0xffe8876f);

  _C._();
}

class _PageHeader extends StatelessWidget {
  const _PageHeader({required this.title, required this.caption});

  final String title;
  final String caption;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(
                color: _C.text,
                fontSize: 24,
                fontWeight: FontWeight.w700,
                letterSpacing: .5,
              )),
          const SizedBox(height: 3),
          Text(caption,
              style: const TextStyle(
                  color: _C.sub, fontSize: 12, letterSpacing: .3)),
        ],
      ),
    );
  }
}

/// 胡桃木容器：每张设置页只留页标题一层分类，页面内部不再分块起名。
class _Panel extends StatelessWidget {
  const _Panel({
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            decoration: BoxDecoration(
              color: _C.panel,
              image: const DecorationImage(
                image: AssetImage('assets/window_home/walnut-color.webp'),
                fit: BoxFit.cover,
                opacity: .15,
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _C.border),
              boxShadow: const [
                BoxShadow(
                    color: Color(0x800e0a07), blurRadius: 9, offset: Offset(0, 4)),
              ],
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: child),
            ),
          ),
        ],
      ),
    );
  }
}

class _SlotDivider extends StatelessWidget {
  const _SlotDivider();

  @override
  Widget build(BuildContext context) =>
      Container(height: .5, margin: const EdgeInsets.only(left: 74), color: _C.divider);
}

class _LineDivider extends StatelessWidget {
  const _LineDivider();

  @override
  Widget build(BuildContext context) =>
      Container(height: .5, margin: const EdgeInsets.only(left: 52), color: _C.divider);
}

class _DialTab extends StatelessWidget {
  const _DialTab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? _C.ink : _C.sub;
    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        margin: const EdgeInsets.symmetric(horizontal: 3),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: selected ? _C.brassLight : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          border: selected ? null : Border.all(color: _C.divider),
        ),
        child: Column(children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(height: 3),
          Text(label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: color,
              )),
        ]),
      ),
    );
  }
}

// ── 体验：语言档（标题 + 三档黄铜片，直接挂在盘面上） ─────────────────────

class _LangSlot extends StatelessWidget {
  const _LangSlot({
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final options = languageOptions(context, l10n);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.language, size: 18, color: _C.brassLight),
          const SizedBox(width: 8),
          Text(title,
              style: const TextStyle(
                  fontSize: 15, fontWeight: FontWeight.w600, color: _C.text)),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 4, children: [
          for (final (code, label) in options)
            _DialTab(
              label: label,
              icon: code == 'system' ? Icons.phonelink_lock_outlined : Icons.translate,
              selected: value == code,
              onTap: () => onChanged(code),
            ),
        ]),
      ]),
    );
  }
}

// ── 体验：黄铜拨杆 ─────────────────────────────────────────────────────────

class _LeverSlot extends StatelessWidget {
  const _LeverSlot({
    required this.icon,
    required this.title,
    required this.hint,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String hint;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Row(children: [
        _LeverWidget(value: value, onTap: () => onChanged(!value)),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: _C.text)),
              const SizedBox(height: 2),
              Text(hint,
                  style: const TextStyle(
                      fontSize: 11.5, height: 1.35, color: _C.sub)),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Icon(icon, size: 18, color: _C.brassLight),
      ]),
    );
  }
}

class _LeverWidget extends StatelessWidget {
  const _LeverWidget({required this.value, required this.onTap});

  final bool value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 52,
        height: 44,
        child: Stack(alignment: Alignment.center, children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: _C.inset,
              shape: BoxShape.circle,
              border: Border.all(color: _C.brass),
            ),
          ),
          Transform.rotate(
            angle: value ? -0.5 : 0.5,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 20,
                height: 5,
                decoration: BoxDecoration(
                  color: _C.brass,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(width: 4),
              Container(
                width: 10,
                height: 10,
                decoration: const BoxDecoration(
                  color: _C.brassLight,
                  shape: BoxShape.circle,
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

// ── 系统：面板排口 ─────────────────────────────────────────────────────────

class _PortEntry {
  const _PortEntry({
    required this.icon,
    required this.title,
    required this.hint,
    required this.onTap,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String hint;
  final Widget? trailing;
  final VoidCallback onTap;
}

class _PortGrid extends StatelessWidget {
  const _PortGrid({required this.entries});

  final List<_PortEntry> entries;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      // 减去左右 10 的内边距再分列，否则两列加间距会差 1px 挤成单列。
      final inner = constraints.maxWidth - 20;
      final two = entries.length > 1;
      final width = two ? (inner - 10) / 2 : inner;
      return Padding(
        padding: const EdgeInsets.all(10),
        child: Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final entry in entries)
              SizedBox(width: width, child: _PortCard(entry: entry)),
          ],
        ),
      );
    });
  }
}

class _PortCard extends StatelessWidget {
  const _PortCard({required this.entry});

  final _PortEntry entry;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: entry.onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _C.inset,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _C.divider),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      _C.brassLight.withValues(alpha: .24),
                      _C.brassLight.withValues(alpha: .07),
                    ],
                  ),
                  border: Border.all(
                      color: _C.brassLight.withValues(alpha: .24)),
                ),
                child: Icon(entry.icon, size: 18, color: _C.brassLight),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: _C.text)),
              ),
            ]),
            const SizedBox(height: 8),
            Text(entry.hint,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 11.5, height: 1.35, color: _C.sub)),
            if (entry.trailing != null) ...[
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerRight, child: entry.trailing),
            ],
          ],
        ),
      ),
    );
  }
}

// ── 关于：铜框铭牌 ──────────────────────────────────────────────────────────

class _Plaque extends StatelessWidget {
  const _Plaque({
    required this.name,
    required this.tagline,
    required this.version,
  });

  final String name;
  final String tagline;
  final Widget version;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xffc9a368), Color(0xff7d5f38)],
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [
          BoxShadow(color: Color(0x800e0a07), blurRadius: 10, offset: Offset(0, 5)),
        ],
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 16),
        decoration: BoxDecoration(
          color: _C.ivory,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(children: [
          const CustomPaint(size: Size(64, 64), painter: _EmblemPainter()),
          const SizedBox(height: 12),
          Text(name,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: _C.ink,
                letterSpacing: 2,
              )),
          const SizedBox(height: 4),
          Text(tagline,
              style: const TextStyle(
                  fontSize: 12.5, color: _C.inkSub, height: 1.35)),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: _C.ink.withValues(alpha: .08),
              borderRadius: BorderRadius.circular(8),
            ),
            child: version,
          ),
        ]),
      ),
    );
  }
}

class _EtchedLine extends StatelessWidget {
  const _EtchedLine({
    required this.icon,
    required this.title,
    this.hint,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String title;
  final String? hint;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final tint = danger ? _C.danger : _C.brassLight;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Row(children: [
          Icon(icon, size: 20, color: tint),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: danger ? _C.danger : _C.text)),
                if (hint != null) ...[
                  const SizedBox(height: 2),
                  Text(hint!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 11.5, height: 1.35, color: _C.sub)),
                ],
              ],
            ),
          ),
        ]),
      ),
    );
  }
}

/// 折纸小鸟徽记：三片折面拼出一只鹤的侧影。
class _EmblemPainter extends CustomPainter {
  const _EmblemPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final paint = Paint()..style = PaintingStyle.fill;
    final left = Path()
      ..moveTo(w * .50, h * .26)
      ..lineTo(w * .18, h * .60)
      ..lineTo(w * .50, h * .52)
      ..close();
    paint.color = const Color(0xfff0d7a8);
    canvas.drawPath(left, paint);
    final right = Path()
      ..moveTo(w * .50, h * .26)
      ..lineTo(w * .84, h * .54)
      ..lineTo(w * .50, h * .52)
      ..close();
    paint.color = const Color(0xffd9b477);
    canvas.drawPath(right, paint);
    final body = Path()
      ..moveTo(w * .50, h * .52)
      ..lineTo(w * .32, h * .78)
      ..lineTo(w * .72, h * .74)
      ..close();
    paint.color = const Color(0xffc2935a);
    canvas.drawPath(body, paint);
  }

  @override
  bool shouldRepaint(_EmblemPainter oldDelegate) => false;
}

// ── 状态小标签 ─────────────────────────────────────────────────────────────

class _StateChip extends StatelessWidget {
  const _StateChip({required this.label, this.active = false});

  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final tint = active ? _C.brassLight : _C.sub;
    final dot = active ? _C.on : _C.sub;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: active ? .16 : .08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: tint.withValues(alpha: active ? .5 : .26)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 5,
          height: 5,
          decoration: BoxDecoration(shape: BoxShape.circle, color: dot),
        ),
        const SizedBox(width: 5),
        Text(label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: active ? _C.text : _C.sub,
            )),
      ]),
    );
  }
}
