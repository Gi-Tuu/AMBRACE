
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../theme/tokens.dart';
import '../../theme/aurora_tokens.dart';
import '../../models/character.dart';
import '../../services/api_client.dart';
import '../../services/notification_service.dart';
import '../../services/notification_destination.dart';
import '../../utils/service_l10n.dart';
import '../../utils/beijing_time.dart';
import '../../global_keys.dart';
import '../../providers/chat_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/aurora_card.dart';
import '../../widgets/character_list_card.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/group_list_card.dart';
import '../character/character_settings_screen.dart';
import '../character/lorebook_screen.dart';
import '../character/memory_trace_screen.dart';
import '../character/world_settings_screen.dart';
import '../diary/diary_screen.dart';
import '../diary/my_diary_edit_screen.dart';
import '../diary/my_diary_screen.dart';
import '../diary/my_memos_screen.dart';
import '../agent/agent_runs_screen.dart';
import '../plugin/extensions_screen.dart';
import '../plugin/mcp_tools_screen.dart';
import '../plugin/wechat_bridge_secret_screen.dart';
import '../state/user_visual_state_screen.dart';
import '../memory/emotion_memory_screen.dart';
import '../memory/timeline_screen.dart';
import '../../features/character/character_edit_screen.dart';
import '../../features/character/relationship_screen.dart';
import 'identity_card_screen.dart';
import '../../features/chat/chat_group_chat_screen.dart';
import '../../features/chat/create_group_dialog.dart';
import '../../features/chat/chat_screen.dart';
import '../../features/chat/voice_call_screen.dart';
import '../../features/settings/douyin_approvals_screen.dart';
import '../../features/weave/weave_library_screen.dart';
import 'home_screen.dart';
import 'window_home.dart';
import 'pocket_phone_screen.dart';
import 'profile_screen.dart';
import 'room_object_route.dart';
import '../../widgets/home_drawer.dart' show HomeDrawer;
import '../phone/ai_interaction_screen.dart';
import '../social/moments_screen.dart';
import '../life/life_home_screen.dart';
import '../life/home_visual_screen.dart';
import '../memory/memory_book_screen.dart';
import "package:ai_companion/widgets/app_page_route.dart";
import '../../widgets/shimmer.dart';
import 'package:ai_companion/l10n/app_localizations.dart';


class CharacterListScreen extends StatefulWidget {
  const CharacterListScreen({super.key, this.asHome = false});

  final bool asHome;

  @override
  State<CharacterListScreen> createState() => _CharacterListScreenState();
}

class _CharacterListScreenState extends State<CharacterListScreen>
    with RouteAware, AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  List<AICharacter> _characters = [];
  List<Map<String, dynamic>> _groups = [];
  bool _loading = true;
  bool _loadError = false; // 加载失败标记（区别于真空列表）
  String _query = '';
  bool _showFriends = false;
  int? _deskFriendId;
  final _windowHome = GlobalKey<WindowHomeState>();
  int? _lifeFriendId;
  int? _lifePreviewFor;
  int _lifePreviewRequest = 0;
  bool _lifeLoading = false;
  Map<String, List<LifeBubbleEntry>> _lifeEntries = const {};
  bool _openingNotification = false;

  final _searchFocus = FocusNode();
  // B2 列表入场动效：只在首次加载/重试成功后播一次，下拉刷新不重播
  bool _entrancePlayed = false;
  bool _entranceActive = false;
  Timer? _entranceEndTimer;

  List<AICharacter> get _filtered => _query.isEmpty
      ? _characters
      : _characters
          .where((c) => c.name.toLowerCase().contains(_query.toLowerCase()))
          .toList();

  List<Map<String, dynamic>> get _filteredGroups {
    bool matchGroup(Map<String, dynamic> g) {
      if (_query.isEmpty) return true;
      final name = (g['name'] as String? ?? '').toLowerCase();
      final members = ((g['members'] as List?) ?? const [])
          .map((m) => (m as Map)['name']?.toString().toLowerCase() ?? '')
          .join(' ');
      return name.contains(_query.toLowerCase()) || members.contains(_query.toLowerCase());
    }
    return _groups.where(matchGroup).toList();
  }

  @override
  void initState() {
    super.initState();
    NotificationService().setActiveScreen(ActiveScreen.characterList);
    _loadCharacters();
    _loadGroups();
    NotificationService().addListener(_onUnreadChanged);
    if (widget.asHome) {
      NotificationDestination.pending.addListener(_scheduleNotification);
      _scheduleNotification();
    }
    DouyinApprovalBadge.refresh();
    _searchFocus.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) appRouteObserver.subscribe(this, route);
  }

  @override
  void didPush() {
    NotificationService().setActiveScreen(ActiveScreen.characterList);
  }

  @override
  void didPopNext() {
    // 从聊天页/其他页面返回好友列表时恢复抑制
    NotificationService().setActiveScreen(ActiveScreen.characterList);
  }

  void _onUnreadChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadCharacters() async {
    final api = ApiClient();
    try {
      final chars = await api.getCharacters();
      if (!mounted) return;
      setState(() {
        _characters = chars;
        _loading = false;
        _loadError = false; // 加载成功，清除错误标记
        _maybeStartEntrance();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = true; // 标记加载失败
      });
      final l10n = AppLocalizations.of(context)!;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.charListLoadFailed)),
      );
    }
  }

  /// 下拉/重试：好友 + 群一并刷新。
  Future<void> _loadAll() async {
    await Future.wait([_loadCharacters(), _loadGroups()]);
  }

  Future<void> _loadGroups() async {
    final api = ApiClient();
    try {
      final groups = await api.getChatGroups();
      if (!mounted) return;
      setState(() => _groups = groups);
    } catch (_) {
      // 群加载失败不阻塞好友列表；静默（好友列表自身已有错误态）
    }
  }

  /// 首次加载/重试成功后开启一次错峰入场；下拉刷新不重播。
  /// reduceMotion（或系统 disableAnimations）时不开启。
  void _maybeStartEntrance() {
    if (_entrancePlayed) return;
    _entrancePlayed = true;
    final settings = context.read<SettingsProvider>();
    final disableAnimations =
        settings.reduceMotion || MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) return;
    _entranceActive = true;
    _entranceEndTimer?.cancel();
    _entranceEndTimer = Timer(
      AppMotion.normal +
          const Duration(milliseconds: StaggeredEntrance.staggerMs * StaggeredEntrance.maxItems),
      () {
        if (mounted) setState(() => _entranceActive = false);
      },
    );
  }

  Future<void> _createCharacter({bool inRoom = false}) async {
    final Object? result = inRoom
        ? await showRoomObject(
            context,
            paper: false,
            builder: (_) => const CharacterEditScreen(),
          )
        : await Navigator.push(
            context,
            AppPageRoute(builder: (_) => const CharacterEditScreen()),
          );
    if (result == true && mounted) await _loadCharacters();
  }

  /// #16/#17 右上角工具箱：总织库 / 抖音批准请求（带红点）/ 创建好友。
  Widget _buildToolbox(
    BuildContext context, AppLocalizations l10n, {required bool inRoom}
  ) {
    return ValueListenableBuilder<int>(
      valueListenable: DouyinApprovalBadge.count,
      builder: (context, count, _) {
        PopupMenuItem<String> item(
            String value, IconData icon, String label) {
          return PopupMenuItem<String>(
            value: value,
            child: Row(children: [
              Icon(icon, size: 19, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 12),
              Expanded(child: Text(label)),
            ]),
          );
        }

        return PopupMenuButton<String>(
          tooltip: l10n.toolboxTitle,
          position: PopupMenuPosition.under,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          icon: Stack(
            clipBehavior: Clip.none,
            children: [
              const Icon(Icons.apps_rounded),
              if (count > 0)
                Positioned(
                  right: -4,
                  top: -4,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    constraints:
                        const BoxConstraints(minWidth: 14, minHeight: 14),
                    decoration: const BoxDecoration(
                        color: AppColors.error, shape: BoxShape.circle),
                    child: Text(
                      '$count',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 8, color: Colors.white, height: 1),
                    ),
                  ),
                ),
            ],
          ),
          onSelected: (value) async {
            switch (value) {
              case 'douyin':
                await showRoomObject(context, paper: false, handset: true,
                  builder: (_) => const DouyinApprovalsScreen(inHandset: true));
                DouyinApprovalBadge.refresh();
                break;
              case 'create_group':
                final created = await showCreateGroupDialog(context);
                if (created == true) _loadGroups();
                break;
              case 'create':
                _createCharacter();
                break;
            }
          },
          itemBuilder: (_) => [
            item('douyin', Icons.mail_outline,
                count > 0 ? '${l10n.dyApprovalsTitle} ($count)' : l10n.dyApprovalsTitle),
            if (!inRoom) ...[
              item('create_group', Icons.group_add_outlined, l10n.createGroup),
              item('create', Icons.person_add_alt_1, l10n.createFriend),
            ],
          ],
        );
      },
    );
  }

  /// 书柜工具盒（2026-11-29）：扩展与市场、MCP 工具、渠道桥接的快捷入口。
  Future<void> _openShelfToolbox() async {
    final l10n = AppLocalizations.of(context)!;
    final entries = <(IconData, String, WidgetBuilder, bool)>[
      (Icons.extension_outlined, l10n.extensions,
        (_) => const ExtensionsScreen(inHandset: true), true),
      (Icons.hub_outlined, l10n.mcpToolsTitle,
        (_) => const MCPToolsScreen(inHandset: true), false),
      (Icons.key_outlined, l10n.channelSecretTitle,
        (_) => const WechatBridgeSecretScreen(inHandset: true), false),
    ];
    final destination = await showDialog<(WidgetBuilder, bool)>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(l10n.shelfToolbox),
        children: [
          for (final (icon, label, builder, nested) in entries)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogContext).pop((builder, nested)),
              child: Row(
                children: [
                  Icon(icon),
                  const SizedBox(width: 12),
                  Expanded(child: Text(label)),
                ],
              ),
            ),
        ],
      ),
    );
    if (destination == null || !mounted) return;
    final (builder, nested) = destination;
    await showRoomObject(context, paper: false, handset: nested, builder: builder);
  }

  /// 书柜记录夹（2026-11-29）：代理运行与诊断的快捷入口。
  Future<void> _openShelfRecords() async {
    if (!mounted) return;
    await showRoomObject(
      context,
      paper: false,
      builder: (_) => const AgentRunsScreen(inHandset: true),
    );
  }

  /// 桌面化妆品热点＝个人描述／我的状态／关系三入口（原编辑资料页已移除）。
  Future<void> _openMyStateFromRoom() async {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    await showRoomObject(context, paper: true, handset: false, builder: (_) {
      return Material(
        type: MaterialType.transparency,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xfff5e7d1),
            borderRadius: BorderRadius.circular(14),
            boxShadow: const [
              BoxShadow(color: Color(0x552a1c0d), blurRadius: 12, offset: Offset(0, 4)),
            ],
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(l10n.profileBio),
            onTap: () => Navigator.push(context, AppPageRoute(
                builder: (_) => const PersonalBioScreen())),
          ),
          ListTile(
            leading: const Icon(Icons.donut_large_outlined),
            title: Text(l10n.profileMyState),
            onTap: () => Navigator.push(context, AppPageRoute(
                builder: (_) => const UserVisualStateScreen(inHandset: true))),
          ),
          ListTile(
            leading: const Icon(Icons.favorite_outline),
            title: Text(l10n.goalTypeRelationship),
            onTap: () => Navigator.push(context, AppPageRoute(
                builder: (_) => const RelationshipScreen(inHandset: true))),
          ),
        ]),
        ),
      );
    });
  }

  Future<void> _writeInBedsideJournal(String entry) async {
    if (entry == 'memo') {
      await showMemoEditor(context);
    } else if (entry == 'diary') {
      await showRoomObject(context, paper: false, handset: false,
          builder: (_) => const MyDiaryEditScreen(inHandset: true));
    }
  }

  /// 床头手账（2026-11-29）：用户自己的日记/备忘/状态快捷入口，非全屏卡片呈现。
  Future<void> _openBedsideJournal() async {
    final l10n = AppLocalizations.of(context)!;
    final entries = <(IconData, String, WidgetBuilder, bool)>[
      (Icons.menu_book_outlined, l10n.myDiary,
        (_) => const MyDiaryScreen(inHandset: true), true),
      (Icons.sticky_note_2_outlined, l10n.profileMyMemos,
        (_) => const MyMemosScreen(inHandset: true), false),
    ];
    final destination = await showDialog<(WidgetBuilder, bool)>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(l10n.profileMySpace),
        children: [
          for (final (icon, label, builder, nested) in entries)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogContext).pop((builder, nested)),
              child: Row(
                children: [
                  Icon(icon),
                  const SizedBox(width: 12),
                  Expanded(child: Text(label)),
                ],
              ),
            ),
        ],
      ),
    );
    if (destination == null || !mounted) return;
    final (builder, nested) = destination;
    await showRoomObject(context, paper: false, handset: nested, builder: builder);
  }

  /// 桌面书本、信纸背面与降级弹窗共用条目名称。
  /// nested＝内嵌 Navigator 容器（仅限有二级 push 的页面：记忆详情/织网画布/日记编辑/
  /// 角色设置），且容器根页须传 inHandset 隐藏死返回箭头（见 showRoomObject 文档）；
  /// 无二级 push 的页面走纯卡片，返回箭头直接关闭卡片；编辑好友在根页 pop(true) 带回
  /// 刷新结果，纯卡片。
  List<(String, IconData, String, WidgetBuilder, bool)> _memoryEntries(
      AICharacter friend) {
    final l10n = AppLocalizations.of(context)!;
    return <(String, IconData, String, WidgetBuilder, bool)>[
      ('memories', Icons.auto_stories_outlined, l10n.memoryBook, (_) => MemoryBookScreen(
        characterId: friend.id, characterName: friend.name, inHandset: true,
      ), true),
      ('diary', Icons.book_outlined, l10n.diary, (_) => DiaryScreen(
        characterId: friend.id, characterName: friend.name, inHandset: true,
      ), false),
      ('timeline', Icons.timeline_outlined, l10n.timeline, (_) => TimelineScreen(
        characterId: friend.id, characterName: friend.name, inHandset: true,
      ), false),
      ('weave', Icons.blur_circular, l10n.weaveLibraryTitle, (_) =>
        WeaveLibraryScreen(initialCharacterId: friend.id, inHandset: true), true),
      ('lorebook', Icons.public, l10n.lorebookTitle, (_) =>
        LorebookScreen(characterId: friend.id, inHandset: true), false),
      ('world', Icons.language, l10n.worldFactsTitle, (_) =>
        WorldSettingsScreen(characterId: friend.id, inHandset: true), false),
      ('emotion', Icons.psychology_alt_outlined, l10n.stateEmotionMemory, (_) =>
        EmotionMemoryScreen(
            characterId: friend.id, characterName: friend.name, inHandset: true),
        false),
      ('trace', Icons.memory, l10n.memoryTraceTitle, (_) =>
        MemoryTraceScreen(
            characterId: friend.id, characterName: friend.name, inHandset: true),
        false),
      ('settings', Icons.settings_outlined, l10n.charSettings, (_) => CharacterSettingsScreen(
        characterId: friend.id, characterName: friend.name, inHandset: true,
      ), true),
      ('edit', Icons.edit_outlined, l10n.editFriend, (_) =>
        CharacterEditScreen(character: friend), false),
    ];
  }

  /// 茶杯近景（2026-12-01）：水汽上按茶包 tab 展示条目预览，换好友时重拉。
  void _ensureLifePreview(AICharacter? friend) {
    if (_lifePreviewFor == friend?.id) return;
    _lifePreviewFor = friend?.id;
    _lifeEntries = const {};
    _lifeLoading = friend != null;
    final request = ++_lifePreviewRequest;
    if (friend != null) {
      unawaited(_loadLifePreview(friend, AppLocalizations.of(context)!, request));
    }
  }

  Future<void> _loadLifePreview(
      AICharacter friend, AppLocalizations l10n, int request) async {
    final api = ApiClient();
    Future<List<Map<String, dynamic>>> available(
        Future<List<Map<String, dynamic>>> request) async {
      try {
        return await request;
      } catch (_) {
        return [];
      }
    }

    final results = await Future.wait([
      available(api.getLifeTimeline(characterId: friend.id, limit: 8)),
      available(api.getLifeInterests(friend.id)),
      available(api.getLifeGoals(friend.id)),
      available(api.getLifeArtifacts(characterId: friend.id, limit: 8)),
    ]);
    if (!mounted || request != _lifePreviewRequest) return;

    String text(Object? value) => value is String ? value.trim() : '';
    String caption(Iterable<String> parts) =>
        parts.where((part) => part.isNotEmpty).join(' · ');
    const empty = '';
    final lifeTypes = {
      'reflection': l10n.lifeTypeReflection,
      'note': l10n.lifeTypeNote,
      'interest': l10n.lifeTypeInterest,
      'goal': l10n.lifeTypeGoal,
    };
    final artifactTypes = {
      'text': l10n.artifactText,
      'image': l10n.artifactImage,
      'note': l10n.artifactNote,
    };
    final goalStatus = {
      'active': l10n.goalActive,
      'completed': l10n.goalCompleted,
      'failed': l10n.goalFailed,
    };

    LifeBubbleEntry timeline(Map<String, dynamic> item) {
      final body = text(item['content']);
      return (label: body, body: body,
        caption: caption([lifeTypes[item['sub_type']] ?? l10n.lifeTypeLife,
          formatBeijingTime(text(item['created_at']))]),
        imageUrl: empty, progress: null);
    }

    LifeBubbleEntry interest(Map<String, dynamic> item) {
      final level = item['level'];
      return (label: text(item['name']), body: empty,
        caption: caption([l10n.lifeTypeInterest, if (level is num) '$level']),
        imageUrl: empty, progress: null);
    }

    LifeBubbleEntry goal(Map<String, dynamic> item) {
      final value = item['progress'];
      final total = item['progress_total'];
      final hasProgress = value is num && total is num && total > 0;
      return (label: text(item['title']), body: text(item['description']),
        caption: caption([l10n.lifeTypeGoal, goalStatus[item['status']] ?? empty,
          if (hasProgress) '$value / $total']),
        imageUrl: empty,
        progress: hasProgress ? (value / total).clamp(0, 1).toDouble() : null);
    }

    LifeBubbleEntry artifact(Map<String, dynamic> item) {
      final raw = text(item['content_url']);
      final uri = raw.isEmpty ? null : Uri.tryParse(api.resolveUrl(raw));
      final image = uri != null && uri.hasAuthority && uri.userInfo.isEmpty &&
          (uri.scheme == 'https' || uri.scheme == 'http') ? uri.toString() : empty;
      final body = text(item['content_text']);
      final title = text(item['title']);
      final kind = artifactTypes[item['type']] ?? l10n.artifactsTab;
      return (label: title.isNotEmpty ? title : body.isNotEmpty ? body : kind,
        body: body, caption: caption([kind, formatBeijingTime(text(item['created_at']))]),
        imageUrl: image, progress: null);
    }

    final entries = {
      'timeline': results[0].map(timeline),
      'profile': [...results[1].take(4).map(interest), ...results[2].take(4).map(goal)],
      'artifacts': results[3].map(artifact),
    };
    setState(() {
      _lifeLoading = false;
      _lifeEntries = {
        for (final entry in entries.entries)
          entry.key: entry.value.where((item) => item.label.isNotEmpty).toList(),
      };
    });
  }

  /// 镜子直连相册（2026-12-01 三批）：点镜子直接选图换头像，不再进中间近景 UI。
  Future<void> _changeAvatarDirect() async {
    await changeAvatarFromGallery(context);
  }

  void _updateLetterProfile(AICharacter profile) {
    if (!mounted) return;
    final index = _characters.indexWhere((item) => item.id == profile.id);
    if (index >= 0) setState(() => _characters[index] = profile);
  }

  void _closeDeletedLetter(BuildContext letterContext, int id) {
    Navigator.of(letterContext, rootNavigator: true).pop();
    if (!mounted) return;
    setState(() {
      _characters.removeWhere((item) => item.id == id);
      if (_deskFriendId == id) _deskFriendId = null;
    });
    _loadCharacters();
  }

  /// 信纸背面和阁楼望远镜沿用独立路由。
  Future<void> _openMemoryEntry(String key, AICharacter friend) async {
    final entry =
        _memoryEntries(friend).where((item) => item.$1 == key).firstOrNull;
    if (entry == null || !mounted) return;
    await showRoomObject(context,
        paper: true, handset: entry.$5, builder: entry.$4);
    if (mounted) _loadCharacters();
  }

  /// 降级路径（无 WebView）：书本近景不可用时仍用弹窗选条目。
  Future<void> _openRoomBook(AICharacter friend) async {
    final l10n = AppLocalizations.of(context)!;
    final entries = _memoryEntries(friend);
    final destination = await showDialog<(WidgetBuilder, bool)>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(l10n.memoryBookTitle(friend.name)),
        children: [
          for (final (_, icon, label, builder, nested) in entries)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogContext).pop((builder, nested)),
              child: Row(
                children: [
                  Icon(icon),
                  const SizedBox(width: 12),
                  Expanded(child: Text(label)),
                ],
              ),
            ),
        ],
      ),
    );
    if (destination == null || !mounted) return;
    final (builder, nested) = destination;
    await showRoomObject(context, paper: false, handset: nested, builder: builder);
    if (mounted) _loadCharacters();
  }

  void _scheduleNotification() {
    if (_openingNotification || NotificationDestination.pending.value == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_openNotification());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _openNotification() async {
    final destination = NotificationDestination.pending.value;
    if (_openingNotification || destination == null) return;
    _openingNotification = true;
    NotificationDestination.pending.value = null;
    final settings = context.read<SettingsProvider>();
    final token = settings.token;
    final l10n = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).languageCode;

    try {
      switch (destination.target) {
        case NotificationTarget.letter:
          final id = destination.id!;
          if (NotificationService().isViewingChat(id)) return;
          final friends = await ApiClient().getCharacters();
          if (!mounted || settings.token != token) return;
          final friend = friends.where((item) => item.id == id).firstOrNull;
          if (friend == null) {
            _showNotificationMessage(ServiceL10n(locale).charNotFoundOrDeleted);
            return;
          }
          final openBook = await showRoomObject(
            context, paper: true, handset: true,
            builder: (letterContext) => ChangeNotifierProvider(
              create: (_) => ChatProvider()
                ..setLocaleCode(locale)
                ..setCharacter(friend),
              child: ChatScreen(asLetter: true,
                  onMemoryEntry: (key) => _openMemoryEntry(key, friend),
                  onOpenMemoryBook: () => Navigator.of(letterContext, rootNavigator: true).pop(true),
                  onLetterProfileChanged: _updateLetterProfile,
                  onLetterDeleted: () => _closeDeletedLetter(letterContext, friend.id),
                  onOpenLetterPhone: () => _openPocket(null, initialPhoneCharacter: friend)),
            ),
          );
          if (openBook == true && mounted) {
            final room = _windowHome.currentState;
            if (room != null) {
              await room.openMemoryBookFor(friend.id);
            } else {
              await _openRoomBook(friend);
            }
          }
        case NotificationTarget.group:
          final groups = await ApiClient().getChatGroups();
          if (!mounted || settings.token != token) return;
          final group = groups.where((item) => item['id'] == destination.id).firstOrNull;
          if (group == null) {
            _showNotificationMessage(l10n.noChats);
            return;
          }
          setState(() => _groups = groups);
          await showRoomObject(
            context, paper: false, handset: true,
            builder: (_) => _handsetGroup(group, l10n),
          );
        case NotificationTarget.approvals:
          await showRoomObject(
            context, paper: false, handset: true,
            builder: (_) => const DouyinApprovalsScreen(inHandset: true),
          );
      }
    } catch (_) {
      if (mounted && settings.token == token) {
        _showNotificationMessage(l10n.connectFailed);
      }
    } finally {
      _openingNotification = false;
      if (mounted) _scheduleNotification();
    }
  }

  void _showNotificationMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _handsetGroup(
    Map<String, dynamic> group,
    AppLocalizations l10n, {
    VoidCallback? onDeleted,
  }) {
    return ChatGroupChatScreen(
      groupId: group['id'] as int,
      groupName: group['name'] as String? ?? l10n.groupTitle,
      inHandset: true,
      onDelete: () async {
        final deleted = await _deleteGroup(group, l10n);
        if (deleted) onDeleted?.call();
        return deleted;
      },
    );
  }

  Widget _pocketCallPage({AICharacter? preferred}) {
    final contacts = [
      if (preferred != null) preferred,
      ..._characters.where((item) => item.id != preferred?.id),
    ];
    return _PocketCallPage(contacts: contacts);
  }

  Future<void> _openPocket(Rect? face, {AICharacter? initialPhoneCharacter}) async {
    await showRoomObject(
      context,
      paper: false,
      handset: true,
      face: face,
      builder: (phoneContext) {
        final navigator = Navigator.of(phoneContext);
        if (initialPhoneCharacter != null) return _pocketCallPage(preferred: initialPhoneCharacter);
        return PocketPhoneScreen(
          onPhone: () => navigator.push(AppPageRoute(builder: (_) => _pocketCallPage())),
          onShared: () => navigator.push(
            AppPageRoute(builder: (_) => const AiInteractionScreen(inHandset: true)),
          ),
          onApproval: () => navigator.push(
            AppPageRoute(builder: (_) => const DouyinApprovalsScreen(inHandset: true)),
          ),
          onMoments: () => navigator.push(
            AppPageRoute(builder: (_) => const MomentsScreen(fromPocket: true)),
          ),
          onGroups: () => navigator.push(
            AppPageRoute(builder: (_) => StatefulBuilder(builder: (context, refresh) {
              final l10n = AppLocalizations.of(context)!;
              return Scaffold(
                appBar: AppBar(
                  automaticallyImplyLeading: false,
                  title: Text(l10n.groupTitle),
                  actions: [
                    IconButton(
                      tooltip: l10n.createGroup,
                      icon: const Icon(Icons.group_add_outlined),
                      onPressed: () async {
                        if (await showCreateGroupDialog(context) != true) return;
                        await _loadGroups();
                        if (context.mounted) refresh(() {});
                      },
                    ),
                  ],
                ),
                body: _groups.isEmpty
                    ? Center(child: Text(l10n.noChats))
                    : ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          for (final group in _groups)
                            if (group['id'] is int)
                              ListTile(
                                leading: const Icon(Icons.forum_outlined),
                                title: Text(group['name'] as String? ?? l10n.groupTitle),
                                onTap: () => navigator.push(
                                  AppPageRoute(
                                    builder: (_) => _handsetGroup(
                                      group, l10n,
                                      onDeleted: () {
                                        if (context.mounted) refresh(() {});
                                      },
                                    ),
                                  ),
                                ),
                              ),
                        ],
                      ),
              );
            })),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    super.build(context);
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final showRoom = widget.asHome && !_showFriends && !_loading && (!_loadError || _characters.isNotEmpty);
    final friend = showRoom && _characters.isNotEmpty
        ? _characters.firstWhere((c) => c.id == _deskFriendId, orElse: () => _characters.first)
        : null;
    final lifeFriend = showRoom
        ? _characters.where((item) => item.id == _lifeFriendId).firstOrNull ?? friend
        : null;
    _ensureLifePreview(lifeFriend);

    final unread = NotificationService().unreadCounts;
    return Scaffold(
      appBar: showRoom
          ? null
          : AppBar(
              leading: IconButton(icon: const Icon(Icons.menu), onPressed: () => AppDrawerController.toggle(), tooltip: l10n.menu),
              title: Text(widget.asHome ? l10n.windowHomeTitle : l10n.aiFriendTitle),
              actions: [
                if (widget.asHome && _characters.isNotEmpty)
                  IconButton(
                    tooltip: l10n.windowHomeTitle,
                    onPressed: () => setState(() => _showFriends = !_showFriends),
                    icon: const Icon(Icons.weekend_outlined),
                  ),
                _buildToolbox(context, l10n, inRoom: false),
              ],
              // Aurora 玻璃顶栏：半透明背景 + 0.5px 描边（不加模糊，底栏已占 1 个 BackdropFilter）
              backgroundColor: isDark
                  ? Colors.black.withValues(alpha: 0.30)
                  : Colors.white.withValues(alpha: 0.55),
              elevation: 0,
              scrolledUnderElevation: 0,
              surfaceTintColor: Colors.transparent,
              shape: Border(
                bottom: BorderSide(
                  color: isDark
                      ? Colors.white.withValues(alpha: AppGlass.borderAlpha)
                      : Colors.black.withValues(alpha: AppGlass.borderAlpha),
                  width: 0.5,
                ),
              ),
              titleTextStyle: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: scheme.onSurface,
              ),
            ),
      body: showRoom
          ? WindowHome(
                key: _windowHome,
                letters: [
                  for (final character in _characters)
                    (id: character.id, name: character.name, unread: unread[character.id] ?? 0),
                ],
                onCreateFriend: () => _createCharacter(inRoom: true),
                onFriendCreated: _loadCharacters,
                onJournal: _openBedsideJournal,
                onJournalEntry: _writeInBedsideJournal,
                onMyState: _openMyStateFromRoom,
                onToolbox: _openShelfToolbox,
                onAvatar: _changeAvatarDirect,
                onRecords: _openShelfRecords,
                onChat: (characterId) async {
                  final index = _characters.indexWhere((item) => item.id == characterId);
                  if (index < 0) return false;
                  final opened = _characters[index];
                  setState(() => _deskFriendId = characterId);
                  context.read<ChatProvider>().setCharacter(opened);
                  final result = await showRoomObject(context, paper: true, handset: true,
                    face: _windowHome.currentState?.letterFace(),
                    builder: (letterContext) => ChatScreen(asLetter: true,
                      onMemoryEntry: (key) {
                        final current = _characters.where((item) => item.id == characterId).firstOrNull;
                        _openMemoryEntry(key, current ?? opened);
                      },
                      onOpenMemoryBook: () => Navigator.of(letterContext, rootNavigator: true).pop(true),
                      onLetterProfileChanged: _updateLetterProfile,
                      onLetterDeleted: () => _closeDeletedLetter(letterContext, characterId),
                      onFlipLetter: _windowHome.currentState?.hasPhysicalLetter == true
                          ? _windowHome.currentState!.flipLetter : null,
                      onOpenLetterPhone: () => _openPocket(null, initialPhoneCharacter: opened),
                    ),
                  );
                  return result == true;
                },
                bookDefaultFriend: friend?.id,
                onMemory: (id) async {
                  final selected = _characters.where((item) => item.id == id).firstOrNull;
                  if (selected != null) await _openRoomBook(selected);
                },
                memoryEntries: friend == null
                    ? const []
                    : [
                        for (final entry in _memoryEntries(friend))
                          (key: entry.$1, label: entry.$3),
                      ],
                onMemoryEntry: friend == null
                    ? null
                    : (key) => _openMemoryEntry(key, friend),
                lifeTabs: [
                  (key: 'timeline', label: l10n.aiLife),
                  (key: 'profile', label: l10n.interestsGoalsTab),
                  (key: 'artifacts', label: l10n.artifactsTab),
                ],
                lifeFriendId: lifeFriend?.id,
                lifeLoading: _lifeLoading,
                onLifeFriend: (id) => setState(() => _lifeFriendId = id),
                lifeEntries: _lifeEntries,
                lifeEmpty: {
                  'timeline': l10n.noLifeRecords,
                  'profile': l10n.noInterests,
                  'artifacts': l10n.noArtifacts,
                },
                onLife: lifeFriend == null ? null : () => showRoomObject(
                  context,
                  paper: false,
                  handset: true,
                  builder: (_) => LifeHomeScreen(
                    characterId: lifeFriend.id, characterName: lifeFriend.name,
                    inHandset: true,
                  ),
                ),
                onRoom: (id) => Navigator.of(context).push<void>(
                  AppPageRoute(builder: (_) => HomeVisualScreen(initialRoomId: id)),
                ),
                onOpenSettings: AppDrawerController.toggle,
                onPocket: _openPocket,
                onSetting: (key) {
                  final section = switch (key) {
                    'experience' => l10n.groupExperience,
                    'system' => l10n.groupSystem,
                    _ => l10n.groupAbout,
                  };
                  showRoomObject(context, paper: false, handset: true, builder: (context) =>
                    HomeDrawer(settings: context.watch<SettingsProvider>(),
                      section: section, onClose: Navigator.of(context).pop));
                },
                onProfile: () => showRoomObject(
                  context,
                  paper: true, handset: false,
                  builder: (_) => const IdentityCardScreen(),
                ),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.xs, AppSpacing.sm, AppSpacing.xxs),
                  child: AnimatedContainer(
                    key: const Key('searchBox'),
                    duration: _searchFocus.hasFocus ? AppMotion.fast : Duration.zero,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _searchFocus.hasFocus
                            ? scheme.primary
                            : Colors.transparent,
                        width: 1.5,
                      ),
                    ),
                    child: TextField(
                      key: const Key('searchField'),
                      focusNode: _searchFocus,
                      onChanged: (v) => setState(() => _query = v.trim()),
                      decoration: InputDecoration(
                        hintText: l10n.searchAiFriend,
                        prefixIcon: const Icon(Icons.search, size: 20),
                        isDense: true,
                        filled: true,
                        fillColor: scheme.surface,
                        contentPadding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: _loading
                      ? const CharacterListSkeleton()
                      : RefreshIndicator(
                          onRefresh: _loadAll, // 下拉同时刷新好友与群
                          child: (_characters.isEmpty && _filteredGroups.isEmpty)
                              ? _buildEmptyState(l10n)
                              : _buildUnifiedList(l10n),
                        ),
                )
              ],
            ),
    );
  }

  /// 空状态/错误状态（EmptyState 统一渲染；包在 ListView 里保证可下拉刷新）
  Widget _buildEmptyState(AppLocalizations l10n) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(height: MediaQuery.of(context).size.height * 0.22),
        EmptyState(
          icon: _loadError ? Icons.cloud_off_rounded : Icons.people_outline_rounded,
          title: _loadError ? l10n.loadFailedCheckServer : l10n.noAiFriend,
          action: _loadError
              ? TextButton.icon(
                  onPressed: _loadAll,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(l10n.retry),
                )
              : null,
        ),
      ],
    );
  }

  /// 群聊卡 + 好友卡同构混排（同一 ListView，不再有独立置顶层）。
  Widget _buildUnifiedList(AppLocalizations l10n) {
    final groups = _filteredGroups;
    final chars = _filtered;
    if (_query.isNotEmpty && groups.isEmpty && chars.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(height: MediaQuery.of(context).size.height * 0.22),
          EmptyState(icon: Icons.search_off_rounded, title: l10n.noMatchingFriend),
        ],
      );
    }

    // 默认顺序：群在前、好友在后（群通常很少）。如想好友在前，交换两个 for 的顺序即可。
    final groupCount = groups.length;
    final total = groupCount + chars.length;
    // 好友加载失败但有群时，列表顶部补一条可点重试的错误条，避免错误态被群列表掩盖。
    final showErrorBanner = _loadError && chars.isEmpty;
    final bannerCount = showErrorBanner ? 1 : 0;

    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.xxs, AppSpacing.sm, 96),
      itemCount: total + bannerCount,
      itemBuilder: (context, index) {
        if (showErrorBanner && index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: AuroraCard(
              onTap: _loadAll,
              child: Row(children: [
                Icon(Icons.cloud_off_rounded, size: 18, color: Theme.of(context).colorScheme.error),
                const SizedBox(width: 8),
                Expanded(child: Text(l10n.loadFailedCheckServer, style: const TextStyle(fontSize: 13))),
                Icon(Icons.refresh_rounded, size: 18, color: Theme.of(context).colorScheme.primary),
              ]),
            ),
          );
        }
        final i = index - bannerCount;
        if (i < groupCount) {
          final g = groups[i];
          final name = g['name'] as String? ?? l10n.groupTitle;
          final subtitle = ((g['members'] as List?) ?? const [])
              .map((m) => (m as Map)['name']?.toString() ?? '')
              .where((s) => s.isNotEmpty)
              .join(l10n.sepList);
          return Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: StaggeredEntrance(
              index: i,
              enabled: _entranceActive,
              child: GroupListCard(
                name: name,
                subtitle: subtitle,
                onTap: () => Navigator.push(
                  context,
                  AppPageRoute(
                    builder: (_) => ChatGroupChatScreen(
                      groupId: g['id'] as int,
                      groupName: name,
                      inHandset: true,
                    ),
                  ),
                ),
                onLongPress: () => _deleteGroup(g, l10n),
              ),
            ),
          );
        }

        final char = chars[i - groupCount];
        final unread = NotificationService().unreadCounts[char.id];
        return Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
          child: StaggeredEntrance(
            index: i,
            enabled: _entranceActive,
            child: CharacterListCard(
              character: char,
              unread: unread,
              onTap: () async {
                context.read<ChatProvider>().setCharacter(char);
                await Future.delayed(const Duration(milliseconds: 200));
                if (context.mounted) {
                  Navigator.push(
                    context,
                    AppPageRoute(builder: (_) => const ChatScreen()),
                  );
                }
              },
              onLongPress: () async {
                final result = await Navigator.push(
                  context,
                  AppPageRoute(builder: (_) => CharacterEditScreen(character: char)),
                );
                if (result == true) _loadCharacters();
              },
            ),
          ),
        );
      },
    );
  }

  /// 长按群卡：删除群（替代原群管理列表页的删除入口）。
  Future<bool> _deleteGroup(Map<String, dynamic> g, AppLocalizations l10n) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.deleteGroup),
        content: Text(l10n.deleteGroupConfirm),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.delete)),
        ],
      ),
    );
    if (ok != true) return false;
    try {
      await ApiClient().deleteChatGroup(g['id'] as int);
      await _loadGroups();
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.deleteFailed)),
        );
      }
      return false;
    }
  }


  @override
  void dispose() {
    _entranceEndTimer?.cancel();
    _searchFocus.dispose();
    appRouteObserver.unsubscribe(this);
    NotificationService().removeListener(_onUnreadChanged);
    if (widget.asHome) {
      NotificationDestination.pending.removeListener(_scheduleNotification);
    }
    NotificationService().setActiveScreen(ActiveScreen.other);
    super.dispose();
  }
}

class _PocketCallPage extends StatefulWidget {
  const _PocketCallPage({required this.contacts});
  final List<AICharacter> contacts;

  @override
  State<_PocketCallPage> createState() => _PocketCallPageState();
}

class _PocketCallPageState extends State<_PocketCallPage> {
  bool _connecting = false;

  Future<void> _call(AICharacter character) async {
    if (_connecting) return;
    final l10n = AppLocalizations.of(context)!;
    final api = ApiClient();
    setState(() => _connecting = true);
    try {
      final data = await api.createSession(character.id);
      if (!mounted) return;
      final session = (data['id'] ?? data['session_id']) as int;
      await Navigator.of(context, rootNavigator: true).push(AppPageRoute(builder: (_) =>
        VoiceCallScreen(baseUrl: api.baseUrl, token: api.token, sessionId: session, character: character)));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.voiceCallFailed)));
      }
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.letterPhone), automaticallyImplyLeading: false),
      body: widget.contacts.isEmpty
          ? Center(child: Text(l10n.chooseFriendFirst))
          : ListView(
              children: [
                for (final contact in widget.contacts)
                  ListTile(
                    title: Text(contact.name),
                    trailing: IconButton(
                      tooltip: l10n.voiceCallTitle,
                      icon: const Icon(Icons.phone_outlined),
                      onPressed: _connecting ? null : () => _call(contact),
                    ),
                  ),
              ],
            ),
    );
  }
}
