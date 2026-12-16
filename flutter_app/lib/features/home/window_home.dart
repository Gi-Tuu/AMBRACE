import 'package:ai_companion/services/house_weather.dart';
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
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import '../home/room_surface.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:ai_companion/l10n/ui_language_host.dart';
import '../../models/user_profile.dart';
import '../../providers/settings_provider.dart';
import '../../services/api_client.dart';
import '../../config/support_config.dart';
import '../phone/app_album.dart';
import 'book_page_overlay.dart';
import 'announce_slips.dart';
import 'letter_cassette_controls.dart';
import 'letter_draft_overlay.dart';
import 'island_lang_bubble.dart';
import 'room_object_route.dart';
import 'shelf_workbook.dart';

const _assets = 'assets/window_home';

@visibleForTesting
// 贴图在 boot 后、执行 room.js 前分批交给页面，避免整包再次 base64 编码。
Future<List<String>> buildWindowTextureCommands() async {
  final names = [
      'garden.webp',
      'bindings.webp',
      'painted-frame.webp',
      'stationery.webp',
      'parchment.webp',
      'seal.webp',
      'porcelain.webp',
      'pillow-logo.webp',
      // 作者本人的微信赞赏码，点支持作者里的微信泡泡时印在三维纸卡上。
      'reward-qrcode.webp',
      for (final material in ['walnut', 'linen', 'plaster', 'floor'])
        for (final map in ['color', 'rough', 'normal']) '$material-$map.webp'
    ];
  final textures = await loadRoomTextureDataUrls({
    for (final name in names) name: '$_assets/$name',
  });
  return roomTextureCommands("roomTextures", textures);
}

Future<String> buildWindowRoomDocument() async => (await _loadRoomDocument()).html;

Future<({String html, String program})> _loadRoomDocument() async {
  final parts = await Future.wait([
    for (final file in ['room.html', 'three.min.js', 'draft.js', 'letter_props.js', 'room.js'])
      rootBundle.loadString('$_assets/$file'),
  ]);
  // Keep the offline scene below Chromium's 2 MiB data URL limit.
  final style = RegExp(r'<style>(.*?)</style>', dotAll: true).firstMatch(parts[0])!;
  final html = parts[0]
      .replaceRange(style.start, style.end,
          '<style id="room-styles">body { visibility: hidden; }</style>')
      .replaceFirst('<script src="three.min.js"></script>',
          '<script>${parts[1]}</script>')
      .replaceFirst('<script src="../scene_materials/model_hits.js"></script>', '')
      .replaceFirst('<script src="../scene_materials/finishes.js"></script>', '')
      .replaceFirst('<script src="../scene_materials/window_light.js"></script>', '')
      .replaceFirst('<script src="../scene_materials/room_audio.js"></script>', '')
      .replaceFirst('<script src="../scene_materials/bed_textiles.js"></script>', '')
      .replaceFirst('<script src="draft.js"></script>', '')
      .replaceFirst('<script src="letter_props.js"></script>', '')
      .replaceFirst('<script src="room.js"></script>',
          '<script>window.RoomBridge.postMessage("boot")</script>');
  final css = jsonEncode(style.group(1)!);
  // 「选择房间」钥匙盘：与 小家 共用同一份（assets/room_keys/room_keys.js）
  final keys = await rootBundle.loadString('assets/room_keys/room_keys.js');
  final hits = await rootBundle.loadString('assets/scene_materials/model_hits.js');
  final finishes = await rootBundle.loadString('assets/scene_materials/finishes.js');
  final lighting = await rootBundle.loadString('assets/scene_materials/window_light.js');
  final audio = await rootBundle.loadString('assets/scene_materials/room_audio.js');
  // 织网星空（织库）：阁楼望远镜点下去后盖在场景上的三维界面。
  final sky = await rootBundle.loadString('assets/weave_sky/weave_sky.js');
  final bedTextiles = await rootBundle.loadString('assets/scene_materials/bed_textiles.js');
  final faces = <String>[];
  for (final entry in {'HouseScript':'GreatVibes','HouseDisplayHan':'HouseDisplayHan'}.entries) {
    final data = await rootBundle.load('assets/house_fonts/${entry.value}.ttf');
    final encoded = base64Encode(data.buffer.asUint8List(data.offsetInBytes,data.lengthInBytes));
    faces.add("new FontFace('${entry.key}', 'url(data:font/ttf;base64,$encoded)').load().then(f=>document.fonts.add(f))");
  }
  final program = "void Promise.allSettled([${faces.join(',')}]).then(()=>{"
      "document.querySelector('#room-styles').textContent = $css;"
      "\n$hits\n$finishes\n$lighting\n$audio\n$bedTextiles\n$keys"
      "\n$sky"
      "\n${parts[2]}\n${parts[3]}\n${parts[4]}\n});";
  return (html: html, program: program);
}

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
      this.drawerEdge,
      required this.onChat,
      required this.onFriendCreated,
      required this.onJournalEntry,
      required this.onMirrorEntry,
      required this.onWeaveLibrary,
      required this.memoryEntries,
      required this.bookDefaultFriend,
      required this.lifeTabs,
      this.lifeFriendId,
      this.lifeLoading = false,
      this.onLifeFriend,
      required this.lifeEntries,
      required this.lifeEmpty,
      required this.onPocket,
      this.onAvatar,
      required this.onSystem,
      required this.onAgreement,
      required this.onRoom,
      required this.letters});
  final Positioned? drawerEdge;
  final Future<bool> Function(int, bool) onChat;
  final Future<void> Function() onFriendCreated;
  final Future<void> Function(String entry) onJournalEntry;
  final Future<void> Function(String entry, [Rect? noteRect]) onMirrorEntry;

  final Future<void> Function(String domain, int? characterId) onWeaveLibrary;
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

  /// 镜子近景点击＝头像操作（2026-12-01 二批），null 时事件忽略。
  final Future<void> Function()? onAvatar;
  final Future<void> Function(String) onRoom;
  final VoidCallback onSystem, onAgreement;
  final List<LetterSender> letters;
  @override
  WindowHomeState createState() => WindowHomeState();
}

class WindowHomeState extends State<WindowHome> with WidgetsBindingObserver {
  static Future<({String html, String program})>? _document;
  static final Future<PackageInfo> _packageInfo = PackageInfo.fromPlatform();
  String? _roomProgram;
  int? _pendingMemory;
  final _letterDraft = GlobalKey<LetterDraftOverlayState>();
  LetterDraftLayout? _draftLayout;
  /// 系统卷轴垂布在屏幕 CSS 像素下的矩形，场景上报，供 Flutter 文字贴合。
  final ValueNotifier<Rect?> scrollClothRect = ValueNotifier<Rect?>(null);
  /// 编辑好友 3D 纸面矩形（场景上报），Flutter 文字据此贴合。
  final ValueNotifier<Rect?> editPaperRect = ValueNotifier<Rect?>(null);
  /// 用户协议卷轴纸面矩形（场景上报），Flutter 把协议文字贴在其上。
  final ValueNotifier<Rect?> agreementRect = ValueNotifier<Rect?>(null);
  final _bookOverlay = GlobalKey<BookPageOverlayState>();
  BookPageLayout? _bookPage;
  bool _draftOpen = false;
  Completer<bool>? _letterTurn;
  int _toolRequest = 0;
  Completer<String?>? _toolReply;

  Future<String?> letterToolAt(Offset global) async {
    final canvas = _sceneKey.currentContext?.findRenderObject();
    if (!hasPhysicalLetter || canvas is! RenderBox || !canvas.hasSize) return null;
    final local = canvas.globalToLocal(global);
    final reply = Completer<String?>();
    _toolReply?.complete(null);
    _toolReply = reply;
    final id = ++_toolRequest;
    _js('roomLetterToolAt($id,${local.dx/canvas.size.width},${local.dy/canvas.size.height})');
    try {
      return await reply.future.timeout(const Duration(seconds: 1), onTimeout: () => null);
    } finally {
      if (_toolReply == reply) _toolReply = null;
    }
  }
  RoomSurfaceController? _web;
  Timer? _startup;
  bool _ready = false,
      _fallback = false,
      _focused = false,
      _busy = false,
      _background = false;
  String _configuration = '';
  String _version = '';
  bool _routerChecking = false;
  String? _pendingRouterSave;
  (Uri?, int, bool)? _avatarRequest;
  String _avatarSource = '';
  bool _visible = true;
  Rect? _islandLangRect;
  bool _islandLangExpanded = false;

  /// 喇叭喷纸条：喇叭口位置、朝向与画布尺寸来自场景上报，收纸时先让纸条吸回喇叭口再撤掉。
  Offset? _announceMouth;
  Offset? _announceDir;
  Size? _announceScreen;
  bool _announceClosing = false;
  final ValueNotifier<int> _announceMore = ValueNotifier<int>(0);
  final ValueNotifier<int> _announceOutside = ValueNotifier<int>(0);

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
    HouseWeather.instance.addListener(_syncWeather);
    WidgetsBinding.instance.addObserver(this);
    RoomCardGate.attach(_roomLock);
    RoomCardGate.lockedListenable.addListener(_syncRoomPointer);
    _syncRoomPointer();
    if (!roomSurfaceAvailable) {
      _fallback = true;
    } else {
      unawaited(_start());
    }
    unawaited(_loadVersion());
  }

  /// 抱枕上印的版本号：取到后直接推给场景，同时进配置兜底。
  Future<void> _loadVersion() async {
    try {
      final info = await _packageInfo;
      if (!mounted) return;
      _version = 'v${info.version}'
          '${info.buildNumber.isNotEmpty ? ' (${info.buildNumber})' : ''}';
      _js('roomVersion(${jsonEncode(_version)})');
    } catch (_) {
      // 取不到版本号就只印 logo。
    }
  }

  Future<void> _start() async {
    try {
      final web = RoomSurfaceController();
      _web = web;
      await web.initialize((message) { if (mounted && _web == web) _message(message); });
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
    _startup?.cancel();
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
      'lang': Localizations.localeOf(context).toLanguageTag(),
      'night': Theme.of(context).brightness == Brightness.dark,
      'still': settings.reduceMotion ||
          MediaQuery.disableAnimationsOf(context),
      'blur': settings.reduceBlur,
      'showLabels': settings.showRoomLabels,
      'ambientSound': settings.ambientSound,
      'letterPrevious': MaterialLocalizations.of(context).previousPageTooltip,
      'letterNext': MaterialLocalizations.of(context).nextPageTooltip,
      'letters': [
        for (final item in widget.letters)
          {
            'id': item.id,
            'name': item.name,
            'unread': item.unread,
            'lifeSpecial': l.cupRoleSpecial(item.name),
          },
      ],
      'window': l.windowHomeLook,
      'life': widget.lifeFriendId == null ? '' : l.aiLife,
      'memory': widget.bookDefaultFriend == null ? '' : l.memoryBook,
      'memoryTitle': l.memoryBook,
      'album': l.albumTitle,
      'bookDefaultFriend': widget.bookDefaultFriend,
      'memoryEntries': [
        for (final entry in widget.memoryEntries)
          if (BookPageLayout.sections.contains(entry.key))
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
      'weave': l.roomTelescope,
      // 织网星空界面上的文案（旋钮维度名/取值、铭牌、加载与空态），由场景侧透传给组件。
      'weaveLabels': {
        'title': l.weaveLibraryTitle,
        'countUnit': l.weaveSkyCountUnit,
        'time': l.sheetTime,
        'character': l.memorySourceCharacter,
        'mood': l.mood,
        'all': l.memoryAll,
        'near7': l.weaveNear7Days,
        'focus': l.weaveFocusWheel,
        'near30': l.weaveNear30Days,
        'domainShared': l.weaveAllDomain,
        'domainPrivate': l.weavePrivateDomain,
        'back': l.weaveLeaveEyepiece,
        'chart': l.weaveObservationChart,
        'browse': l.weaveBrowseCards,
        'collapse': l.collapse,
        'previous': MaterialLocalizations.of(context).previousPageTooltip,
        'next': MaterialLocalizations.of(context).nextPageTooltip,
        'loading': l.channelBindingLoading,
        'error': l.weaveCardsLoadFail,
        'empty': l.weaveNoCards,
      },
      'stand': l.windowHomeStand,
      'roomPicker': l.roomPicker,
      'rooms': {
        'living': l.roomLiving,
        'kitchen': l.roomKitchen,
        'bathroom': l.roomBathroom,
        'bedroom': l.roomGuest,
        'master': l.roomMaster,
        'attic': l.roomAttic,
      },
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
      'islandMotion': l.reduceMotionLabel,
      'islandBlur': l.reduceBlurLabel,
      'islandLang': l.language,
      'islandLabels': l.hideRoomLabels,
      'islandSound': settings.ambientSound ? l.muteAmbience : l.unmuteAmbience,
      'system': l.groupSystem,
      'about': l.groupAbout,
      'support': l.supportAuthor,
      // 环绕爱心的图标按钮的读屏名，随语言切换。
      'supportLabels': {
        'wechat': l.wechatReward,
        'aifadian': l.donateSupport,
        'douyin': l.followDouyin,
        'qq': l.joinQQGroup,
        'github': l.projectRepo,
        'x': l.xAccount,
        'telegram': l.telegramChannel,
        'discord': l.discordCommunity,
      },
      'supportValues': _supportValues,
      'supportUnavailable': l.notConfigured,
      'supportInvalid': l.invalidLink,
      'supportCopy': l.copy,
      'agreement': l.userAgreementTitle,
      'announcement': l.updateAnnouncement,
      'version': _version,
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
      'bio': l.profileBio,
      'state': l.profileMyState,
      // 贝壳上的琉璃花：八片花瓣的名字（顺序＝八维顺序）。
      'stateLabels': [
        l.mood,
        l.stateTemp,
        l.stateDesire,
        l.statePossessiveness,
        l.stateFatigue,
        l.stateSensitivity,
        l.stateComfort,
        l.stateAnger,
      ],
      'relationship': l.goalTypeRelationship,
      'door': l.roomDoor,
      'nickname': settings.nickname,
      'phone': l.roomSharedScreen,
      'journal': l.bedsideJournal,
      'journalActions': {
        'diary': l.diary,
        'memo': l.memoTitle,
        'diary-history': l.myDiary,
        'memo-history': l.myMemos,
      },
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

  void _syncWeather() {
    final weather = HouseWeather.instance;
    _js('window.setHouseWeather?.(${weather.code},${weather.south})');
  }

  void _js(String command) {
    if (_ready && !_fallback) {
      unawaited(_web!.runJavaScript(command).catchError((Object _) => _fail()));
    }
  }

  int _weaveGraphRequest = 0;

  /// 取织库图数据（节点 + 关联边）推给场景里的织网星空；失败就把错误文案推回去。
  Future<void> _loadWeaveGraph(String domain) async {
    final request = ++_weaveGraphRequest;
    final l10n = AppLocalizations.of(context)!;
    try {
      final data = await ApiClient().getWeaveGraph(domain: domain);
      if (!mounted || request != _weaveGraphRequest) return;
      final payload = jsonEncode({
        'domain': domain,
        'nodes': data['nodes'],
        'edges': data['edges'],
        'characters': data['characters'],
      });
      _js('if (window.WeaveSky) WeaveSky.setGraph($payload);');
    } catch (_) {
      if (!mounted || request != _weaveGraphRequest) return;
      _js('if (window.WeaveSky) WeaveSky.setError(${jsonEncode(l10n.weaveCardsLoadFail)});');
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

  /// 贝壳上的琉璃花与后端八维状态同步：读不到就保持原样，不打断房间。
  Future<void> _syncUserState(String event) async {
    const keys = [
      'mood',
      'body_temp',
      'desire',
      'possessiveness',
      'fatigue',
      'sensitivity',
      'comfort',
      'anger',
    ];
    final api = ApiClient();
    try {
      if (event.startsWith('state:save:')) {
        final raw = jsonDecode(event.substring('state:save:'.length));
        if (raw is! List || raw.length != keys.length) return;
        final values = [
          for (final item in raw)
            (item is num ? item.round() : 0).clamp(0, 100),
        ];
        await api.updateUserStates({
          for (var i = 0; i < keys.length; i++) keys[i]: values[i],
        });
        if (mounted) _js('roomFlowerSet(${jsonEncode(values)})');
        return;
      }
      final state = await api.getUserStates();
      if (mounted) _js('roomFlowerSet(${jsonEncode(state.toValues())})');
    } catch (_) {
      // 状态读/写失败时贝壳上的花保持现状。
    }
  }

  void _pause() => _js('roomPause(${!_visible || _background})');  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _background = state != AppLifecycleState.resumed;
    _pause();
  }

  bool get hasPhysicalLetter => _ready && !_fallback && _busy;

  /// 从「其他房间」（小家的客厅／厨房／浴室等页面）退回来时调用：
  /// 普通返回恢复当初选钥匙的状态。
  void restoreRoomPicker() => _js('roomRestoreExits()');

  /// 从小家的房间页挑中「阁楼」退回来时调用：直接进这间屋子的阁楼。
  void visitFromRoom(String id) => _js('roomVisitFromRoom(${jsonEncode(id)})');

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
    if (_fallback || !widget.letters.any((sender) => sender.id == id)) return;
    if (!_ready) {
      _pendingMemory = id;
      return;
    }
    _js('roomOpenMemory($id)');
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

  static const _supportValues = <String, String>{
    'aifadian': SupportConfig.aifadianUrl,
    'github': SupportConfig.githubUrl,
    'x': SupportConfig.xUrl,
    'telegram': SupportConfig.telegramUrl,
    'discord': SupportConfig.discordUrl,
    'douyin': SupportConfig.douyinId,
    'qq': SupportConfig.qqGroup,
  };

  // Only the link or copy action on an expanded badge reaches the host.
  Future<void> _supportTap(String key) async {
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    final text = _supportValues[key]?.trim() ?? '';
    String feedback;
    if (text.isEmpty) {
      feedback = l10n.notConfigured;
    } else if (key == 'douyin' || key == 'qq') {
      try {
        await Clipboard.setData(ClipboardData(text: text));
        feedback = l10n.copiedText(text);
      } catch (_) {
        feedback = l10n.accountAdminFailed;
      }
    } else {
      final uri = Uri.tryParse(text);
      if (uri == null || !uri.hasAuthority || (uri.scheme != 'http' && uri.scheme != 'https')) {
        feedback = l10n.invalidLink;
      } else {
        try {
          if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
        } catch (_) {
          // The browser or device can decline an external application launch.
        }
        feedback = l10n.openFailed(text);
      }
    }
    if (mounted && messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(feedback)));
    }
  }

  Future<void> _message(String event) async {
    if (!mounted || _fallback) return;
    if (event == 'boot') {
      final program = _roomProgram;
      _roomProgram = null;
      if (program != null) {
        try {
          for (final command in await buildWindowTextureCommands()) {
            if (!mounted || _fallback) return;
            await _web!.runJavaScript(command);
          }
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
      _syncWeather();
      _js('roomConfigure($_configuration)');
      if (_pendingMemory case final id?) {
        _pendingMemory = null;
        unawaited(openMemoryBookFor(id));
      }
      _setAvatar(_avatarSource);
      // 房间一就绪就把真实八维状态推给场景，贝壳上的花按状态长短显示。
      unawaited(_syncUserState('state:open'));
      _pause();
      _roomLock(RoomCardGate.locked);
      return;
    }
    if (event == 'failed') {
      _fail();
      return;
    }
    if (event == 'focused' || event == 'desk') {
      setState(() {
        _focused = event == 'focused';
        if (event == 'desk') {
          _islandLangRect = null;
          _islandLangExpanded = false;
        }
        // 兜底：镜头已经离开收纳盒，纸条必须收掉。
        if (_announceMouth != null) {
          _announceMouth = null;
          _announceDir = null;
          _announceScreen = null;
          _announceClosing = false;
        }
      });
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
      if ((layout.section == 'album' || BookPageLayout.sections.contains(layout.section)) &&
          widget.letters.any((sender) => sender.id == layout.friend)) {
        setState(() => _bookPage = layout);
        _syncRoomPointer();
      }
      return;
    }
    if (event.startsWith('editpaper:view:')) {
      final m = jsonDecode(event.substring(15)) as Map<String, dynamic>;
      editPaperRect.value = Rect.fromLTWH(
        (m['left'] as num).toDouble(),
        (m['top'] as num).toDouble(),
        (m['width'] as num).toDouble(),
        (m['height'] as num).toDouble(),
      );
      return;
    }
    if (event.startsWith('scroll:view:')) {
      final m = jsonDecode(event.substring(12)) as Map<String, dynamic>;
      scrollClothRect.value = Rect.fromLTWH(
        (m['left'] as num).toDouble(),
        (m['top'] as num).toDouble(),
        (m['width'] as num).toDouble(),
        (m['height'] as num).toDouble(),
      );
      return;
    }
    // 编辑磁带的真实轮廓：面板开着时 _busy 为真，必须放在忙闸之前。
    if (event.startsWith('edit:tape:outline:')) {
      final canvas = _sceneBox;
      if (canvas != null) {
        TapeSilhouette.canvasRect.value =
            canvas.localToGlobal(Offset.zero) & canvas.size;
      }
      TapeSilhouette.update(event.substring('edit:tape:outline:'.length));
      return;
    }
    if (event.startsWith('letter:tool:')) {
      final parts = event.split(':');
      if (parts.length == 4 && int.tryParse(parts[2]) == _toolRequest) {
        _toolReply?.complete(parts[3]);
        _toolReply = null;
      }
      return;
    }
    if (event.startsWith('draft:pick:') && _draftOpen) {
      _letterDraft.currentState?.handleModelTap(event.substring(11));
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
    // 琉璃花：点开时取真实状态，松手时把八维数值落库（拉到哪存到哪）。
    if (event == 'state:open' || event.startsWith('state:save:')) {
      await _syncUserState(event);
      return;
    }
    // 织网星空：组件盖在场景上后向宿主要图数据（节点 + 关联边），取回再推回场景。
    if (event.startsWith('weave:request:')) {
      final domain =
          event.substring('weave:request:'.length) == 'private' ? 'private' : 'shared';
      await _loadWeaveGraph(domain);
      return;
    }
    // 关系网：场景先虚化，绳子与拍立得由 Flutter 浮层挂出来；收起后把虚化撤掉。
    if (event == 'relation:open') {
      _busy = true;
      try {
        await widget.onMirrorEntry('relationship');
      } finally {
        _busy = false;
        _js('roomRelation(false)');
      }
      return;
    }
    // 个人描述＝贴在镜框左下角的手撕便签：场景上报便签矩形，Flutter 按它贴上去。
    if (event.startsWith('bio:open:')) {
      final rect = _bioNoteRect(event.substring('bio:open:'.length));
      _busy = true;
      try {
        await widget.onMirrorEntry('bio', rect);
      } finally {
        _busy = false;
        _js('roomBio(false)');
      }
      return;
    }
    // 空岛近景：树气泡选语言；底座按住管动效、云散一半管模糊。
    if (event.startsWith('island:open:')) {
      final rect = _rawSceneRect(event.substring('island:open:'.length));
      if (rect != null) setState(() => _islandLangRect = rect);
      return;
    }
    if (event == 'island:lang') {
      setState(() => _islandLangExpanded = !_islandLangExpanded);
      return;
    }
    // 离开空岛近景（回收纳盒或回桌面）：气泡跟着岛一起收掉。
    if (event == 'island:close') {
      if (_islandLangRect != null || _islandLangExpanded) {
        setState(() {
          _islandLangRect = null;
          _islandLangExpanded = false;
        });
      }
      return;
    }
    if (event == 'island:motion') {
      final s = context.read<SettingsProvider>();
      unawaited(s.setReduceMotion(!s.reduceMotion));
      return;
    }
    if (event == 'island:sound') {
      final settings = context.read<SettingsProvider>();
      unawaited(settings.setAmbientSound(!settings.ambientSound));
      return;
    }
    if (event == 'island:labels') {
      final s = context.read<SettingsProvider>();
      unawaited(s.setShowRoomLabels(!s.showRoomLabels));
      return;
    }
    if (event == 'island:blur') {
      final s = context.read<SettingsProvider>();
      unawaited(s.setReduceBlur(!s.reduceBlur));
      return;
    }
    // 更新公告：喇叭飞到屏幕左侧、喇叭口朝右喷纸条；点喇叭再喷一条，点纸条看详情。
    if (event.startsWith('announce:open:')) {
      final view = _announceView(event.substring('announce:open:'.length));
      if (view == null) return;
      setState(() {
        _announceMouth = view.$1;
        _announceDir = view.$2;
        _announceScreen = view.$3;
        _announceClosing = false;
      });
      return;
    }
    if (event == 'announce:more') {
      _announceMore.value++;
      return;
    }
    if (event == 'announce:outside') {
      _announceOutside.value++;
      return;
    }
    if (event == 'announce:close') {
      if (_announceMouth != null && !_announceClosing) {
        setState(() => _announceClosing = true);
      }
      return;
    }
    if (event == 'card:dismiss') {
      RoomCardGate.dismissTop();
      return;
    }
    if (_busy || !_visible || _background) return;
    if (event.startsWith('weave:library:')) {
      final parts = event.split(':');
      if (parts.length != 4) return;
      final domain = parts[2] == 'private' ? 'private' : 'shared';
      final id = int.tryParse(parts[3]);
      final characterId = widget.letters.any((sender) => sender.id == id) ? id : null;
      _busy = true;
      try {
        await widget.onWeaveLibrary(domain, characterId);
      } finally {
        _busy = false;
        if (mounted) _js('window.roomResumeWeaveSky?.()');
      }
      return;
    }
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
    if (event.startsWith('chat:') || event.startsWith('chat-back:')) {
      final id = int.tryParse(event.split(':').last);
      if (id == null || !widget.letters.any((sender) => sender.id == id)) {
        _js('roomCloseLetter()');
        return;
      }
      _busy = true;
      var openBook = false;
      try {
        openBook = await widget.onChat(id, event.startsWith('chat-back:'));
      } finally {
        if (mounted && !openBook) _js('roomCloseLetter()');
        _busy = false;
      }
      if (openBook) await openMemoryBookFor(id);
      return;
    }
    if (const {
      'journal:diary',
      'journal:memo',
      'journal:diary-history',
      'journal:memo-history',
    }.contains(event)) {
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
      if (id != 'restore' && !_roomLabels(AppLocalizations.of(context)!).containsKey(id)) return;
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
    if (event.startsWith('support:tap:')) {
      await _supportTap(event.substring('support:tap:'.length));
      return;
    }
    switch (event) {
      case 'album':
        await _openAlbumIndex();
        break;
      case 'weave':
        _busy = true;
        try {
          await widget.onWeaveLibrary('shared', null);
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
      case 'system':
        widget.onSystem();
      case 'agreement':
        widget.onAgreement();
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

  LetterCassetteScene? get editCassetteScene =>
      _ready && !_fallback ? _placeEditCassette : null;

  EditPaperScene? get editPaperScene =>
      _ready && !_fallback ? _placeEditPaper : null;

  void _placeEditPaper(EditPaperPose? pose) {
    if (!mounted) return;
    if (pose == null) {
      _js('roomEditPaper(null)');
      editPaperRect.value = null;
      return;
    }
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final center = box.globalToLocal(pose.center);
    _js('roomEditPaper(${jsonEncode([center.dx, center.dy, pose.width, pose.height,
        pose.back, pose.turn, pose.formT])})');
  }

  AgreementScrollScene? get agreementScrollScene =>
      _ready && !_fallback ? _placeAgreement : null;

  void _placeAgreement(AgreementScrollPose? pose) {
    if (!mounted) return;
    if (pose == null) {
      _js('roomAgreement(null)');
      agreementRect.value = null;
      return;
    }
    // pose.center 已由协议卡片按自身全屏坐标系给出，直接用；
    // 不取 RenderBox、不做 globalToLocal（那会把坐标再偏一次）。
    final center = pose.center;
    final h = pose.height * pose.open;
    agreementRect.value = Rect.fromLTWH(
      center.dx - pose.width / 2, center.dy - h / 2, pose.width, h);
    _js('roomAgreement(${jsonEncode([center.dx, center.dy, pose.width,
        pose.height, pose.open])})');
  }

  /// 镜框左下角那块便签在屏幕上的矩形：场景按镜框投影上报（CSS 像素），
  /// 这里换算到 Flutter 全局坐标并夹在屏幕内（留出图钉与纸角的余量）。
  Rect? _bioNoteRect(String payload) {
    try {
      final data = jsonDecode(payload);
      if (data is! List || data.length < 4) return null;
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return null;
      final topLeft = box.localToGlobal(
          Offset((data[0] as num).toDouble(), (data[1] as num).toDouble()));
      final size = Size((data[2] as num).toDouble(), (data[3] as num).toDouble());
      final screen = MediaQuery.sizeOf(context);
      var rect = topLeft & size;
      final dx = rect.left < 14
          ? 14 - rect.left
          : rect.right > screen.width - 14
              ? screen.width - 14 - rect.right
              : 0.0;
      final dy = rect.top < 14
          ? 14 - rect.top
          : rect.bottom > screen.height - 14
              ? screen.height - 14 - rect.bottom
              : 0.0;
      return rect.shift(Offset(dx, dy));
    } catch (_) {
      return null;
    }
  }

  /// 场景上报的纯 CSS 像素矩形（相对画布原点），供 Stack 内联浮层直接贴位。
  Rect? _rawSceneRect(String payload) {
    try {
      final data = jsonDecode(payload);
      if (data is! List || data.length < 4) return null;
      return Rect.fromLTWH(
        (data[0] as num).toDouble(),
        (data[1] as num).toDouble(),
        (data[2] as num).toDouble(),
        (data[3] as num).toDouble(),
      );
    } catch (_) {
      return null;
    }
  }

  /// 场景上报的喇叭口位置、喇叭口朝向与画布尺寸，纸条从喇叭口喷出去再掉下来。
  (Offset, Offset, Size)? _announceView(String payload) {
    try {
      final data = jsonDecode(payload) as Map<String, dynamic>;
      final mouth = data['mouth'] as List?;
      if (mouth == null || mouth.length < 2) return null;
      final dir = data['dir'] as List?;
      return (
        Offset((mouth[0] as num).toDouble(), (mouth[1] as num).toDouble()),
        dir != null && dir.length >= 2
            ? Offset((dir[0] as num).toDouble(), (dir[1] as num).toDouble())
            : const Offset(1, 0),
        Size(
          (data['width'] as num).toDouble(),
          (data['height'] as num).toDouble(),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  GearScrollScene? get gearScrollScene =>
      _ready && !_fallback ? _placeGearScroll : null;

  void _placeGearScroll(GearScrollPose? pose) {
    if (!mounted) return;
    if (pose == null) {
      _js('roomScroll(null)');
      return;
    }
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final center = box.globalToLocal(pose.center);
    _js('roomScroll(${jsonEncode([center.dx, center.dy, pose.width, pose.roll, pose.length])})');
  }

  /// 3D 场景画布的真实盒子：磁带的归一化轮廓要按它的原点与尺寸换算。
  final GlobalKey _sceneKey = GlobalKey();

  RenderBox? get _sceneBox {
    final found = _sceneKey.currentContext?.findRenderObject();
    return found is RenderBox && found.hasSize ? found : null;
  }

  void _placeEditCassette(LetterCassettePose? pose) {
    if (!mounted) return;
    if (pose == null) {
      TapeSilhouette.update('null');
      _js('roomEditCassette(null)');
      return;
    }
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final center = box.globalToLocal(pose.center);
    final data = [center.dx, center.dy, pose.width, pose.lift];
    _js('roomEditCassette(${jsonEncode(data)})');
  }

  final letterFaceRect = ValueNotifier<Rect?>(null);

  bool _onRoomSizeChanged(SizeChangedLayoutNotification notification) {
    if (hasPhysicalLetter) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && hasPhysicalLetter) letterFaceRect.value = letterFace();
      });
    }
    return false;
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

  Future<void> _openAlbumIndex() async {
    final l10n = AppLocalizations.of(context)!;
    final friend = widget.letters.isEmpty ? 0 : await showPaperIndex(
      context,
      title: l10n.albumTitle,
      entries: [
        for (final sender in widget.letters) (value: sender.id, label: sender.name),
        (value: 0, label: l10n.albumAllImages),
      ],
    );
    if (friend == null || !mounted) return;
    await showRoomObject(
      context,
      paper: true,
      handset: true,
      builder: (_) => ShelfWorkbook(
        title: l10n.albumTitle,
        showBack: false,
        body: AlbumScreen(characterId: friend == 0 ? null : friend, onPaper: true),
      ),
    );
  }

  @override
  void dispose() {
    HouseWeather.instance.removeListener(_syncWeather);
    scrollClothRect.dispose();
    editPaperRect.dispose();
    letterFaceRect.dispose();
    agreementRect.dispose();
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
      return Stack(fit: StackFit.expand, children: [
        Center(child: TextButton.icon(icon: const Icon(Icons.refresh),
          label: Text('${l.loadFailed} · ${l.retry}'), onPressed: () {
            setState(() { _web = null; _fallback = false; _ready = false; });
            unawaited(_start());
          })),
        if (widget.drawerEdge case final edge?) edge,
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
            KeyedSubtree(
              key: _sceneKey,
              child: NotificationListener<SizeChangedLayoutNotification>(
                onNotification: _onRoomSizeChanged,
                child: SizeChangedLayoutNotifier(
                  child: RoomSurfaceView(controller: _web!, gestureRecognizers: {
                    Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)
                  }),
                ),
              ),
            ),
          // The drawer must win over the native WebView, but never over paper margins.
          if (widget.drawerEdge case final edge?) edge,
          if (_draftLayout case final layout?)
            LetterDraftOverlay(
              key: _letterDraft,
              layout: layout,
              onModelTap: (p) => _js('roomDraftPick(${p.dx},${p.dy})'),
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
          if (_islandLangRect case final rect?)
            Builder(builder: (_) {
              final s = context.watch<SettingsProvider>();
              final ll = AppLocalizations.of(context)!;
              return IslandLangBubble(
                rect: rect,
                currentCode: s.localeCode,
                options: languageOptions(context, ll),
                expanded: _islandLangExpanded,
                onToggle: () =>
                    setState(() => _islandLangExpanded = !_islandLangExpanded),
                onSelect: (code) async {
                  await context.read<SettingsProvider>().setLocale(code);
                  if (mounted) setState(() => _islandLangExpanded = false);
                },
              );
            }),
          if (_announceMouth != null &&
              _announceDir != null &&
              _announceScreen != null)
            AnnounceSlips(
              mouth: _announceMouth!,
              dir: _announceDir!,
              screen: _announceScreen!,
              closing: _announceClosing,
              more: _announceMore,
              outside: _announceOutside,
              onDetail: (on) => _js('roomAnnounceDetail($on)'),
              onGone: () {
                if (mounted && _announceMouth != null) {
                  setState(() {
                    _announceMouth = null;
                    _announceDir = null;
                    _announceScreen = null;
                    _announceClosing = false;
                  });
                }
              },
            ),
          if (!_ready)
            const ColoredBox(
                color: Color(0xff554b3f),
                child: Center(child: CircularProgressIndicator())),
        ]));
  }
}
