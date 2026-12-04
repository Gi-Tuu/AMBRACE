import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'room_pointer_gate_io.dart'
    if (dart.library.html) 'room_pointer_gate_web.dart' as room_pointer;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:ai_companion/l10n/app_localizations.dart';
import '../../models/user_profile.dart';
import '../../providers/settings_provider.dart';
import '../../services/api_client.dart';
import '../phone/app_album.dart';
import 'book_page_overlay.dart';
import 'letter_draft_overlay.dart';
import 'room_object_route.dart';

const _assets = 'assets/window_home';

@visibleForTesting
Future<String> buildWindowRoomDocument() async => (await _loadRoomDocument()).html;

Future<({String html, String program})> _loadRoomDocument() async {
  final parts = await Future.wait([
    for (final file in ['room.html', 'three.min.js', 'draft.js', 'letter_props.js', 'room.js'])
      rootBundle.loadString('$_assets/$file'),
  ]);
  final textures = <String, String>{};
  await Future.wait([
    for (final name in [
      'garden.webp',
      'bindings.webp',
      'painted-frame.webp',
      'stationery.webp',
      'parchment.webp',
      'seal.webp',
      'porcelain.webp',
      for (final material in ['walnut', 'linen', 'plaster', 'floor'])
        for (final map in ['color', 'rough', 'normal']) '$material-$map.webp'
    ])
      () async {
        final bytes = await rootBundle.load('$_assets/$name');
        textures[name] =
            'data:image/webp;base64,${base64Encode(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes))}';
      }(),
  ]);
  // Keep the offline scene below Chromium's 2 MiB data URL limit.
  final style = RegExp(r'<style>(.*?)</style>', dotAll: true).firstMatch(parts[0])!;
  final html = parts[0]
      .replaceRange(style.start, style.end,
          '<style id="room-styles">body { visibility: hidden; }</style>')
      .replaceFirst('<script src="three.min.js"></script>',
          '<script>window.roomTextures=${jsonEncode(textures)};</script><script>${parts[1]}</script>')
      .replaceFirst('<script src="draft.js"></script>', '')
      .replaceFirst('<script src="letter_props.js"></script>', '')
      .replaceFirst('<script src="room.js"></script>',
          '<script>window.RoomBridge.postMessage("boot")</script>');
  final css = jsonEncode(style.group(1)!);
  final program = "document.querySelector('#room-styles').textContent = $css;"
      "\n${parts[2]}\n${parts[3]}\n${parts[4]}";
  return (html: html, program: program);
}

const _bookSections = {'diary', 'memories', 'timeline', 'emotion'};

typedef LifeBubbleEntry = ({
  String label,
  String body,
  String caption,
  String imageUrl,
  double? progress,
});

typedef LetterSender = ({int id, String name, int unread});

class WindowHome extends StatefulWidget {
  const WindowHome(
      {super.key,
      required this.onChat,
      required this.onCreateFriend,
      required this.onFriendCreated,
      required this.onJournal,
      required this.onJournalEntry,
  required this.onMyState,
      required this.onToolbox,
      required this.onRecords,
      required this.onMemory,
      required this.onMemoryEntry,
      required this.memoryEntries,
      required this.bookDefaultFriend,
      required this.lifeTabs,
      this.lifeFriendId,
      this.lifeLoading = false,
      this.onLifeFriend,
      required this.lifeEntries,
      required this.lifeEmpty,
      required this.onPocket,
      required this.onProfile,
      this.onAvatar,
      required this.onSetting,
      required this.onLife,
      required this.onRoom,
      required this.onOpenSettings,
      required this.letters});
  final Future<bool> Function(int) onChat;
  final Future<void> Function() onCreateFriend, onFriendCreated;
  final Future<void> Function() onJournal;
  final Future<void> Function(String entry) onJournalEntry;
  final Future<void> Function() onMyState;
  final Future<void> Function() onToolbox, onRecords;
  final Future<void> Function(int)? onMemory;
  final VoidCallback? onLife;

  /// The telescope uses the original route. The desk book reads on its own pages.
  final Future<void> Function(String key)? onMemoryEntry;
  final List<({String key, String label})> memoryEntries;
  final int? bookDefaultFriend;

  /// Each bubble contains the selected item's preview and in-place reading content.
  final List<({String key, String label})> lifeTabs;
  final int? lifeFriendId;
  final bool lifeLoading;
  final ValueChanged<int>? onLifeFriend;
  final Map<String, List<LifeBubbleEntry>> lifeEntries;
  final Map<String, String> lifeEmpty;
  final Future<void> Function(Rect? face) onPocket;
  final Future<void> Function() onProfile;

  /// 镜子近景点击＝头像操作（2026-12-01 二批），null 时事件忽略。
  final Future<void> Function()? onAvatar;
  final Future<void> Function(String) onRoom;
  final VoidCallback onOpenSettings;
  final ValueChanged<String> onSetting;
  final List<LetterSender> letters;
  @override
  WindowHomeState createState() => WindowHomeState();
}

class WindowHomeState extends State<WindowHome> with WidgetsBindingObserver {
  static Future<({String html, String program})>? _document;
  String? _roomProgram;
  final _letterDraft = GlobalKey<LetterDraftOverlayState>();
  LetterDraftLayout? _draftLayout;
  final _bookOverlay = GlobalKey<BookPageOverlayState>();
  BookPageLayout? _bookPage;
  bool _draftOpen = false;
  Completer<bool>? _letterTurn;
  WebViewController? _web;
  Timer? _startup;
  bool _ready = false,
      _fallback = false,
      _focused = false,
      _busy = false,
      _background = false;
  String _configuration = '';
  bool _routerChecking = false;
  String? _pendingRouterSave;
  (Uri?, int, bool)? _avatarRequest;
  String _avatarSource = '';
  bool _visible = true;

  /// 卡片开着时点场景空白：Web 上透明遮罩不吃点击（platform view 限制），
  /// 由场景把这次点击报上来，RoomCardGate 关掉最上层的房间卡片；
  /// Android 上遮罩先吃掉，走不到这里。锁覆盖所有 showRoomObject 卡片。
  late final void Function(bool locked) _roomLock = _setRoomLock;
  void _setRoomLock(bool locked) => _js('roomInput(${!locked})');
  void _syncRoomPointer() =>
      room_pointer.setRoomPointerEnabled(
          _draftLayout == null && _bookPage == null && !RoomCardGate.lockedListenable.value);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    RoomCardGate.attach(_roomLock);
    RoomCardGate.lockedListenable.addListener(_syncRoomPointer);
    _syncRoomPointer();
    if (WebViewPlatform.instance == null) {
      _fallback = true;
    } else {
      unawaited(_start());
    }
  }

  Future<void> _start() async {
    try {
      final web = WebViewController();
      _web = web;
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      await web.setNavigationDelegate(
          NavigationDelegate(onNavigationRequest: (request) {
        final scheme = Uri.tryParse(request.url)?.scheme;
        return scheme == 'data' || scheme == 'about'
            ? NavigationDecision.navigate
            : NavigationDecision.prevent;
      }));
      await web.addJavaScriptChannel('RoomBridge',
          onMessageReceived: (m) => _message(m.message));
      final room = await (_document ??= _loadRoomDocument());
      if (mounted) {
        _roomProgram = room.program;
        _startup = Timer(const Duration(seconds: 15), _fail);
        await web.loadHtmlString(room.html);
      }
    } catch (_) {
      _document = null;
      _fail();
    }
  }

  void _fail() {
    if (mounted) {
      setState(() {
        _fallback = true;
        _focused = false;
        _draftOpen = false;
        _draftLayout = null;
        _bookPage = null;
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(WindowHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final l = AppLocalizations.of(context)!;
    _visible = TickerMode.valuesOf(context).enabled;
    final settings = context.watch<SettingsProvider>();
    _syncAvatar(settings);
    final config = jsonEncode({
      'lang': Localizations.localeOf(context).languageCode,
      'night': Theme.of(context).brightness == Brightness.dark,
      'still': settings.reduceMotion ||
          MediaQuery.disableAnimationsOf(context),
      'letters': [
        for (final item in widget.letters)
          {'id': item.id, 'name': item.name, 'unread': item.unread},
      ],
      'window': l.windowHomeLook,
      'life': widget.onLife == null ? '' : l.aiLife,
      'memory': widget.bookDefaultFriend == null || widget.onMemory == null ? '' : l.memoryBook,
      'memoryTitle': l.memoryBook,
      'album': l.albumTitle,
      'bookDefaultFriend': widget.bookDefaultFriend,
      'memoryEntries': [
        for (final entry in widget.memoryEntries)
          if (_bookSections.contains(entry.key))
            {'key': entry.key, 'label': entry.label},
      ],
      'bookCharacters': l.searchAiFriend,
      'lifeTabs': [
        for (final tab in widget.lifeTabs) {'key': tab.key, 'label': tab.label},
      ],
      'lifeEntries': {
        for (final entry in widget.lifeEntries.entries)
          entry.key: [
            for (final item in entry.value)
              {'label': item.label, 'body': item.body, 'caption': item.caption,
                'image': item.imageUrl, 'progress': item.progress},
          ],
      },
      'lifeExpand': l.expand,
      'lifeCollapse': l.collapse,
      'lifeImageError': l.imageLoadFailed,
      'lifeEmpty': widget.lifeEmpty,
      'lifeFriendId': widget.lifeFriendId,
      'lifeLoading': widget.lifeLoading,
      'lifeLoadingLabel': l.channelBindingLoading,
      'lifeSpecial': widget.letters
          .where((sender) => sender.id == widget.lifeFriendId)
          .map((sender) => l.cupRoleSpecial(sender.name))
          .firstOrNull,
      'lifeChooseFriend': l.selectFriend,
      'letter': l.windowHomeRead,
      'createFriend': l.createFriend,
      'weave': l.weaveLibraryTitle,
      'stand': l.windowHomeStand,
      'roomPicker': l.roomPicker,
      'rooms': _roomLabels(l),
      'cabinet': l.settingsTitle,
      'router': l.groupConnection,
      'routerAddress': settings.serverUrl,
      'routerAddressLabel': l.serverAddress,
      'routerInvalid': l.loginServerInvalid,
      'routerPending': l.checking,
      'routerConnected': l.connected,
      'routerDisconnected': l.disconnected,
      'routerChecking': _routerChecking,
      'experience': l.groupExperience,
      'system': l.groupSystem,
      'about': l.groupAbout,
      'connected': settings.isConnected,
      'pocket': l.tabAiInteraction,
      'mirror': l.roomMirror,
      'profile': l.profileEditInfo,
      'identity': {
        'username': l.username,
        'nickname': l.nickname,
        'gender': l.gender,
        'birthday': l.birthday,
        'birthdayHint': l.birthdayHint,
        'height': l.profileHeightCm,
        'weight': l.profileWeightKg,
        'genders': {'male': l.genderMale, 'female': l.genderFemale, 'other': l.genderOther},
        'save': l.identityUpdate,
        'retry': l.retry,
        'loading': l.channelBindingLoading,
        'saving': l.myStateSaving,
      },
      'state': l.profileMyState,
      'door': l.roomDoor,
      'nickname': settings.nickname,
      'phone': l.roomSharedScreen,
      'journal': l.bedsideJournal,
      'journalActions': {'diary': l.writeTodayDiary, 'memo': l.newMemo},
      'toolbox': l.shelfToolbox,
      'records': l.shelfRecords,
    });
    if (config != _configuration) {
      _configuration = config;
      if (_ready) _js('roomConfigure($_configuration)');
    }
    _pause();
  }

  void _syncAvatar(SettingsProvider settings) {
    if (_fallback) return;
    final api = ApiClient();
    final uri = Uri.tryParse(api.resolveUrl(settings.avatarUrl));
    final avatar = uri != null && uri.hasAuthority &&
            (uri.scheme == 'http' || uri.scheme == 'https')
        ? uri
        : null;
    final request = (avatar, settings.userId, settings.token.isNotEmpty);
    if (_avatarRequest == request) return;
    _avatarRequest = request;
    final server = Uri.tryParse(api.resolveUrl('/'));
    final local = avatar != null && server != null && server.hasAuthority &&
        avatar.origin == server.origin && avatar.path.startsWith('/uploads/');
    _setAvatar(local ? '' : avatar?.toString() ?? '');
    if (local) unawaited(_loadLocalAvatar(api, request));
  }

  Future<void> _loadLocalAvatar(ApiClient api, (Uri?, int, bool) request) async {
    try {
      final response = await api.dio.get<List<int>>(
        request.$1.toString(),
        options: Options(responseType: ResponseType.bytes, followRedirects: false),
      );
      final bytes = response.data;
      if (!mounted || _avatarRequest != request || bytes == null || bytes.isEmpty) return;
      final buffer = await ui.ImmutableBuffer.fromUint8List(Uint8List.fromList(bytes));
      final codec = await ui.instantiateImageCodecWithSize(buffer,
        getTargetSize: (width, height) => width >= height
            ? ui.TargetImageSize(width: width.clamp(1, 256))
            : ui.TargetImageSize(height: height.clamp(1, 256)),
      );
      try {
        final image = (await codec.getNextFrame()).image;
        try {
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          if (mounted && _avatarRequest == request && png != null) {
            _setAvatar('data:image/png;base64,${base64Encode(png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes))}');
          }
        } finally {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (_) {
      // The mirror keeps the nickname initial when an avatar is unavailable.
    }
  }

  void _setAvatar(String source) {
    _avatarSource = source;
    _js('roomSetAvatar(${jsonEncode(source)})');
  }

  void _js(String command) {
    if (_ready && !_fallback) {
      unawaited(_web!.runJavaScript(command).catchError((Object _) => _fail()));
    }
  }

  Future<void> _editIdentity(String event) async {
    final save = event.startsWith('profile:save:');
    final l10n = AppLocalizations.of(context)!;
    final settings = context.read<SettingsProvider>();
    final dio = ApiClient().dio;
    const path = '/api/v1/auth/profile';
    const fields = ['nickname', 'gender', 'birthday', 'height', 'weight'];
    int? request;
    try {
      final payload = event.substring('profile:save:'.length);
      final data = save ? jsonDecode(payload) as Map<String, dynamic> : null;
      request = save ? data!['request'] as int : int.tryParse(payload);
      if (request == null) return;
      final response = save
          ? await dio.put(path, data: {
              for (final key in fields)
                if (data!.containsKey(key)) key: data[key],
            })
          : await dio.get(path);
      final profile = UserProfile.fromJson(response.data as Map<String, dynamic>);
      if (!mounted) return;
      final values = {
        'username': profile.username,
        'nickname': profile.nickname,
        'gender': profile.gender,
        'birthday': profile.birthday,
        'height': profile.height,
        'weight': profile.weight,
      };
      final status = save ? l10n.profileSaveSuccess : '';
      _js('roomIdentityResult($request,${jsonEncode(values)},${jsonEncode(status)})');
      if (save && profile.nickname != settings.nickname) {
        unawaited(settings.setNickname(profile.nickname));
      }
    } catch (_) {
      if (!mounted || request == null) return;
      final message = save ? l10n.saveFailed : l10n.loadFailed;
      _js('roomIdentityResult($request,null,${jsonEncode(message)})');
    }
  }

  void _pause() => _js('roomPause(${!_visible || _background})');
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _background = state != AppLifecycleState.resumed;
    _pause();
  }

  bool get hasPhysicalLetter => _ready && !_fallback && _busy;

  Future<bool> flipLetter() async {
    if (!hasPhysicalLetter || _letterTurn != null) return false;
    final turn = Completer<bool>();
    _letterTurn = turn;
    _js('roomFlipLetter()');
    try {
      return await turn.future.timeout(const Duration(seconds: 3));
    } on TimeoutException {
      _fail();
      return false;
    } finally {
      _letterTurn = null;
    }
  }

  Future<void> openMemoryBookFor(int id) async {
    if (!mounted) return;
    if (_fallback || !_ready || !widget.letters.any((sender) => sender.id == id)) {
      await widget.onMemory?.call(id);
    } else {
      _js('roomOpenMemory($id)');
    }
  }

  void _closeBookPage() {
    setState(() => _bookPage = null);
    _syncRoomPointer();
    _js('roomReturn()');
  }

  void _finishDraft(bool created) {
    setState(() {
      _draftOpen = false;
      _draftLayout = null;
    });
    _js('roomDraft("leave")');
    _syncRoomPointer();
    if (created) unawaited(widget.onFriendCreated());
  }

  Future<void> _message(String event) async {
    if (!mounted || _fallback) return;
    if (event == 'boot') {
      final program = _roomProgram;
      _roomProgram = null;
      if (program != null) {
        try {
          await _web!.runJavaScript(program);
        } catch (_) {
          _fail();
        }
      }
      return;
    }
    if (event == 'ready') {
      _startup?.cancel();
      setState(() => _ready = true);
      _js('roomConfigure($_configuration)');
      _setAvatar(_avatarSource);
      _pause();
      _roomLock(RoomCardGate.locked);
      return;
    }
    if (event == 'failed') {
      _fail();
      return;
    }
    if (event == 'focused' || event == 'desk') {
      setState(() => _focused = event == 'focused');
      return;
    }
    if (event == 'book:closed') {
      if (_bookPage != null) {
        setState(() => _bookPage = null);
        _syncRoomPointer();
      }
      return;
    }
    if (event.startsWith('book:view:')) {
      final layout = BookPageLayout.fromJson(
          jsonDecode(event.substring(10)) as Map<String, dynamic>);
      if ((layout.section == 'album' || _bookSections.contains(layout.section)) &&
          widget.letters.any((sender) => sender.id == layout.friend)) {
        setState(() => _bookPage = layout);
        _syncRoomPointer();
      }
      return;
    }
    if (event == 'draft:enter') {
      _draftOpen = true;
      return;
    }
    if (event.startsWith('draft:view:') && _draftOpen) {
      final layout = LetterDraftLayout.fromJson(
          jsonDecode(event.substring(11)) as Map<String, dynamic>);
      final firstLayout = _draftLayout == null;
      if (firstLayout && layout.phase != 'writing') return;
      setState(() => _draftLayout = layout);
      if (firstLayout) {
        _syncRoomPointer();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _draftOpen && _draftLayout != null) {
            _js('roomDraft("ready")');
          }
        });
      }
      return;
    }
    // 卡片开着时 _busy 为真，这条要放在忙闸之前才收得到。
    if (event == 'letter:flipped' || event == 'letter:flipped:props') {
      final turn = _letterTurn;
      if (turn != null && !turn.isCompleted) {
        turn.complete(event == 'letter:flipped:props');
      }
      return;
    }
    if (event == 'card:dismiss') {
      RoomCardGate.dismissTop();
      return;
    }
    if (_busy || !_visible || _background) return;
    if (event.startsWith('profile:load:') || event.startsWith('profile:save:')) {
      await _editIdentity(event);
      return;
    }
    if (event.startsWith('life:friend:')) {
      final id = int.tryParse(event.substring('life:friend:'.length));
      if (id != null && widget.letters.any((sender) => sender.id == id)) {
        widget.onLifeFriend?.call(id);
      }
      return;
    }
    if (event.startsWith('chat:')) {
      final id = int.tryParse(event.substring(5));
      if (id == null || !widget.letters.any((sender) => sender.id == id)) {
        _js('roomCloseLetter()');
        return;
      }
      _busy = true;
      var openBook = false;
      try {
        openBook = await widget.onChat(id);
      } finally {
        if (mounted && !openBook) _js('roomCloseLetter()');
        _busy = false;
      }
      if (openBook) await openMemoryBookFor(id);
      return;
    }
    if (event == 'journal:diary' || event == 'journal:memo') {
      _busy = true;
      try {
        await widget.onJournalEntry(event.substring('journal:'.length));
      } finally {
        _busy = false;
      }
      return;
    }
    if (event.startsWith('room:')) {
      final id = event.substring(5);
      if (!_roomLabels(AppLocalizations.of(context)!).containsKey(id)) return;
      _busy = true;
      try {
        await widget.onRoom(id);
      } finally {
        _busy = false;
      }
      return;
    }
    if (event == 'router:check' || event.startsWith('router:save:')) {
      await _updateRouter(event);
      return;
    }
    switch (event) {
      case 'toolbox':
        _busy = true;
        try {
          await widget.onToolbox();
        } finally {
          _busy = false;
        }
      case 'album':
        await _openFallbackAlbum();
        break;
      case 'records':
        _busy = true;
        try {
          await widget.onRecords();
        } finally {
          _busy = false;
        }
      case 'weave':
        // 阁楼望远镜＝织网入口（2026-12-01 二批），复用记忆本 weave 条目。
        _busy = true;
        try {
          final open = widget.onMemoryEntry;
          if (open != null &&
              widget.memoryEntries.any((entry) => entry.key == 'weave')) {
            await open('weave');
          }
        } finally {
          _busy = false;
        }
      case 'state':
        _busy = true;
        try {
          await widget.onMyState();
        } finally {
          _busy = false;
        }
      case 'avatar':
        _busy = true;
        try {
          await widget.onAvatar?.call();
        } finally {
          _busy = false;
        }
      case 'pocket':
        _busy = true;
        try {
          await widget.onPocket(_handsetFace());
        } finally {
          if (mounted) _js('roomReturn()');
          _busy = false;
        }
      case 'experience':
      case 'system':
      case 'about':
        widget.onSetting(event);
    }
  }

  Future<void> _updateRouter(String event) async {
    if (_routerChecking) {
      if (event.startsWith('router:save:')) _pendingRouterSave = event;
      return;
    }
    final settings = context.read<SettingsProvider>();
    String? address;
    if (event.startsWith('router:save:')) {
      final value = event.substring('router:save:'.length).trim();
      final uri = Uri.tryParse(value);
      if (value.length > 240 || uri == null || !uri.hasAuthority ||
          uri.host.isEmpty || uri.userInfo.isNotEmpty || uri.hasFragment ||
          uri.hasQuery || (uri.scheme != 'http' && uri.scheme != 'https')) {
        return;
      }
      address = value.replaceFirst(RegExp(r'/+$'), '');
    } else if (settings.serverUrl.isEmpty) {
      return;
    }
    _routerChecking = true;
    _js('roomRouterChecking(true, false)');
    try {
      if (address != null && address != settings.serverUrl) {
        settings.setConnected(false);
        await settings.setServerUrl(address);
      }
      await settings.testConnection();
    } catch (_) {
      settings.setConnected(false);
    } finally {
      _routerChecking = false;
      if (mounted) _js('roomRouterChecking(false, ${settings.isConnected})');
    }
    final pending = _pendingRouterSave;
    _pendingRouterSave = null;
    if (mounted && pending != null) {
      await _updateRouter(pending);
    }
  }

  Rect? letterFace() {
    if (!hasPhysicalLetter) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) return null;
    final size = box.size;
    return Rect.fromCenter(
      center: box.localToGlobal(Offset(size.width / 2, size.height * .52)),
      width: (size.width * .865).clamp(0.0, size.height * .52),
      height: size.height * .81,
    );
  }

  Rect? _handsetFace() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final size = box.size;
    if (size.isEmpty) return null;
    // Match the centered screen of the lifted phone in the room renderer.
    final height = (size.height * .73).clamp(0.0, size.width * 1.535);
    return Rect.fromCenter(
      center: box.localToGlobal(size.center(Offset.zero)),
      width: height * .506 * .96,
      height: height * .98,
    );
  }

  Map<String, String> _roomLabels(AppLocalizations l10n) => {
        'living': l10n.roomLiving,
        'bedroom': l10n.roomBedroom,
        'kitchen': l10n.roomKitchen,
        'bathroom': l10n.roomBathroom,
        'attic': l10n.roomAttic,
      };

  Future<void> _openFallbackAlbum() async {
    final l10n = AppLocalizations.of(context)!;
    final friend = widget.letters.isEmpty ? 0 : await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.albumTitle),
        children: [
          for (final sender in widget.letters)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(sender.id),
              child: Text(sender.name),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(0),
            child: Text(l10n.albumAllImages),
          ),
        ],
      ),
    );
    if (friend == null || !mounted) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => AlbumScreen(characterId: friend == 0 ? null : friend),
    ));
  }

  Future<void> _chooseFallbackLetter() async {
    final l10n = AppLocalizations.of(context)!;
    final id = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.windowHomeRead),
        children: [
          for (final sender in widget.letters)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(sender.id),
              child: Text(sender.name),
            ),
        ],
      ),
    );
    if (id != null && mounted && await widget.onChat(id)) await openMemoryBookFor(id);
  }

  @override
  void dispose() {
    _startup?.cancel();
    RoomCardGate.detach(_roomLock);
    RoomCardGate.lockedListenable.removeListener(_syncRoomPointer);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    if (_fallback) {
      return ListView(children: [
        for (final (label, callback) in <(String, VoidCallback)>[
          if (widget.letters.isNotEmpty) (l.windowHomeRead, _chooseFallbackLetter),
          (l.createFriend, widget.onCreateFriend),
          (l.bedsideJournal, () => widget.onJournal()),
          (l.shelfToolbox, () => widget.onToolbox()),
          (l.shelfRecords, () => widget.onRecords()),
          (l.albumTitle, _openFallbackAlbum),
          if (widget.bookDefaultFriend case final id? when widget.onMemory != null)
            (l.memoryBook, () => openMemoryBookFor(id)),
          if (widget.onLife case final openLife?) (l.aiLife, openLife),
          for (final room in _roomLabels(l).entries)
            (room.value, () => widget.onRoom(room.key)),
          (l.tabAiInteraction, () => widget.onPocket(null)),
          (l.profileEditInfo, widget.onProfile),
          (l.settingsTitle, widget.onOpenSettings),
        ])
          ListTile(title: Text(label), onTap: callback),
      ]);
    }
    return PopScope(
        canPop: !_focused,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop || !_focused) return;
          if (_letterDraft.currentState case final draft?) {
            draft.back();
          } else if (_bookOverlay.currentState case final book?) {
            unawaited(book.back());
          } else if (_draftOpen) {
            _finishDraft(false);
          } else {
            _js('roomReturn()');
          }
        },
        child: Stack(fit: StackFit.expand, children: [
          if (_web != null)
            WebViewWidget(controller: _web!, gestureRecognizers: {
              Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)
            }),
          if (_draftLayout case final layout?)
            LetterDraftOverlay(
              key: _letterDraft,
              layout: layout,
              onSceneAction: (action) => _js('roomDraft(${jsonEncode(action)})'),
              onClose: _finishDraft,
            ),
          if (_bookPage case final layout?)
            BookPageOverlay(
              key: _bookOverlay,
              layout: layout,
              friends: [for (final sender in widget.letters)
                (id: sender.id, name: sender.name)],
              onSelect: (id) => _js('roomBookSelect($id)'),
              onClose: _closeBookPage,
            ),
          if (!_ready)
            const ColoredBox(
                color: Color(0xff554b3f),
                child: Center(child: CircularProgressIndicator())),
        ]));
  }
}
