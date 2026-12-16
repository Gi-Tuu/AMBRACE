// F7-b（2026-08-31）自 features/chat/chat_screen.dart 拆分迁入；逻辑逐字节保持。
import '../home/letter_cassette_controls.dart';

import 'dart:async';
import 'dart:ui' show ImageFilter;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import '../../models/message.dart';
import '../../models/character.dart';
import '../../models/character_state.dart';
import '../../providers/chat_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/api_client.dart';
import '../../services/notification_service.dart';
import '../../global_keys.dart';
import '../../services/phone_perception_service.dart';
import '../../theme/aurora_tokens.dart';
import '../../theme/tokens.dart';
import '../home/letter_paper_scope.dart';
import '../../utils/letter_paper_inset.dart';
import '../../utils/stage_text.dart';
import '../../widgets/ai_avatar.dart';
import '../home/room_object_route.dart';
import '../../widgets/glass_bar.dart';
import '../../widgets/message_bubble.dart';
import '../../widgets/shimmer.dart';
import '../character/character_detail_screen.dart';
import 'chat_message_media_actions.dart';
import 'chat_phone_actions.dart';
import 'chat_input_sections.dart';
import 'chat_letter_parts.dart';
import 'chat_screen_widgets.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, this.asLetter = false, this.initiallyOnBack = false, this.inHandset = false,
      this.sceneSizedLetter = false, this.onMemoryEntry, this.onOpenMemoryBook, this.onLetterProfileChanged,
      this.letterToolAt, this.onFlipLetter, this.onOpenLetterPhone, this.onLetterDeleted,
      this.editCassetteScene, this.editPaperScene, this.editPaperRect});

  /// 信纸模式：信纸背面内嵌好友详情、头部不带返回箭头。
  final bool asLetter;
  final bool sceneSizedLetter;
  final bool initiallyOnBack;

  /// 信纸背面的角色资料入口。
  final void Function(String key)? onMemoryEntry;
  final VoidCallback? onOpenMemoryBook;
  final Future<String?> Function(Offset)? letterToolAt;
  final Future<bool> Function()? onFlipLetter;
  final VoidCallback? onOpenLetterPhone;
  final VoidCallback? onLetterDeleted;
  final LetterCassetteScene? editCassetteScene;
  final EditPaperScene? editPaperScene;
  final ValueListenable<Rect?>? editPaperRect;
  final ValueChanged<AICharacter>? onLetterProfileChanged;

  /// 在房间卡片／嵌套栈内呈现时隐藏自带返回箭头（2026-11-30 全屏复核；
  /// 与 `asLetter` 分开，插件 webview 等场景用普通聊天样式但仍嵌在卡片里）。
  final bool inHandset;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}
class _ChatScreenState extends State<ChatScreen>
    with RouteAware, WidgetsBindingObserver, ChatPhoneActions, ChatMessageMediaActions {
  final _controller = TextEditingController();
  final _inputFocusNode = FocusNode();
  final _scrollController = ScrollController();
  bool _initialized = false;
  bool _letterBack = false;
  AICharacter? _letterProfile;

  bool _turningLetter = false;
  bool _sceneLetterPropsDrawn = false;
  bool _sendingLetter = false;
  final _letterDrafts = <LetterDraft>[];
  LetterDraft? _activeDraft;

  Future<void> _turnLetter() async {
    if (_turningLetter) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _turningLetter = true);
    try {
      final propsDrawn = await widget.onFlipLetter?.call() ?? false;
      if (mounted) {
        setState(() {
          _letterBack = !_letterBack;
          _sceneLetterPropsDrawn = propsDrawn;
        });
      }
    } finally {
      if (mounted) setState(() => _turningLetter = false);
    }
  }

  void _addLetterDraft() {
    final firstDraft = _letterDrafts.firstOrNull;
    if (firstDraft != null && firstDraft.text.text.trim().isEmpty) {
      setState(() => _activeDraft = firstDraft);
      firstDraft.focus.requestFocus();
      return;
    }
    final draft = LetterDraft();
    setState(() {
      _letterDrafts.add(draft);
      _activeDraft = draft;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _activeDraft != draft) return;
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _activeDraft == draft) draft.focus.requestFocus();
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    });
  }

  void _removeLetterDraft(LetterDraft draft) {
    setState(() {
      _letterDrafts.remove(draft);
      if (_activeDraft == draft) _activeDraft = _letterDrafts.lastOrNull;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => draft.dispose());
  }

  Future<void> _sendLetter(ChatProvider chat) async {
    if (_sendingLetter || chat.sessionId == null || chat.isStreaming || chat.isTyping) return;
    final drafts = _letterDrafts.map((draft) => draft.text.text.trim())
        .where((text) => text.isNotEmpty).toList();
    if (drafts.isEmpty) return;
    setState(() => _sendingLetter = true);
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      if (drafts.length == 1) {
        final text = await _prepareMessage(drafts.single);
        if (!mounted || chat.sessionId == null || chat.isStreaming || chat.isTyping) return;
        final pending = chat.sendMessage(text, quote: _quote);
        _clearLetterDrafts();
        await pending;
      } else {
        await chat.sendLetterBatch(drafts, quote: _quote);
        if (mounted) _clearLetterDrafts();
      }
    } catch (_) {
      if (mounted) {
        final l10n = AppLocalizations.of(context)!;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.sendFail)));
      }
    } finally {
      if (mounted) setState(() => _sendingLetter = false);
    }
  }

  void _clearLetterDrafts() {
    final retired = List.of(_letterDrafts);
    setState(() {
      _letterDrafts.clear();
      _activeDraft = null;
      _quote = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final draft in retired) { draft.dispose(); }
    });
  }
  String _moodEmoji = '';
  int? _moodCharId;
  /// 更多功能面板（微信式内嵌，点 + 展开把输入框顶下去）
  bool _morePanelOpen = false;
  /// 切换按钮（发送按钮左侧）：GlobalKey 用于定位弹出小框
  final _switchKey = GlobalKey();

  /// 上次构建时消息列表长度（用于判断「新插入项」以只对其播放入场动画；-1 表示尚未构建过列表）。
  int _lastBuiltCount = -1;
  /// 消息列表是否已完成过一次「有内容」的构建（避免首帧装载历史消息时整屏播放入场动画）。
  bool _listBuilt = false;
  /// B3 回底按钮：是否贴近底部（贴底时不显示悬浮按钮；初始 true 保证首屏自动滚到底）
  bool _nearBottom = true;
  /// B3 回底按钮：不在底部时来了新消息（红点提示）
  bool _hasUnreadBelow = false;

  /// 真玻璃：底部输入栏实测高度（回传给消息列表做底部留白，避免被浮层遮挡）
  final ValueNotifier<double> _dockHeight = ValueNotifier(0);

  /// 键盘「稳定后」的高度（逻辑像素）。只在键盘动画结束、数值稳定时更新一次，
  /// 用来给消息列表补底部留白——动画期间保持不变，避免 ListView 每帧重排。
  final ValueNotifier<double> _kbSettled = ValueNotifier(0);
  Timer? _kbSettleTimer;

  /// 键盘「实时」高度（逻辑像素）。每帧随 didChangeMetrics 更新，驱动绘制层 Transform 跟手；
  /// _kbSettled 仍为停稳后提交的 padding 值（relayout 仅一次）。
  final ValueNotifier<double> _kbLive = ValueNotifier(0);

  /// 待发送引用（长按气泡-引用设置；发送后清空）
  Map<String, dynamic>? _quote;

  @override
  void initState() {
    super.initState();
    _letterBack = widget.initiallyOnBack;
    _sceneLetterPropsDrawn = _letterBack && widget.onFlipLetter != null;
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_onScrollChanged);
    // 输入内容变化不再整页 setState：发送按钮改用 ValueListenableBuilder 局部重建（见问题 2.1）
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final chat = context.watch<ChatProvider>();
    if (!_initialized) {
      _initialized = true;
      // B3 build 期隐患治理：startSession 会 notifyListeners，延迟到帧后执行，
      // 避免 didChangeDependencies 期间 markNeedsBuild 断言
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final chat = context.read<ChatProvider>();
        if (chat.sessionId == null && chat.currentCharacter != null) {
          chat.setUserId(context.read<SettingsProvider>().userId);
          chat.startSession();
        }
      });
    }
    // 角色变化时（重新进入聊天页）刷新心情标识 + 聊天偏好（思考/调用能力开关）
    if (chat.currentCharacter?.id != _moodCharId) {
      _loadMood(chat.currentCharacter?.id);
      _loadChatPrefs(chat.currentCharacter?.id);
    }
    final route = ModalRoute.of(context);
    if (route != null) appRouteObserver.subscribe(this, route);
  }

  // 角色聊天偏好：思考过程挡位/调用能力显示开关（来自角色设置-隐私组）
  int _reasoningLevel = 0;
  bool _showTools = false;

  /// 加载角色聊天偏好（思考过程/调用能力显示开关；失败按关闭处理不阻塞）
  Future<void> _loadChatPrefs(int? characterId) async {
    if (characterId == null) {
      if (mounted) setState(() { _reasoningLevel = 0; _showTools = false; });
      return;
    }
    try {
      final settings = await ApiClient().getSchedulerSettings(characterId);
      if (!mounted) return;
      setState(() {
        _reasoningLevel = settings['reasoning_level'] as int? ?? 0;
        _showTools = settings['show_tools_enabled'] as bool? ?? false;
      });
    } catch (_) {
      if (mounted) setState(() { _reasoningLevel = 0; _showTools = false; });
    }
  }

  /// 加载角色八维状态 → 映射为心情 emoji（失败静默，不阻塞聊天）
  Future<void> _loadMood(int? characterId) async {
    if (characterId == null) {
      if (mounted) setState(() { _moodEmoji = ''; _moodCharId = null; });
      return;
    }
    _moodCharId = characterId;
    try {
      // 开关（角色设置-状态-聊天页心情标识）：关闭则不显示；接口失败按开启处理不阻塞
      var badgeOn = true;
      try {
        final settings = await ApiClient().getSchedulerSettings(characterId);
        badgeOn = settings['mood_badge_enabled'] as bool? ?? true;
      } catch (_) {}
      if (!badgeOn) {
        if (mounted && _moodCharId == characterId) setState(() => _moodEmoji = '');
        return;
      }
      final st = await ApiClient().getCharacterStates(characterId);
      if (!mounted || _moodCharId != characterId) return;
      setState(() => _moodEmoji = _moodEmojiFor(st));
    } catch (_) {
      // 静默：接口失败不显示标识
    }
  }

  static String _moodEmojiFor(CharacterState st) {
    if (st.anger >= 70) return '😠';
    if (st.fatigue >= 75) return '😪';
    if (st.mood >= 70) return '😄';
    if (st.mood >= 55) return '🙂';
    if (st.mood >= 40) return '😐';
    if (st.mood >= 25) return '😔';
    return '😢';
  }

  @override
  void didPush() => _reportActiveScreenDeferred();

  @override
  void didPop() {
    // 退出聊天页兜底恢复可弹（下层页面会随后覆盖为自身状态）
    _clearActiveScreenDeferred();
  }

  @override
  void didPopNext() {
    _reportActiveScreenDeferred();
    // 从角色设置/详情页返回时刷新聊天偏好（思考过程/调用能力开关可能刚被修改）
    _loadChatPrefs(context.read<ChatProvider>().currentCharacter?.id);
  }

  @override
  void didPushNext() {
    // 聊天页被其他页面覆盖（如角色详情/记忆本）→ 恢复可弹
    _clearActiveScreenDeferred();
  }

  /// B3 build 期隐患治理：setActiveScreen 会通知所有监听者（列表页 setState），
  /// RouteObserver 回调可能发生在 build 期间，统一延迟到帧后执行。
  void _reportActiveScreenDeferred() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final chat = context.read<ChatProvider>();
      NotificationService().setActiveScreen(
        ActiveScreen.chat,
        characterId: chat.currentCharacter?.id,
      );
    });
  }

  void _clearActiveScreenDeferred() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      NotificationService().setActiveScreen(ActiveScreen.other);
    });
  }

  Future<void> _sendMessage() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    final chat = context.read<ChatProvider>();
    final prepared = await _prepareMessage(text);
    if (!mounted) return;
    chat.sendMessage(prepared, quote: _quote);
    _controller.clear();
    if (_quote != null) setState(() => _quote = null);
  }

  Future<String> _prepareMessage(String text) async {
    // 手机感知：用户问“你在干嘛/你在看什么”等时，先采集上传快照再发送（开关未开启时静默跳过）
    final wantsPerception = PhonePerceptionService.hasPerceptionIntent(text);
    final wantsAction = PhonePerceptionService.hasActionIntent(text);
    String? sendText;
    if (wantsPerception || wantsAction) {
      await PhonePerceptionService.collectAndUpload();
      // Phase 3 模拟操作：动作意图 + 已授权时执行（序列模板/节点匹配/选择 → 授权 → 执行 → 结果回传）
      if (wantsAction && await PhonePerceptionService.isActionsEnabled()) {
        sendText = await runPhoneAction(text);
      }
    }
    return sendText ?? text;
  }

  /// 被引用消息是否已删除（会话消息全量加载，列表内找不到即视为已删）
  bool _isQuoteDeleted(ChatMessage msg, List<ChatMessage> all) {
    final quote = msg.quoteMeta;
    if (quote == null) return false;
    final id = (quote['message_id'] as num?)?.toInt();
    if (id == null) return true;
    return !all.any((m) => m.id == id);
  }

  /// 纸面模式的长按菜单走手撕纸签（与读信页其它元素一致）
  @override
  bool get menuOnPaper => widget.asLetter;

  /// 长按气泡-引用回写（ChatMessageMediaActions 抽象入口）。
  @override
  void applyQuote(covariant ChatMessage msg) {
    setState(() {
      _quote = {
        'message_id': msg.id,
        'sender': msg.isUser ? 'user' : 'ai',
        'content': StageText.excerpt(msg.content, max: 100),
      };
    });
  }
  /// 退出输入态：收键盘 + 关更多面板（不清空已输入文字）
  void _exitInputState() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_morePanelOpen && mounted) setState(() => _morePanelOpen = false);
  }

  // "+" 键：展开/收起更多功能面板。
  // 关键：收起时【绝不重新请求焦点】，避免再点一次键盘又升起。
  void _toggleMorePanel() {
    final willOpen = !_morePanelOpen;
    setState(() => _morePanelOpen = willOpen);
    FocusManager.instance.primaryFocus?.unfocus();
  }

  /// 切换小框（气泡式，类似长按气泡菜单）：连续发送 / 语音发送 / 表情
  void _showSwitchMenu() {
    _exitInputState(); // 先收键盘/关更多面板；showMenu 本身已支持点外部关闭
    final l10n = AppLocalizations.of(context)!;
    final chat = context.read<ChatProvider>();
    final box = _switchKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    final size = overlay?.size ?? const Size(0, 0);
    final pos = box.localToGlobal(Offset.zero);
    showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        pos.dx,
        pos.dy,
        size.width - pos.dx,
        size.height - pos.dy,
      ),
      items: [
        PopupMenuItem(
          value: 'batch',
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.playlist_add, size: 18, color: chat.batchMode ? Colors.orange : null),
            const SizedBox(width: 8),
            Text(l10n.chatContinuous),
            if (chat.batchMode) ...[
              const SizedBox(width: 8),
              Icon(Icons.check, size: 16, color: Theme.of(context).colorScheme.primary),
            ],
          ]),
        ),
        PopupMenuItem(
          value: 'voice',
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.mic_none, size: 18),
            const SizedBox(width: 8),
            Text(l10n.chatVoiceSend),
          ]),
        ),
        PopupMenuItem(
          value: 'emoji',
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.emoji_emotions_outlined, size: 18),
            const SizedBox(width: 8),
            Text(l10n.chatEmoji),
          ]),
        ),
      ],
    ).then((value) {
      if (value == null || !mounted) return;
      switch (value) {
        case 'batch':
          chat.toggleBatchMode();
          break;
        case 'voice':
          showVoiceRecorder();
          break;
        case 'emoji':
          showEmojiPanel();
          break;
      }
    });
  }


  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _kbSettleTimer?.cancel();
    _kbSettled.dispose();
    _kbLive.dispose();
    appRouteObserver.unsubscribe(this);
    _controller.dispose();
    _inputFocusNode.dispose();
    for (final draft in _letterDrafts) { draft.dispose(); }
    _scrollController.removeListener(_onScrollChanged);
    _scrollController.dispose();
    _dockHeight.dispose();
    super.dispose();
  }

  /// 键盘高度变化：动画过程中不更新列表（保持静止），停止变化 120ms 后一次性对齐。
  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!mounted) return;
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return;
    final view = views.first;
    // F-5 dpr 防御：view 尚未完成初始化时 dpr 可能为 0，除零会得 NaN/Infinity 传入
    // Transform.translate；此处对 dpr<=0 走 0、对非有限值直接丢弃本帧，避免脏位移。
    final dpr = view.devicePixelRatio;
    final inset = dpr > 0 ? view.viewInsets.bottom / dpr : 0.0; // 物理像素→逻辑像素
    if (!inset.isFinite) return;                                // NaN/Infinity 防御
    _kbLive.value = inset;                                      // ★ 逐帧实时：驱动绘制层 Transform 平滑跟手
    _kbSettleTimer?.cancel();
    _kbSettleTimer = Timer(const Duration(milliseconds: 120), () {
      if (!mounted) return;
      final changed = (_kbSettled.value - inset).abs() > 0.5;
      _kbSettled.value = inset; // 稳定值：列表此刻才 relayout 一次
      // 键盘弹起且原本贴底：等新 padding 布局完成后一次性对齐到底，过程无动画竞争
      if (changed && inset > 0 && _nearBottom && _scrollController.hasClients) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scrollController.hasClients) {
            _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
          }
        });
      }
    });
  }

  /// 滚动位置监听：更新回底按钮可见性与红点
  void _onScrollChanged() {
    if (!_scrollController.hasClients) return;
    final near =
        _scrollController.position.maxScrollExtent - _scrollController.offset < 120;
    if (near != _nearBottom && mounted) {
      setState(() {
        _nearBottom = near;
        if (near) _hasUnreadBelow = false;
      });
    }
  }

  /// 回底按钮点击：滚到底部并清除红点
  void _jumpToBottom() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      _scrollController.position.maxScrollExtent,
      duration: AppMotion.normal,
      curve: AppMotion.emphasized,
    );
    if (mounted) setState(() => _hasUnreadBelow = false);
  }

  Future<void> _openFriendProfile(AICharacter character, int sessionId) async {
    final current = _letterProfile?.id == character.id ? _letterProfile! : character;
    final deleted = await showRoomObject(
      context,
      paper: true,
      handset: true,
      builder: (paperContext) => CharacterDetailScreen(
        character: current,
        sessionId: sessionId,
        editCassetteScene: widget.editCassetteScene,
        editPaperScene: widget.editPaperScene,
        editPaperRect: widget.editPaperRect,
        onProfileChanged: _applyProfile,
        onLetterDeleted: widget.onLetterDeleted == null
            ? null
            : () => Navigator.of(paperContext, rootNavigator: true).pop(true),
      ),
    );
    if (deleted == true && mounted) widget.onLetterDeleted?.call();
  }

  void _applyProfile(AICharacter profile) {
    widget.onLetterProfileChanged?.call(profile);
    if (mounted) setState(() => _letterProfile = profile);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final chat = context.watch<ChatProvider>();
    final selected = chat.currentCharacter;
    final char = selected != null && selected.id == _letterProfile?.id
        ? _letterProfile!
        : selected;

    // 自动滚动到底部 + 记录已构建消息数（供新插入项入场动画判定）；
    // 仅在本次确实渲染了消息列表时才更新 _listBuilt/_lastBuiltCount，避免首帧装载历史消息整屏播放入场动画。
    // B3：仅贴近底部时才自动滚底（用户上滑阅读历史时不打断）；不在底部来了新消息 → 回底按钮红点。
    final listRendered = char != null && !(chat.isLoading && chat.messages.isEmpty);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (listRendered) {
        final hasNew = _lastBuiltCount >= 0 && chat.messages.length > _lastBuiltCount;
        if (hasNew && !_nearBottom && !_hasUnreadBelow && mounted) {
          setState(() => _hasUnreadBelow = true);
        }
        _listBuilt = true;
        _lastBuiltCount = chat.messages.length;
      }
      if (_scrollController.hasClients && _nearBottom) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 100),
          curve: Curves.easeOut,
        );
      }
    });
    // Letter coordinates start at the paper, below the system status bar.
    const letterHeader = 88.0;
    final topBarInset = MediaQuery.paddingOf(context).top + kToolbarHeight;

    // 信纸模式：消息与输入栏按纸的屏幕矩形内缩。纸在 3D 场景里、Flutter 这层铺满整屏，
    // 不收进来气泡就会压出纸边（真机 2026-12-08 反馈）。已经比纸还宽时退回原来的边距。
    final paperInset = LetterPaperInset.resolve(
      widget.asLetter ? LetterPaperScope.of(context) : null,
      MediaQuery.sizeOf(context).width,
      fallback: AppSpacing.sm.toDouble(),
    );

    final front = Scaffold(
      key: widget.asLetter ? const ValueKey(false) : null,
      backgroundColor: widget.asLetter
          ? Colors.transparent
          : null,
      // 键盘不再逐帧压缩 body；输入栏自行跟随（viewInsetsOf 局部订阅，见输入栏）
      resizeToAvoidBottomInset: false,
      // 真玻璃：让 body 延伸到 AppBar 后面，flexibleSpace 的模糊才能糊化滚到其下的消息
      extendBodyBehindAppBar: true,
      primary: !widget.asLetter,
      appBar: AppBar(
        primary: !widget.asLetter,
        automaticallyImplyLeading: !widget.asLetter && !widget.inHandset,
        // Aurora 真玻璃顶栏：背景透明，毛玻璃交给 flexibleSpace 的 GlassBar
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        flexibleSpace: widget.asLetter ? null : const RepaintBoundary(
          child: GlassBar(
            border: GlassBarBorder.bottom,
            blur: AppGlass.blurLight,
            child: SizedBox.expand(),
          ),
        ),
        toolbarHeight: widget.asLetter ? 76 : null,
        title: widget.asLetter && char != null
            ? Padding(
                padding: const EdgeInsets.only(left: 67),
                child: Text(char.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xff402b1d), fontSize: 22)),
              )
            : Row(
          children: [
            GestureDetector(
              onTap: () {
                if (chat.sessionId != null && char != null) {
                  if (widget.asLetter) {
                    _turnLetter();
                    return;
                  }
                  _openFriendProfile(char, chat.sessionId!);
                }
              },
              child: AIAvatar(name: char?.name ?? 'AI', size: 32, imageUrl: char?.avatarUrl),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      char?.name ?? l10n.selectFriend,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
                  if (_moodEmoji.isNotEmpty) ...[
                    const SizedBox(width: 4),
                    Text(_moodEmoji, style: const TextStyle(fontSize: 16)),
                  ],
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (char != null && !widget.asLetter)
            IconButton(
              tooltip: l10n.eventClockTitle,
              icon: const Icon(Icons.timer_outlined, size: 22),
              onPressed: () => showEventClockDialog(char.id),
            ),
        ],
      ),
      body: char == null
          ? Center(child: Text(l10n.chooseFriendFirst))
          : Stack(
              children: [
                // 消息列表：铺满整个 body（从顶栏后 / 输入栏后穿过，供真玻璃糊化）
                Positioned.fill(
                  top: widget.asLetter ? letterHeader : 0,
                  child: (chat.isLoading && chat.messages.isEmpty)
                      ? Padding(
                          padding: EdgeInsets.only(top: widget.asLetter ? 0 : topBarInset),
                          child: const ChatSkeleton(),
                        )
                      : Stack(
                          children: [
                            // 点空白处退出输入态/关面板（不拦截气泡自身手势）
                            Positioned.fill(
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onTap: _exitInputState,
                                child: Stack(
                                  children: [
                                    // 顶部让出顶栏、底部让出输入栏（输入栏高度实测）。
                                    // 键盘动画期：内容层用 Transform.translate 吃 live-settled 差值（绘制层合成，不掉帧）；
                                    // ListView 底部留白只用停稳值（settled），作为 child 仅构建一次——
                                    // 只有 dock 高度 / 停稳键盘高度变化时才 relayout 一次，动画期间不重排。
                                    AnimatedBuilder(
                                      animation: Listenable.merge([_dockHeight, _kbLive, _kbSettled]),
                                      builder: (context, child) {
                                        if (widget.asLetter) {
                                          return Padding(
                                            padding: EdgeInsets.only(
                                              bottom: _dockHeight.value + (widget.sceneSizedLetter ? 0 : _kbLive.value),
                                            ),
                                            child: child!,
                                          );
                                        }
                                        final delta = _kbLive.value - _kbSettled.value;
                                        return RepaintBoundary(
                                          child: Transform.translate(
                                            offset: Offset(0, -delta),
                                            child: child,
                                          ),
                                        );
                                      },
                                      child: AnimatedBuilder(
                                        animation: Listenable.merge([_dockHeight, _kbSettled]),
                                        builder: (context, _) {
                                          final dockH = _dockHeight.value;
                                          final kb = _kbSettled.value;
                                          Widget insetMessage(Widget message) => Padding(
                                            padding: const EdgeInsets.only(right: AppSpacing.sm),
                                            child: message,
                                          );
                                          return RepaintBoundary(
                                            child: ListView.builder(
                                              controller: _scrollController,
                                              clipBehavior: Clip.hardEdge,
                                              padding: EdgeInsets.only(
                                                left: paperInset.left,
                                                right: (paperInset.right -
                                                        AppSpacing.sm)
                                                    .clamp(0.0, double.infinity),
                                                top: widget.asLetter ? AppSpacing.sm : topBarInset,
                                                bottom: widget.asLetter
                                                    ? AppSpacing.sm
                                                    : dockH + kb + AppSpacing.sm,
                                              ),
                                          // §10 修订（10-11 用户指出）：生成期间的可见反馈改到**落点**上——
                                          // 列表末尾多挂一行带闪烁竖条的光标气泡。它是**纯视图行**
                                          // （不进 `chat.messages`），所以没有"空气泡要不要清、会不会被当内容"
                                          // 这类状态问题，且 SSE／WS 两条腿共用同一套 `isTyping`。
                                          itemCount: chat.messages.length + (chat.isTyping ? 1 : 0) + _letterDrafts.length,
                                          itemBuilder: (context, index) {
                                            final draftIndex = index - chat.messages.length - (chat.isTyping ? 1 : 0);
                                            if (draftIndex >= 0) {
                                              final draft = _letterDrafts[draftIndex];
                                              return LetterDraftBubble(
                                                paperRight: paperInset.right,
                                                key: ObjectKey(draft), draft: draft, active: _activeDraft == draft,
                                                busy: _sendingLetter,
                                                onEdit: () => setState(() => _activeDraft = draft),
                                                onChanged: () => setState(() {}),
                                                onRemove: () => _removeLetterDraft(draft),
                                                onSend: chat.sessionId == null || chat.isStreaming || chat.isTyping ||
                                                    _sendingLetter || !_letterDrafts.any((d) => d.text.text.trim().isNotEmpty)
                                                  ? null : () => _sendLetter(chat),
                                              );
                                            }
                                            if (index >= chat.messages.length) {
                                              // 连续 AI 只在组首显示头像：上一条是 AI 就不重复显示
                                              final lastIsAI = chat.messages.isNotEmpty &&
                                                  chat.messages.last.isAI;
                                              return insetMessage(MessageBubble(
                                                message: '',
                                                isUser: false,
                                                isStreaming: true,
                                                showTime: false,
                                                showAiAvatar: !lastIsAI,
                                                onPaper: widget.asLetter,
                                                aiAvatarUrl: char.avatarUrl,
                                                userAvatarUrl:
                                                    context.read<SettingsProvider>().avatarUrl,
                                                serverUrl: ApiClient().baseUrl,
                                              ));
                                            }
                                            final msg = chat.messages[index];
                                            // 系统提示（如冷战"对方没有回应"）：居中灰色小字，不走气泡
                                            if (msg.senderType == 'system') {
                                              return insetMessage(Padding(
                                                padding: const EdgeInsets.symmetric(vertical: 8),
                                                child: Center(
                                                  child: Text(
                                                    msg.content,
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                                                    ),
                                                    textAlign: TextAlign.center,
                                                  ),
                                                ),
                                              ));
                                            }
                                            final isLastAi = msg.isAI && index == chat.messages.length - 1;
                                            // 连续消息合并时间：相邻同发送者且 5 分钟内只显示一次时间
                                            final prev = index > 0 ? chat.messages[index - 1] : null;
                                            final showTime = prev == null ||
                                                prev.senderType != msg.senderType ||
                                                !withinMinutes(prev.createdAt, msg.createdAt, 5);
                                            final isNewItem = _listBuilt && index >= _lastBuiltCount;
                                            final isStreamingMsg = msg.isAI && msg.isLocal && chat.isStreaming;
                                            // B3：连续 AI 消息仅组首条显示头像
                                            final prevIsAI = prev != null && prev.isAI;
                                            return insetMessage(Column(
                                              crossAxisAlignment: CrossAxisAlignment.stretch,
                                              children: [
                                                // #2 时间回到气泡内下方（连续消息仅组首显示）
                                                MessageEntrance(
                                                  animate: isNewItem,
                                                  child: MessageBubble(
                                                    message: msg.content,
                                                    isUser: msg.isUser,
                                                    time: msg.createdAt,
                                                    showTime: showTime && msg.createdAt.isNotEmpty,
                                                    imageUrl: msg.imageUrl,
                                                    isAiGeneratedImage: msg.isAiGeneratedImage,
                                                    fileMeta: msg.fileMeta,
                                                    voiceMeta: msg.voiceMeta,
                                                    ttsMeta: msg.ttsMeta,
                                                    reasoning: msg.reasoning,
                                                    degradedReply: msg.degradedReply,
                                                    tools: msg.tools,
                                                    toolResults: msg.toolResults,
                                                    statusUpdate: msg.statusUpdate,
                                                    showReasoning: _reasoningLevel > 0,
                                                    showTools: _showTools,
                                                    isStreaming: isStreamingMsg,
                                                    showAiAvatar: !(msg.isAI && prevIsAI),
                                                    onPaper: widget.asLetter,
                                                    serverUrl: ApiClient().baseUrl,
                                                    aiAvatarUrl: char.avatarUrl,
                                                    userAvatarUrl: context.read<SettingsProvider>().avatarUrl,
                                                    quoteMeta: msg.quoteMeta,
                                                    quoteDeleted: _isQuoteDeleted(msg, chat.messages),
                                                    onContinue: isLastAi ? () => chat.continueChat() : null,
                                                    onMenu: (offset) => showBubbleMenu(offset, msg, index),
                                                  ),
                                                ),
                                              ],
                                            ));
                                          },
                                        ),
                                      );
                                      },
                                    ),
                                    ),
                                    // B3 回底按钮：不在底部时右下角悬浮；底部抬到输入栏之上（真玻璃浮层）
                                    if (!_nearBottom)
                                      AnimatedBuilder(
                                        animation: Listenable.merge([_dockHeight, _kbLive]),
                                        builder: (context, _) => Positioned(
                                          right: 12,
                                          bottom: _dockHeight.value + (widget.sceneSizedLetter ? 0 : _kbLive.value) + 12,
                                          child: BackToBottomButton(
                                            hasUnread: _hasUnreadBelow,
                                            onTap: _jumpToBottom,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                ),
                // 输入栏：浮在消息之上（其自身 BackdropFilter 即真玻璃）；
                // _MeasureSize 把实测高度回传，给消息列表做底部留白
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: AnimatedBuilder(
                    animation: _kbLive,
                    builder: (context, dockChild) => Transform.translate(
                      offset: Offset(0, widget.sceneSizedLetter ? 0 : -_kbLive.value),
                      child: dockChild,
                    ),
                    child: MeasureSize(
                    onChange: (size) {
                      final h = size.height;
                      if ((_dockHeight.value - h).abs() > 0.5) {
                        _dockHeight.value = h;
                      }
                    },
                    child: widget.asLetter
                      ? Column(mainAxisSize: MainAxisSize.min, children: [
                          if (_quote != null)
                            QuoteBar(
                              content: _quote!['content'] as String? ?? '',
                              senderIsUser: _quote!['sender'] == 'user',
                              onClose: () => setState(() => _quote = null),
                            ),
                          LetterDock(
                            characterId: char.id, writing: _letterDrafts.isNotEmpty,
                            still: MediaQuery.disableAnimationsOf(context) || context.read<SettingsProvider>().reduceMotion,
                            onDraft: _sendingLetter ? null : _addLetterDraft,
                            onImage: pickAndUploadImage, onFile: pickAndSendFile,
                            onPhone: widget.onOpenLetterPhone ?? startVoiceCall,
                            loadTimers: ApiClient().listTimers,
                            deleteTimer: (id, timer) async { await ApiClient().deleteTimer(id, timer); },
                          ),
                        ])
                      : Builder(builder: (context) {
                  final scheme = Theme.of(context).colorScheme;
                  final isDark = Theme.of(context).brightness == Brightness.dark;
                  // #1/#12：仅「极光毛玻璃」皮肤半透明+高斯模糊；其余皮肤输入栏与页面同色，
                  // 不再出现一块悬浮的白色遮罩。
                  final isGlass = context.read<SettingsProvider>().skinId == 'glass';
                  final useBlur = isGlass;
                  final borderColor = isDark
                      ? Colors.white.withValues(alpha: AppGlass.borderAlpha)
                      : Colors.black.withValues(alpha: AppGlass.borderAlpha);
                  final reduceBlur = maybeReduceBlur(context);
                  final sigma = AppGlass.effectiveBlur(AppGlass.blurMedium, reduceBlur: reduceBlur);

                  // 把原来的 Row（+ / TextField / 切换 / 发送）原样保留为 controlsRow
                  final Widget controlsRow = Row(
                    children: [
                        // 语音通话入口（Phase A 已搁置 2026-08-12：真机播放/实时性未达标，恢复需 Phase C）
                        // IconButton(
                        //   icon: const Icon(Icons.phone_outlined),
                        //   tooltip: '语音通话',
                        //   onPressed: () { ... },
                        // ),
                        // "+" 键：微信式更多功能（展开面板把输入框顶下去）
                        IconButton(
                          icon: Icon(
                            Icons.add_circle_outline,
                            color: _morePanelOpen ? Theme.of(context).colorScheme.primary : null,
                          ),
                          tooltip: l10n.moreFunctions,
                          onPressed: _toggleMorePanel,
                        ),
                        Expanded(
                          child: TextField(
                            controller: _controller,
                            focusNode: _inputFocusNode,
                            // 点输入框以外任意位置 → 立即退出输入态
                            onTapOutside: (event) => _exitInputState(),
                            maxLines: 5,
                            minLines: 1,
                            keyboardType: TextInputType.multiline,
                            decoration: InputDecoration(
                              hintText: chat.batchMode ? l10n.inputHintBatch : l10n.inputHint,
                              filled: true,
                              fillColor: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(22),
                                borderSide: BorderSide.none,
                              ),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                            ),
                            onSubmitted: (_) => _sendMessage(),
                            onTap: () {
                              if (_morePanelOpen) setState(() => _morePanelOpen = false);
                            },
                          ),
                        ),
                        const SizedBox(width: 4),
                        // 第 3 位：连续发送开启时=「提交收集」模式键（顶替「切换」）；
                        //         未开启时=原「切换」气泡菜单（连续/语音/表情）。
                        if (chat.batchMode)
                          // 连续模式：点按发送已收集消息并退出；pending=0 时仅退出连续模式
                          IconButton(
                            tooltip: l10n.chatContinuous,
                            onPressed: chat.toggleBatchMode,
                            icon: Badge(
                              isLabelVisible: chat.pendingBatchCount > 0,
                              label: Text("${chat.pendingBatchCount}"),
                              child: Icon(
                                Icons.playlist_add_check,
                                color: scheme.tertiary,
                              ),
                            ),
                          )
                        else
                          IconButton(
                            key: _switchKey,
                            tooltip: l10n.switchMode,
                            onPressed: _showSwitchMenu,
                            icon: const Icon(Icons.swap_horiz),
                          ),
                        // 第 4 位：发送键常驻。连续模式下点按=把当前草稿收集为一条（内部换行原样保留），
                        // 不再被替换成模式键；空输入灰色禁用，逻辑与非连续模式完全一致。
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _controller,
                          builder: (context, val, _) {
                            final hasText = val.text.trim().isNotEmpty;
                            // B8（2026-09-01 审查）：流式进行中禁用发送（连续发送模式除外）
                            final canSend = hasText && (!chat.isStreaming || chat.batchMode);
                            return PressScale(
                              reduceMotion: MediaQuery.disableAnimationsOf(context) ||
                                  maybeReduceMotion(context),
                              child: IconButton(
                                icon: Icon(
                                  Icons.send,
                                  color: canSend
                                      ? scheme.onPrimary
                                      : scheme.onSurfaceVariant,
                                ),
                                style: IconButton.styleFrom(
                                  backgroundColor: canSend
                                      ? scheme.primary
                                      : scheme.surfaceContainerHighest
                                          .withValues(alpha: 0.6),
                                ),
                                onPressed: canSend ? _sendMessage : null,
                              ),
                            );
                          },
                        ),
                    ],
                  );

                  // 圆角 dock：颜色只落在这一行上，不再整条全宽铺色 → 消除白条
                  final Widget dock = Container(
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    padding: const EdgeInsets.fromLTRB(2, 4, 4, 4),
                    decoration: BoxDecoration(
                      // 玻璃皮肤：半透明承托（外层 BackdropFilter 负责高斯模糊）
                      // 其余皮肤：scheme.surface 恢复「输入行白卡片」；
                      //          外层 bar 仍透明，所以输入框上方不会再有横白条。
                      color: isGlass
                          ? (isDark
                              ? Colors.black.withValues(alpha: 0.18)
                              : Colors.white.withValues(alpha: 0.50))
                          : scheme.surface,
                      borderRadius: BorderRadius.circular(28),
                      border: isGlass
                          ? Border.all(color: borderColor, width: 0.5)
                          : Border.all(
                              // 非玻璃皮肤给一道极淡分隔，卡片更立体（可删）
                              color: scheme.outlineVariant.withValues(alpha: 0.25),
                              width: 0.5,
                            ),
                    ),
                    child: controlsRow,
                  );

                  Widget bar = Container(
                    color: Colors.transparent, // 关键：外层不再铺色，输入框上方不再有白条
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
                    child: SafeArea(
                      top: false,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (chat.pendingPermission != null)
                  PermissionCard(
                    scopeLabel: chat.pendingPermission!.scopeLabel,
                    prompt: chat.pendingPermission!.prompt,
                    onDeny: () => chat.denyPendingPermission(),
                    onAllow: () => chat.approvePendingPermission(),
                  ),
                          if (_quote != null)
                  QuoteBar(
                    content: _quote!['content'] as String? ?? '',
                    senderIsUser: _quote!['sender'] == 'user',
                    onClose: () => setState(() => _quote = null),
                  ),
                          if (_morePanelOpen)
                  MorePanel(
                    onPickImage: () {
                      setState(() => _morePanelOpen = false);
                      pickAndUploadImage();
                    },
                    onPickFile: () {
                      setState(() => _morePanelOpen = false);
                      pickAndSendFile();
                    },
                    onVoiceCall: () {
                      setState(() => _morePanelOpen = false);
                      startVoiceCall();
                    },
                  ),
                          dock,
                        ],
                      ),
                    ),
                  );
                  if (!useBlur) return bar;
                  // 问题 2：模糊层用 RepaintBoundary 隔离，键盘动画不连带消息列表重绘
                  return RepaintBoundary(
                    child: ClipRect(
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                        child: bar,
                      ),
                    ),
                  );
                    }),
                  ),
                ),
                ),
              ],
            ),
    );
    if (!widget.asLetter) return front;
    final sessionId = chat.sessionId;
    if (_turningLetter) return const SizedBox.expand();
    final face = _letterBack && char != null && sessionId != null
            ? CharacterDetailScreen(
                character: char,
                sessionId: sessionId,
                onTurnLetterFront: _turnLetter,
                onMemoryEntry: widget.onMemoryEntry,
                onLetterDeleted: widget.onLetterDeleted,
                editCassetteScene: widget.editCassetteScene,
                editPaperScene: widget.editPaperScene,
                editPaperRect: widget.editPaperRect,
                letterToolAt: widget.letterToolAt,
                useSceneLetterProps: _sceneLetterPropsDrawn,
                onOpenMemoryBook: widget.onOpenMemoryBook,
                onProfileChanged: _applyProfile,
              )
            : front;
    return Stack(clipBehavior: Clip.none, children: [
      Positioned.fill(child: face),
      if (!_letterBack && char != null)
        Positioned(top: 9, left: 13, child: LetterPortrait(
          photo: LetterPhotoImage(character: char, size: 61),
          mood: _moodEmoji,
        )),
      if (char != null)
        Positioned(top: 0, right: 0, child: LetterCorner(
          label: _letterBack ? l10n.roomLetterFront : l10n.roomLetterTurn,
          onTap: sessionId == null ? null : _turnLetter,
        )),
    ]);
  }
}
