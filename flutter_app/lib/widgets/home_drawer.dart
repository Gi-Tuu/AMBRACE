import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:ai_companion/l10n/app_localizations.dart';

import '../providers/settings_provider.dart';
import '../services/background_polling_service.dart';
import '../services/fcm_push_service.dart';
import 'app_page_route.dart';
import '../features/home/profile_screen.dart';
import '../features/home/room_object_route.dart';
import '../features/settings/dnd_settings_screen.dart';
import '../features/settings/api_config_screen.dart';
import '../features/settings/permission_admin_screen.dart';
import '../features/settings/account_admin_screen.dart';
import '../features/phone/phone_perception_screen.dart';
import '../features/settings/appearance_screen.dart';
import '../features/settings/context_budget_screen.dart';
import '../features/settings/account_linking_screen.dart';
import '../features/plugin/extensions_screen.dart';
import '../features/settings/support_screen.dart';
import '../features/settings/backup_screen.dart';
import '../features/agent/agent_runs_screen.dart';
import '../features/settings/update_announcement_screen.dart';
import '../features/auth/user_agreement_screen.dart';
import '../features/auth/onboarding_screen.dart';

/// 全局抽屉开关：HomeScreen 监听此值渲染抽屉覆盖层，
/// 好友/朋友圈/宠物页通过 open/toggle 呼出，避免静态回调耦合。
class AppDrawerController {
  static final ValueNotifier<bool> isOpen = ValueNotifier<bool>(false);
  static void open() => isOpen.value = true;
  static void close() => isOpen.value = false;
  static void toggle() => isOpen.value = !isOpen.value;
}

/// The study cabinet groups the existing settings by what they control.
class HomeDrawer extends StatelessWidget {
  // 包信息全进程只取一次，避免 build 内联 Future 导致版本号闪空/重复平台调用
  static final Future<PackageInfo> _packageInfo = PackageInfo.fromPlatform();

  const HomeDrawer({
    super.key,
    required this.settings,
    required this.onClose,
    this.section,
  });

  final SettingsProvider settings;
  final VoidCallback onClose;
  final String? section;

  @override
  Widget build(BuildContext context) {
    final s = settings;
    final l10n = AppLocalizations.of(context)!;
    const textColor = Color(0xfff6e9d1);
    const subColor = Color(0xffd4bea0);
    const chevColor = Color(0xffe3c69a);

    Widget group(String title, List<Widget> rows) {
      if (section != null) {
        return section == title ? Column(children: rows) : const SizedBox.shrink();
      }
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 9),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xff493226),
            image: const DecorationImage(
              image: AssetImage('assets/window_home/walnut-color.webp'),
              fit: BoxFit.cover,
              opacity: .15,
            ),
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: const Color(0xff786047)),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x800e0a07), blurRadius: 7, offset: Offset(0, 4))
            ],
          ),
          child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 12),
            shape: const Border(),
            collapsedShape: const Border(),
            iconColor: chevColor,
            collapsedIconColor: chevColor,
            leading:
                const Icon(Icons.horizontal_rule_rounded, color: chevColor),
            title: Text(title,
                style: const TextStyle(
                    color: textColor, fontWeight: FontWeight.w600)),
            children: [
              Material(
                color: const Color(0xff30241d),
                child: Column(children: rows),
              ),
            ],
          ),
        ),
      );
    }

    Widget row({
      required IconData icon,
      required String title,
      String? subtitle,
      Color? titleColor,
      Color? iconColor,
      Widget? trailing,
      VoidCallback? onTap,
    }) {
      return InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(children: [
            _RowIcon(icon: icon, color: iconColor),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(title,
                      style: TextStyle(
                          fontSize: 15, color: titleColor ?? textColor)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 1),
                    Text(subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: subColor)),
                  ],
                ],
              ),
            ),
            if (trailing != null)
              trailing
            else
              Icon(Icons.chevron_right, size: 18, color: chevColor),
          ]),
        ),
      );
    }

    /// 打开抽屉项指向的页面。
    ///
    /// 同一个 HomeDrawer 有两种宿主：①窗边主页的抽屉覆盖层（`section == null`）
    /// ②收纳盒房间卡片（`section != null`，卡片带嵌套 Navigator）。
    /// 覆盖层里没有卡片容器，直接 push 会落到根导航器＝全屏，因此这里改成开同一套
    /// 房间卡片；收纳盒卡内继续 push 到卡片的嵌套栈（子页留在卡片里）。
    void openPage(WidgetBuilder builder) {
      if (section == null) {
        showRoomObject(context, paper: false, handset: true, builder: builder);
        onClose();
        return;
      }
      Navigator.of(context).push(AppPageRoute(builder: builder));
    }

    Widget divider() => Container(
          height: 0.5,
          margin: const EdgeInsets.only(left: 58),
          color: const Color(0xff644b39),
        );

    return Theme(
        data: ThemeData(
          brightness: Brightness.dark,
          useMaterial3: true,
          fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
          colorSchemeSeed: const Color(0xffbd9866),
        ),
        child: Material(
            color: const Color(0xff30221a),
            child: SafeArea(
                right: false,
                child: ListView(padding: EdgeInsets.zero, children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
                    child: Row(children: [
                      Expanded(
                          child: Text(section ?? l10n.settingsTitle,
                              style: const TextStyle(
                                color: textColor,
                                fontSize: 22,
                                fontWeight: FontWeight.w600,
                              ))),
                      if (section == null)
                      IconButton(
                        icon: const Icon(Icons.account_circle_outlined,
                            color: chevColor),
                        tooltip: l10n.profileEditInfo,
                        onPressed: () => openPage(
                            (_) => const ProfileScreen(inRoom: true)),
                      ),
                      if (section == null)
                      IconButton(
                          onPressed: onClose,
                          tooltip: l10n.close,
                          icon: const Icon(Icons.close, color: chevColor)),
                    ]),
                  ),

                  // 连接组：服务器地址 / 连接状态
                  group(l10n.groupConnection, [
                    row(
                      icon: Icons.computer_outlined,
                      title: l10n.serverAddress,
                      subtitle: s.serverUrl,
                      onTap: () {
                        if (section == null) onClose();
                        _editUrl(context, s);
                      },
                    ),
                    divider(),
                    row(
                      icon: Icons.wifi_outlined,
                      title: l10n.connectionStatus,
                      subtitle:
                          s.isConnected ? l10n.connected : l10n.disconnected,
                      onTap: () => _checkConnection(context, s),
                      trailing: TextButton(
                        onPressed: () => _checkConnection(context, s),
                        child: Text(l10n.testConnection),
                      ),
                    ),
                    divider(),
                    row(
                      icon: Icons.phonelink_lock_outlined,
                      title: l10n.serverIdentityEntryPair,
                      onTap: () {
                        // 卡片内没有命名路由表：配对码页属全应用流程，走根导航器。
                        final navigator =
                            Navigator.of(context, rootNavigator: true);
                        if (section == null) onClose();
                        navigator.pushNamed('/pair-server');
                      },
                    ),
                  ]),
                  // 体验组：主题、无障碍与设备体验
                  group(l10n.groupExperience, [
                    ListTile(
                      title: Text(l10n.themeMode),
                      trailing: DropdownButton<int>(
                        value: s.themeModeIndex,
                        onChanged: (index) {
                          if (index != null) s.setThemeModeIndex(index);
                        },
                        items: [
                          for (final (index, label) in [
                            (0, l10n.followSystem), (1, l10n.light), (2, l10n.dark),
                          ])
                            DropdownMenuItem(value: index, child: Text(label)),
                        ],
                      ),
                    ),
                    SwitchListTile(
                      title: Text(l10n.reduceMotionLabel),
                      value: s.reduceMotion,
                      onChanged: s.setReduceMotion,
                    ),
                    SwitchListTile(
                      title: Text(l10n.reduceBlurLabel),
                      value: s.reduceBlur,
                      onChanged: s.setReduceBlur,
                    ),
                    divider(),
                    row(
                      icon: Icons.visibility_outlined,
                      title: l10n.phonePerception,
                      subtitle: l10n.phonePerceptionHint,
                      onTap: () => openPage((_) => const PhonePerceptionScreen(inHandset: true)),
                    ),
                    divider(),
                    row(
                      icon: Icons.do_not_disturb,
                      title: l10n.dnd,
                      subtitle: l10n.dndHint,
                      onTap: () => openPage((_) => const DndSettingsScreen(inHandset: true)),
                    ),
                    divider(),
                    row(
                      icon: Icons.palette_outlined,
                      title: l10n.appearanceTitle,
                      subtitle: l10n.appearanceSubtitle,
                      onTap: () => openPage((_) => const AppearanceScreen(inHandset: true)),
                    ),
                  ]),
                  group(l10n.groupSystem, [
                    if (s.isAdmin)
                      row(
                        icon: Icons.supervisor_account_outlined,
                        title: l10n.accountAdminTitle,
                        subtitle: l10n.accountAdminDrawerHint,
                        onTap: () => openPage((_) => const AccountAdminScreen(inHandset: true)),
                      )
                    else
                      row(
                        icon: Icons.family_restroom,
                        title: l10n.accountLinking,
                        subtitle: l10n.accountLinkingHint,
                        onTap: () => openPage((_) => const AccountLinkingScreen(inHandset: true)),
                      ),
                    divider(),
                    row(
                      icon: Icons.admin_panel_settings_outlined,
                      title: l10n.permissionManagementTitle,
                      subtitle: l10n.permissionManagementHint,
                      onTap: () => openPage((_) => const PermissionAdminScreen(inHandset: true)),
                    ),
                    divider(),
                    row(
                      icon: Icons.key_outlined,
                      title: l10n.apiConfig,
                      subtitle: l10n.apiConfigHint,
                      onTap: () => openPage((_) => const ApiConfigScreen(inHandset: true)),
                    ),
                    divider(),
                    row(
                      icon: Icons.straighten,
                      title: l10n.contextBudgetTitle,
                      subtitle: l10n.contextBudgetDrawerHint,
                      onTap: () => openPage((_) => const ContextBudgetScreen(inHandset: true)),
                    ),
                    divider(),
                    row(
                      icon: Icons.extension_outlined,
                      title: l10n.extensions,
                      subtitle: l10n.extensionsHint,
                      onTap: () => openPage((_) => const ExtensionsScreen(inHandset: true)),
                    ),
                    divider(),
                    row(
                      icon: Icons.backup_outlined,
                      title: l10n.backupTitle,
                      subtitle: l10n.backupSubtitle,
                      onTap: () => openPage((_) => const BackupScreen(inHandset: true)),
                    ),
                    divider(),
                    row(
                      icon: Icons.monitor_heart_outlined,
                      title: l10n.agentRunsTitle,
                      subtitle: l10n.agentRunsIdHint,
                      onTap: () => openPage((_) => const AgentRunsScreen(inHandset: true)),
                    ),
                  ]),
                  group(l10n.groupAbout, [
                    row(
                      icon: Icons.campaign_outlined,
                      title: l10n.updateAnnouncement,
                      subtitle: l10n.updateAnnouncementHint,
                      onTap: () => openPage((_) => const UpdateAnnouncementScreen(inHandset: true)),
                    ),
                    divider(),
                    row(
                      icon: Icons.favorite_outline,
                      title: l10n.supportAuthor,
                      subtitle: l10n.supportAuthorHint,
                      onTap: () => openPage((_) => const SupportScreen(inHandset: true)),
                    ),
                    divider(),
                    row(
                      icon: Icons.info_outline,
                      title: l10n.about,
                      trailing: FutureBuilder<PackageInfo>(
                        future: _packageInfo,
                        builder: (context, snap) {
                          final info = snap.data;
                          final ver = info == null
                              ? ''
                              : 'v${info.version}'
                                  '${info.buildNumber.isNotEmpty ? ' (${info.buildNumber})' : ''}';
                          return Text(
                            ver,
                            style:
                                const TextStyle(fontSize: 12, color: subColor),
                          );
                        },
                      ),
                    ),
                    divider(),
                    row(
                      icon: Icons.description_outlined,
                      title: l10n.userAgreementTitle,
                      subtitle: l10n.userAgreementHint,
                      onTap: () => openPage((_) => const UserAgreementScreen(inHandset: true)),
                    ),
                    if (s.isLoggedIn) divider(),
                    if (s.isLoggedIn)
                      row(
                        icon: Icons.restart_alt,
                        title: l10n.onboardingReRun,
                        onTap: () async {
                          final navigator = Navigator.of(context);
                          final rootNavigator =
                              Navigator.of(context, rootNavigator: true);
                          if (section == null) onClose();
                          final ok = await showDialog<bool>(
                            context: navigator.context,
                            builder: (ctx) => AlertDialog(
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
                          if (ok == true && rootNavigator.mounted) {
                            // 重跑向导是全应用流程，同样走根导航器（不留在卡片里）。
                            rootNavigator.push(
                              AppPageRoute(
                                  builder: (_) => const OnboardingScreen()),
                            );
                          }
                        },
                      ),
                    if (s.isLoggedIn) divider(),
                    if (s.isLoggedIn)
                      row(
                        icon: Icons.logout,
                        iconColor: Colors.red,
                        title: l10n.logout,
                        titleColor: Colors.red,
                        onTap: () async {
                          final navigator = Navigator.of(context, rootNavigator: true);
                          onClose();
                          await BackgroundPollingService.stop();
                          // FCM 离线推送注销（失败不影响登出）
                          try {
                            await FcmPushService.instance.unregister();
                          } catch (_) {}
                          await s.logout();
                          if (navigator.mounted) {
                            navigator.pushNamedAndRemoveUntil('/login', (route) => false);
                          }
                        },
                      ),
                  ]),
                  const SizedBox(height: 8),
                ]))));
  }

  Future<void> _checkConnection(BuildContext c, SettingsProvider s) async {
    final l10n = AppLocalizations.of(c)!;
    final messenger = ScaffoldMessenger.of(c);
    if (section == null) onClose();
    await s.testConnection();
    if (messenger.mounted) {
      messenger.showSnackBar(
        SnackBar(
            content:
                Text(s.isConnected ? l10n.connectSuccess : l10n.connectFail)),
      );
    }
  }

  void _editUrl(BuildContext c, SettingsProvider s) {
    final l10n = AppLocalizations.of(c)!;
    var ct = TextEditingController(text: s.serverUrl);
    showDialog(
        context: c,
        builder: (ctx) => AlertDialog(
              title: Text(l10n.serverAddress),
              content: TextField(
                  controller: ct,
                  decoration: const InputDecoration(
                      hintText: 'http://192.168.x.x:8000')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(l10n.cancel)),
                FilledButton(
                    onPressed: () {
                      s.setServerUrl(ct.text);
                      Navigator.pop(ctx);
                    },
                    child: Text(l10n.save)),
              ],
            )).then((_) => ct.dispose());
  }
}

/// 行图标：22px 图标置于 8px 圆角、主题色 0.08 透明度背景的容器内。
class _RowIcon extends StatelessWidget {
  const _RowIcon({required this.icon, this.color});

  final IconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 32,
      height: 32,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(icon, size: 22, color: color ?? scheme.primary),
    );
  }
}
