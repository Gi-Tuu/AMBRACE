
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../models/character.dart';
import '../../services/api_client.dart';
import '../../services/notification_service.dart';
import '../../services/notification_destination.dart';
import '../../utils/service_l10n.dart';
import '../../utils/beijing_time.dart';
import '../../global_keys.dart';
import '../../providers/chat_provider.dart';
import '../../providers/settings_provider.dart';
import '../character/character_settings_screen.dart';
import '../character/memory_trace_screen.dart';
import '../character/world_settings_screen.dart';
import '../../widgets/agreement_scroll_sheet.dart';
import '../diary/diary_screen.dart';
import '../diary/journal_paper_sheet.dart';
import '../diary/my_diary_screen.dart';
import '../diary/my_memos_screen.dart';
import '../memory/emotion_memory_screen.dart';
import '../memory/timeline_screen.dart';
import '../../features/character/relationship_screen.dart';
import 'identity_card_screen.dart';
import '../../features/chat/chat_group_chat_screen.dart';
import '../../features/chat/create_group_dialog.dart';
import '../../features/chat/chat_screen.dart';
import '../../features/chat/voice_call_screen.dart';
import '../../features/settings/douyin_approvals_screen.dart';
import '../../features/weave/weave_library_screen.dart';
import 'window_home.dart';
import 'pocket_phone_screen.dart';
import 'pocket_phone_system.dart';
import '../../widgets/ai_avatar.dart';
import 'profile_screen.dart';
import 'room_object_route.dart';
import '../../widgets/system_gear_scroll.dart';
import '../phone/ai_interaction_screen.dart';
import '../social/moments_screen.dart';
import '../life/home_visual_screen.dart';
import '../memory/memory_book_screen.dart';
import "package:ai_companion/widgets/app_page_route.dart";
import 'package:ai_companion/l10n/app_localizations.dart';
import '../../widgets/scene_dialog.dart';


class CharacterListScreen extends StatefulWidget {
  const CharacterListScreen({super.key, this.drawerEdge});

  final Positioned? drawerEdge;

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
  int? _deskFriendId;
  List<String>? _atticOrigin;
  final _windowHome = GlobalKey<WindowHomeState>();
  int? _lifeFriendId;
  int? _lifePreviewFor;
  int _lifePreviewRequest = 0;
  bool _lifeLoading = false;
  Map<String, List<LifeBubbleEntry>> _lifeEntries = const {};
  bool _openingNotification = false;

  @override
  void initState() {
    super.initState();
    NotificationService().setActiveScreen(ActiveScreen.characterList);
    _loadCharacters();
    _loadGroups();
    NotificationService().addListener(_onUnreadChanged);
    NotificationDestination.pending.addListener(_scheduleNotification);
    _scheduleNotification();
    DouyinApprovalBadge.refresh();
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

  Future<void> _openMirrorEntry(String entry, [Rect? noteRect]) async {
    if (!mounted) return;
    switch (entry) {
      case 'bio':
        // 个人描述＝贴在镜框左下角的手撕便签（房间不虚化）；矩形由场景按镜框投影上报。
        final screen = MediaQuery.sizeOf(context);
        final rect = noteRect ??
            Rect.fromLTWH(14, screen.height * 0.5, screen.width * 0.42,
                screen.width * 0.5);
        await showRoomObject(context, paper: true, face: rect,
            builder: (_) => const PersonalBioScreen());
      case 'relationship':
        // 关系网＝房间浮层：场景自己虚化，麻绳和拍立得直接挂在房间前。
        await showRoomObject(context, paper: false, fullscreen: true,
            builder: (_) => const RelationshipScreen());
    }
  }

  Future<void> _writeInBedsideJournal(String entry) async {
    if (entry == 'diary-history' || entry == 'memo-history') {
      await showRoomObject(
        context,
        paper: true,
        builder: (_) => entry == 'diary-history'
            ? const MyDiaryScreen(inHandset: true)
            : const MyMemosScreen(inHandset: true),
      );
    } else if (entry == 'memo') {
      await showMemoEditor(context);
    } else if (entry == 'diary') {
      // 手账左页揭下的写作纸，签名保存，点纸外收起。
      await showRoomObject(context, paper: true,
          builder: (_) => const DiaryPaperSheet());
    }
  }

  /// 桌面书本、信纸背面与降级弹窗共用条目名称。
  /// nested＝内嵌 Navigator 容器（仅限有二级 push 的页面：记忆详情/织网画布/日记编辑/
  /// 角色设置），且容器根页须传 inHandset 隐藏死返回箭头（见 showRoomObject 文档）；
  /// 无二级 push 的页面直接收起纸页。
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
    final locale = Localizations.localeOf(context).toLanguageTag();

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
                  editCassetteScene: _windowHome.currentState?.editCassetteScene,
                  editPaperScene: _windowHome.currentState?.editPaperScene,
                  editPaperRect: _windowHome.currentState?.editPaperRect,
                  onLetterDeleted: () => _closeDeletedLetter(letterContext, friend.id),
                  onOpenLetterPhone: () => _openPocket(null, initialPhoneCharacter: friend)),
            ),
          );
          if (openBook == true && mounted) {
            await _windowHome.currentState?.openMemoryBookFor(friend.id);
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
            pocketSystem: true,
            builder: (phoneContext) => _handsetGroup(phoneContext, group, l10n),
          );
        case NotificationTarget.approvals:
          await showRoomObject(
            context, paper: false, handset: true,
            pocketSystem: true,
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
    BuildContext phoneContext,
    Map<String, dynamic> group,
    AppLocalizations l10n, {
    VoidCallback? onDeleted,
  }) {
    return ChatGroupChatScreen(
      groupId: group['id'] as int,
      groupName: group['name'] as String? ?? l10n.groupTitle,
      inHandset: true,
      onDelete: () async {
        final deleted = await _deleteGroup(group, l10n, phoneContext: phoneContext);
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
      pocketSystem: true,
      builder: (phoneContext) {
        final navigator = Navigator.of(phoneContext);
        return PocketPhoneScreen(
          startOnPhone: initialPhoneCharacter != null,
          onPhone: () => navigator.push(AppPageRoute(
            builder: (_) => _pocketCallPage(preferred: initialPhoneCharacter),
          )),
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
                appBar: pocketAppBar(l10n.groupTitle, PocketApp.groups, actions: [
                    IconButton(
                      tooltip: l10n.createGroup,
                      icon: const Icon(Icons.group_add_outlined),
                      onPressed: () async {
                        if (await showCreateGroupDialog(context) != true) return;
                        await _loadGroups();
                        if (context.mounted) refresh(() {});
                      },
                    ),
                ]),
                body: _groups.isEmpty
                    ? PocketEmpty(app: PocketApp.groups, title: l10n.noChats)
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(9, 8, 9, 14),
                        children: [
                          for (final group in _groups)
                            if (group['id'] is int)
                              ListTile(
                                leading: CircleAvatar(backgroundColor: PocketApp.groups.accent.withValues(alpha: .22),
                                  child: const Icon(Icons.groups_rounded, color: PocketPhoneSystem.ink)),
                                subtitle: group['members'] is List
                                    ? Text('${l10n.groupTitle} · ${(group['members'] as List).length}')
                                    : null,
                                title: Text(group['name'] as String? ?? l10n.groupTitle,
                                    maxLines: 2, overflow: TextOverflow.ellipsis),
                                trailing: const Icon(Icons.chevron_right_rounded, size: 19),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                onTap: () => navigator.push(
                                  AppPageRoute(
                                    builder: (groupContext) => _handsetGroup(
                                      groupContext, group, l10n,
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
    Widget pending(Widget child) => Scaffold(body: Stack(fit: StackFit.expand, children: [
      Center(child: child),
      if (widget.drawerEdge case final edge?) edge,
    ]));
    if (_loading) return pending(const CircularProgressIndicator());
    if (_loadError && _characters.isEmpty) {
      return pending(Column(mainAxisSize: MainAxisSize.min, children: [
        Text(l10n.loadFailedCheckServer),
        TextButton(onPressed: _loadCharacters, child: Text(l10n.retry)),
      ]));
    }
    final friend = _characters.where((c) => c.id == _deskFriendId).firstOrNull ?? _characters.firstOrNull;
    final lifeFriend = _characters.where((c) => c.id == _lifeFriendId).firstOrNull ?? friend;
    _ensureLifePreview(lifeFriend);

    final unread = NotificationService().unreadCounts;
    return Scaffold(body: WindowHome(
                key: _windowHome,
                drawerEdge: widget.drawerEdge,
                letters: [
                  for (final character in _characters)
                    (id: character.id, name: character.name, unread: unread[character.id] ?? 0),
                ],
                onFriendCreated: _loadCharacters,
                onJournalEntry: _writeInBedsideJournal,
                onMirrorEntry: _openMirrorEntry,
                onAvatar: _changeAvatarDirect,
                onChat: (characterId, showBack) async {
                  final index = _characters.indexWhere((item) => item.id == characterId);
                  if (index < 0) return false;
                  final opened = _characters[index];
                  setState(() => _deskFriendId = characterId);
                  context.read<ChatProvider>().setCharacter(opened);
                  final scene = _windowHome.currentState;
                  final face = scene?.letterFace();
                  scene?.letterFaceRect.value = face;
                  final result = await showRoomObject(context, paper: true, handset: true,
                    face: face,
                    liveFace: face == null ? null : scene?.letterFaceRect,
                    builder: (letterContext) => ChatScreen(asLetter: true, initiallyOnBack: showBack,
                      sceneSizedLetter: face != null,
                      onMemoryEntry: (key) {
                        final current = _characters.where((item) => item.id == characterId).firstOrNull;
                        _openMemoryEntry(key, current ?? opened);
                      },
                      onOpenMemoryBook: () => Navigator.of(letterContext, rootNavigator: true).pop(true),
                      onLetterProfileChanged: _updateLetterProfile,
                      editCassetteScene: _windowHome.currentState?.editCassetteScene,
                      editPaperScene: _windowHome.currentState?.editPaperScene,
                      editPaperRect: _windowHome.currentState?.editPaperRect,
                          onLetterDeleted: () => _closeDeletedLetter(letterContext, characterId),
                      letterToolAt: _windowHome.currentState?.letterToolAt,
                      onFlipLetter: _windowHome.currentState?.hasPhysicalLetter == true
                          ? _windowHome.currentState!.flipLetter : null,
                      onOpenLetterPhone: () => _openPocket(null, initialPhoneCharacter: opened),
                    ),
                  );
                  return result == true;
                },
                bookDefaultFriend: friend?.id,
                memoryEntries: friend == null
                    ? const []
                    : [
                        for (final entry in _memoryEntries(friend))
                          (key: entry.$1, label: entry.$3),
                      ],
                onWeaveLibrary: (domain, characterId) => showRoomObject(
                  context,
                  paper: true,
                  handset: true,
                  builder: (_) => WeaveLibraryScreen(
                    initialCharacterId: characterId,
                    initialDomain: domain,
                    inHandset: true,
                  ),
                ),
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
                onRoom: (id) async {
                  final restoring = id == 'restore';
                  final path = restoring ? _atticOrigin : <String>[id];
                  if (path == null || path.isEmpty) return;
                  _atticOrigin = null;
                  final room = path.last;
                  final result = await Navigator.of(context).push<List<String>>(
                    AppPageRoute(builder: (_) => HomeVisualScreen(initialRoomId: room, previousRooms: path.sublist(0, path.length - 1), restorePicker: restoring)),
                  );
                  if (!mounted) return;
                  if (result != null && result.length >= 2) {
                    final destination = result.last;
                    if (destination == 'attic') {
                      _atticOrigin = result.sublist(0, result.length - 1);
                    }
                    _windowHome.currentState?.visitFromRoom(destination);
                  } else {
                    _windowHome.currentState?.restoreRoomPicker();
                  }
                },
                onPocket: _openPocket,
                onSystem: () {
                  showRoomObject(context, paper: true, fullscreen: true,
                      builder: (_) => SystemGearScroll(
                        scrollScene: _windowHome.currentState?.gearScrollScene,
                        clothRect: _windowHome.currentState?.scrollClothRect,
                        onDismiss: () => Navigator.of(context).pop(),
                      ));
                },
                onAgreement: () {
                  final room = _windowHome.currentState;
                  if (room == null) return;
                  final screen = MediaQuery.sizeOf(context);
                  showRoomObject(context, paper: true,
                      face: Rect.fromLTWH(0, 0, screen.width, screen.height),
                      builder: (_) => AgreementScrollSheet(
                        scrollScene: room.agreementScrollScene ?? (_) {},
                        paperRect: room.agreementRect,
                        onDismiss: () => Navigator.of(context).pop(),
                      ));
                },
    ));
  }

  /// 长按群卡：删除群（替代原群管理列表页的删除入口）。
  Future<bool> _deleteGroup(
    Map<String, dynamic> g,
    AppLocalizations l10n, {
    BuildContext? phoneContext,
  }) async {
    final ok = await showSceneDialog<bool>(
      context: phoneContext ?? context,
      useRootNavigator: phoneContext == null,
      builder: (ctx) => SceneDialog(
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
    appRouteObserver.unsubscribe(this);
    NotificationService().removeListener(_onUnreadChanged);
    NotificationDestination.pending.removeListener(_scheduleNotification);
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
  int? _callingId;
  String _query = '';

  Future<void> _call(AICharacter character) async {
    if (_callingId != null) return;
    final l10n = AppLocalizations.of(context)!;
    final api = ApiClient();
    setState(() => _callingId = character.id);
    try {
      final data = await api.createSession(character.id);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final session = (data['id'] ?? data['session_id']) as int;
      await Navigator.of(context).push(AppPageRoute(builder: (_) =>
        VoiceCallScreen(baseUrl: api.baseUrl, token: api.token, sessionId: session, character: character)));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.voiceCallFailed)));
      }
    } finally {
      if (mounted) setState(() => _callingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final contacts = widget.contacts.where((c) => c.name.toLowerCase().contains(_query.toLowerCase())).toList();
    return Scaffold(
      appBar: pocketAppBar(l10n.letterPhone, PocketApp.phone),
      body: widget.contacts.isEmpty
          ? PocketEmpty(app: PocketApp.phone, title: l10n.chooseFriendFirst)
          : Column(children: [
            Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: TextField(decoration: InputDecoration(prefixIcon: const Icon(Icons.search),
                hintText: l10n.searchAiFriend), onChanged: (value) => setState(() => _query = value.trim()))),
            Expanded(child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(9, 8, 9, 14),
              itemCount: contacts.length,
              separatorBuilder: (_, __) => const Divider(height: 1, indent: 60, endIndent: 12),
              itemBuilder: (context, index) {
                final contact = contacts[index];
                return ListTile(
                  leading: AIAvatar(name: contact.name, imageUrl: contact.avatarUrl, size: 36),
                  title: Text(contact.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: _callingId == contact.id
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox.square(dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2)),
                        )
                      : IconButton.filledTonal(
                          tooltip: l10n.voiceCallTitle,
                          icon: const Icon(Icons.phone_outlined, size: 19),
                          style: IconButton.styleFrom(foregroundColor: PocketApp.phone.accent),
                          onPressed: _callingId == null ? () => _call(contact) : null,
                        ),
                );
              },
            )),
          ]),
    );
  }
}
