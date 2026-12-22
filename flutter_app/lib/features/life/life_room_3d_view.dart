import 'package:ai_companion/services/house_weather.dart';
import '../game/cartridge_tv.dart' show gameDisplayName;
import '../../l10n/catalog_strings.dart';
// 小家独立房间 3D 视图：复用主页书房的 WebView + Three.js 方案。
// 与书房共用纹理资源，随应用离线加载。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../home/room_surface.dart';

import '../../l10n/app_localizations.dart';
import '../../services/api_client.dart';
import '../../providers/settings_provider.dart';
import '../../providers/pets_provider.dart';
import 'home_visual_models.dart';
import 'kitchen_stock.dart';
import '../../widgets/scene_dialog.dart';
import '../../utils/base64_chunks.dart';
import '../home/offline_room_document.dart';

const _assets = 'assets/life_room3d';
const _lifeRoomIds = {'living', 'bedroom', 'kitchen', 'bathroom'};
const _petSpecies = {
  'cat',
  'dog',
  'rabbit',
  'hamster',
  'chinchilla',
  'parrot',
  'snake',
  'gecko',
  'turtle',
  'hedgehog',
};
const _petAssetTransferConcurrency = 2;

/// Keeps all requested assets while limiting simultaneous bridge transfers.
@visibleForTesting
Iterable<List<String>> batchPetAssets(
  Iterable<String> assets, {
  int concurrency = _petAssetTransferConcurrency,
}) sync* {
  if (concurrency < 1) {
    throw ArgumentError.value(concurrency, 'concurrency', 'must be positive');
  }
  var batch = <String>[];
  for (final asset in assets) {
    batch.add(asset);
    if (batch.length == concurrency) {
      yield batch;
      batch = <String>[];
    }
  }
  if (batch.isNotEmpty) yield batch;
}
// 房间共用材质在 boot 后、执行 room.js 前分批交给页面。
Future<List<String>> buildLifeTextureCommands() async {
  final names = [
    'bindings.webp',
    for (final material in ['walnut', 'linen', 'plaster', 'floor'])
      for (final channel in ['color', 'normal', 'rough'])
        '$material-$channel.webp',
  ];
  final textures = await loadRoomTextureDataUrls({
    for (final name in names) name: 'assets/window_home/$name',
  });
  return roomTextureCommands("lifeRoomTextures", textures);
}

/// 房间窗景在切入时单独传输，避免首次进入就编码四间房的全部窗景。
@visibleForTesting
Future<List<String>> buildLifeWindowTextureCommands(String roomId) async {
  if (!_lifeRoomIds.contains(roomId)) {
    throw ArgumentError.value(roomId, 'roomId', 'unknown life room');
  }
  final name = 'window-$roomId.webp';
  final textures = await loadRoomTextureDataUrls({name: '$_assets/$name'});
  return roomTextureCommands('lifeRoomTextures', textures);
}

/// 组装离线房间文档；引擎在 boot 回调中单独执行以控制 data URL 长度，
/// 避免 file:// 与资源路径问题（与主页书房同法）。
@visibleForTesting
Future<String> buildLifeRoomDocument() async {
  final parts = await Future.wait([
    for (final path in [
      '$_assets/room.html',
      'assets/window_home/three.min.js',
      '$_assets/pet-gltf.min.js',
      '$_assets/pets.js',
      '$_assets/pet_rig.js',
    ])
      rootBundle.loadString(path),
  ]);
  final shared = await loadSharedRoomScripts();
  final html = inlineRoomScripts(parts[0], {
    '<script src="../window_home/three.min.js"></script>': parts[1],
    '<script src="../scene_materials/model_hits.js"></script>': shared['hits'],
    '<script src="pet_rig.js"></script>': parts[4],
    '<script src="pet-gltf.min.js"></script>': parts[2],
    '<script src="pets.js"></script>': parts[3],
    '<script src="room_keys.js"></script>': shared['keys'],
    '<script src="../scene_materials/finishes.js"></script>': shared['finishes'],
    '<script src="../scene_materials/window_light.js"></script>': shared['lighting'],
    '<script src="../scene_materials/room_audio.js"></script>': shared['audio'],
    '<script src="../scene_materials/bed_textiles.js"></script>': null,
  });
  return html
      .replaceFirst(
          '<script src="room.js"></script>', '<script>window.RoomBridge.postMessage("boot")</script>')
      // HTML normalizes CRLF on parsing. Send the same document on every host.
      .replaceAll('\r\n', '\n');
}

/// 小家单间 3D 视图。房间家具由调用方按后端 life-home 布局传入。
class LifeRoom3DView extends StatefulWidget {
  const LifeRoom3DView({
    super.key,
    required this.roomId,
    required this.roomName,
    required this.furniture,
    this.pets = const [],
    required this.onBack,
    required this.onFurniture,
    required this.onCartridge,
    required this.actionLabels,
    required this.onAction,
    required this.onRetry,
    this.restoreKeys = false,
    this.hasPreviousRoom = false,
    this.tapBlankToLeave = false,
    this.pickRooms = const [],
    this.onRoomPick,
  });

  final String roomId;
  final String roomName;
  final List<Furniture> furniture;
  final List<Map<String, dynamic>> pets;
  final VoidCallback onBack;
  final bool tapBlankToLeave;
  final bool hasPreviousRoom;
  final bool restoreKeys;

  /// 点空白唤出的「选择房间」浮层里要列的门卡：空列表则退化为「离开」（独立入口 ?room=）。
  final List<Map<String, String>> pickRooms;
  final ValueChanged<String>? onRoomPick;
  final Future<void> Function(Furniture) onFurniture;
  final Future<void> Function(Map<String, dynamic> game) onCartridge;
  final Map<String, String> actionLabels;
  final Future<String> Function(String) onAction;
  final VoidCallback onRetry;

  @override
  State<LifeRoom3DView> createState() => _LifeRoom3DViewState();
}

class _LifeRoom3DViewState extends State<LifeRoom3DView>
    with WidgetsBindingObserver {
  static Future<String>? _document;
  RoomSurfaceController? _web;
  Timer? _startup;
  bool _started = false;
  bool _ready = false, _fallback = false, _busy = false, _background = false;
  String _configuration = '';
  final Map<String, Future<void>> _petAssets = {};
  final Map<String, Future<void>> _windowTextureTransfers = {};
  bool _visible = true;
  int? _pickerId;
  bool _inRoomFocus = false;
  Map<String, Map<String, dynamic>> _cartridges = {};

  @override
  void initState() {
    super.initState();
    HouseWeather.instance.addListener(_syncWeather);
    WidgetsBinding.instance.addObserver(this);
    if (!roomSurfaceAvailable) {
      _fallback = true;
    } else {
      unawaited(_start());
    }
  }

  Future<void> _start() async {
    try {
      final web = RoomSurfaceController();
      _web = web;
      await web.initialize((message) { if (mounted && _web == web) unawaited(_message(message)); });
      final html = await (_document ??= buildLifeRoomDocument());
      if (mounted) {
        _startup = Timer(const Duration(seconds: 15), _fail);
        await web.loadHtmlString(html);
      }
    } catch (_) {
      _document = null;
      _fail();
    }
  }

  void _fail() {
    if (mounted) setState(() => _fallback = true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(LifeRoom3DView old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final l = AppLocalizations.of(context)!;
    _visible = TickerMode.valuesOf(context).enabled;
    // 未包裹 Provider 的兜底，测试/嵌入场景不崩。
    bool reduceMotion = false;
    try {
      reduceMotion =
          Provider.of<SettingsProvider>(context, listen: false).reduceMotion;
    } catch (_) {}
    final still = reduceMotion || MediaQuery.disableAnimationsOf(context);
    final config = jsonEncode({
      'room': widget.roomId,
      'roomName': widget.roomName,
      'night': Theme.of(context).brightness == Brightness.dark,
      'still': still,
      'ambientSound': context.read<SettingsProvider?>()?.ambientSound ?? true,
      'showLabels': context.read<SettingsProvider?>()?.showRoomLabels ?? true,
      'hint': l.room3dHint,
      'townDoorLabel': l.roomTownDoor,
      'tapBlankToLeave': widget.tapBlankToLeave,
      // 房间内点空白唤出的「选择房间」浮层：房间列表与标题都由宿主下发（i18n 走 Flutter）。
      'pickerTitle': l.roomPicker,
      'labels': widget.actionLabels,
      'stopRecordLabel': l.stopRecordPlayer,
      'recordAudioError': l.opFailedRetry,
      if (widget.roomId == 'kitchen') ...{
        'kitchenLabels': kitchenLabels(l),
        'ingredients': kitchenIngredients,
        'recipes': {for (final e in kitchenRecipes.entries)
          e.key: {'station': e.value.station, 'needs': e.value.needs}},
      },
      'bathLabels': {
        'waterOff': l.bathWaterOff,
        'waterLow': l.bathWaterLow,
        'waterHigh': l.bathWaterHigh,
        'waterHot': l.bathWaterHot,
        'waterCool': l.bathWaterCool,
        'drain': l.bathDrain,
        'bomb0': l.bathBomb0,
        'bomb1': l.bathBomb1,
        'bomb2': l.bathBomb2,
        'washHands': l.bathWashHands,
        'face': l.bathFace,
        'brush': l.bathBrush,
      },
      'rooms': widget.pickRooms,
      'restoreKeys': widget.restoreKeys,
      'pets': [for (final pet in widget.pets.take(3))
        {'id': pet['id'], 'species': pet['species'], 'name': pet['name']}],
      'petCareLabels': {'feed': l.feed, 'play': l.play, 'clean': l.clean},
      'furniture': [
        for (final f in widget.furniture)
          {
            'key': f.key,
            'name': f.key == 'speaker' ? l.livingRecordPlayer : (l is CatalogStrings
                ? l.messages['furniture.${widget.roomId}.${f.key}'] as String? : null) ?? f.name,
            'action': f.action,
          }
      ],
    });
    if (config != _configuration) {
      _configuration = config;
      if (_ready) unawaited(_sendConfiguration());
    }
    _pause();
  }

  Future<void> _sendConfiguration() async {
    final configuration = _configuration;
    final web = _web!;
    try {
      if (widget.roomId == 'living' &&
          widget.furniture.any((item) => item.key == 'petbed')) {
        final assets = {
          for (final name in widget.pets.take(3)
              .map((pet) => pet['species']).whereType<String>()
              .where(_petSpecies.contains)) ...[name, '$name-body'],
        };
        for (final batch in batchPetAssets(assets)) {
          await Future.wait([
            for (final asset in batch)
              _petAssets.putIfAbsent(asset, () => _sendPetAsset(web, asset)),
          ]);
        }
      }
      if (mounted && !_fallback && configuration == _configuration) {
        final roomId = (jsonDecode(configuration) as Map<String, dynamic>)['room'] as String? ?? 'living';
        await _ensureWindowTexture(web, roomId);
        if (!mounted || _fallback || configuration != _configuration) return;
        if (widget.roomId == 'kitchen') {
          final stock = await KitchenStock.forUser(context.read<SettingsProvider>()).read();
          if (!mounted || configuration != _configuration) return;
          final config = jsonDecode(configuration) as Map<String, dynamic>;
          config['stock'] = stock;
          await web.runJavaScript('void roomConfigure(${jsonEncode(config)})');
        } else {
          await web.runJavaScript('void roomConfigure($configuration)');
        }
      }
    } catch (_) {
      if (configuration == _configuration) _fail();
    }
  }

  Future<void> _ensureWindowTexture(RoomSurfaceController web, String roomId) async {
    final existing = _windowTextureTransfers[roomId];
    if (existing != null) {
      await existing;
      return;
    }
    late final Future<void> transfer;
    transfer = () async {
      try {
        for (final command in await buildLifeWindowTextureCommands(roomId)) {
          if (!mounted || _fallback) return;
          await web.runJavaScript(command);
        }
        await web.runJavaScript('window.roomSetWindowTexture(${jsonEncode(roomId)})');
      } catch (_) {
        if (identical(_windowTextureTransfers[roomId], transfer)) {
          _windowTextureTransfers.remove(roomId);
        }
        rethrow;
      }
    }();
    _windowTextureTransfers[roomId] = transfer;
    await transfer;
  }

  Future<void> _sendPetAsset(RoomSurfaceController web, String name) async {
    final bytes = await rootBundle.load('$_assets/pet-$name.glb');
    final data = bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
    for (final chunk in encodeBase64Chunks(data)) {
      if (!mounted || _fallback) return;
      await web.runJavaScript(
          'roomPetAsset("$name","${chunk.encoded}",${chunk.done})');
    }
  }

  Future<void> _loadRecord(int id) async {
    final web = _web;
    if (web == null) return;
    try {
      final bytes = await rootBundle.load('$_assets/window-waltz.mp3');
      final data = bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
      for (final chunk in encodeBase64Chunks(data)) {
        if (!mounted || _fallback) return;
        await web.runJavaScript(
            'void roomRecordData($id,"${chunk.encoded}",${chunk.done})');
      }
    } catch (_) {
      if (mounted && !_fallback) _js('void roomRecordData($id,null,true)');
    }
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

  void _pause() => _js('roomPause(${!_visible || _background})');

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _background = state != AppLifecycleState.resumed;
    _pause();
  }

  Future<void> _message(String event) async {
    if (!mounted || _fallback) return;
    if (event == 'boot') {
      if (_started) return;
      _started = true;
      try {
        final scripts = await Future.wait([
          rootBundle.loadString('assets/scene_materials/bed_textiles.js'),
          rootBundle.loadString('$_assets/cartridges.js'),
          rootBundle.loadString('$_assets/bathroom.js'),
          rootBundle.loadString('$_assets/guest_book.js'),
          rootBundle.loadString('$_assets/kitchen_food.js'),
          rootBundle.loadString('$_assets/kitchen_motion.js'),
          rootBundle.loadString('$_assets/kitchen.js'),
          rootBundle.loadString('$_assets/room.js'),
        ]);
        final program = scripts.join('\n');
        for (final command in await buildLifeTextureCommands()) {
          if (!mounted || _fallback) return;
          await _web!.runJavaScript(command);
        }
        if (mounted && !_fallback) await _web!.runJavaScript(program);
      } catch (_) {
        _fail();
      }
      return;
    }
    if (event.startsWith('record:load:')) {
      final id = int.tryParse(event.substring('record:load:'.length));
      if (id != null) await _loadRecord(id);
      return;
    }
    if (event == 'ready') {
      if (_ready) return;
      _startup?.cancel();
      setState(() => _ready = true);
      _syncWeather();
      unawaited(_sendConfiguration());
      _pause();
      return;
    }
    if (event == 'failed') {
      _fail();
      return;
    }
    if (event == 'focus:in' || event == 'focus:out') {
      final inside = event == 'focus:in';
      if (_inRoomFocus != inside) setState(() => _inRoomFocus = inside);
      return;
    }
    if (event == 'cards:closed') {
      _cartridges.clear();
      if (_pickerId != null) setState(() => _pickerId = null);
      return;
    }
    if (_busy || !_visible || _background) return;
    if (event.startsWith('pet:') && widget.roomId == 'living') {
      final parts = event.split(':');
      if (parts.length != 4) return;
      final id = int.tryParse(parts[1]), token = int.tryParse(parts[3]);
      final action = parts[2];
      if (id == null || token == null || !widget.pets.take(3).any((p) => p['id'] == id)) {
        return;
      }
      if (action == 'manage') {
        context.read<PetsProvider>().selectPet(id);
        await _message('furniture:petbed');
        return;
      }
      if (!const {'feed', 'play', 'clean'}.contains(action)) return;
      final l = AppLocalizations.of(context)!;
      var feedback = l.opFailedRetry;
      var success = false;
      _busy = true;
      try {
        final api = ApiClient();
        final pet = (await api.getPets()).firstWhere((p) => p.id == id);
        final full = switch (action) {
          'feed' when pet.hunger >= 100 => l.petFullHunger,
          'play' when pet.mood >= 100 && pet.energy >= 100 => l.petFullPlay,
          'clean' when pet.cleanliness >= 100 => l.petFullClean,
          _ => null,
        };
        if (full != null) {
          feedback = full;
        } else {
          final updated = await api.petAction(id, action);
          success = updated.id == id;
          if (success) {
            feedback = switch (action) {
              'feed' => '${updated.name} · ${l.feed} · ${updated.hunger}/100',
              'play' => '${updated.name} · ${l.mood} ${updated.mood}/100',
              _ => '${updated.name} · ${l.cleanliness} ${updated.cleanliness}/100',
            };
          }
        }
      } catch (_) {
        feedback = l.opFailedRetry;
      } finally {
        _busy = false;
        if (mounted && widget.roomId == 'living') {
          _js('roomPetResult($token,$success,${jsonEncode(feedback)})');
        }
      }
      return;
    }
    if (event.startsWith('kitchen:') && widget.roomId == 'kitchen') {
      final parts = event.split(':');
      if (parts.length != 3) return;
      final station = parts[1], dish = parts[2];
      final item = widget.furniture.where((f) => f.key == station).firstOrNull;
      final eat = station == 'table' || station == 'chair';
      if (item?.action != (eat ? 'eat' : 'cook') || !kitchenRecipes.containsKey(dish) ||
          (!eat && kitchenRecipes[dish]!.station != station)) {
        return;
      }
      _busy = true;
      final store = KitchenStock.forUser(context.read<SettingsProvider>());
      final l = AppLocalizations.of(context)!;
      Map<String, int>? stock;
      var committed = false;
      String feedback = l.opFailedRetry;
      try {
        stock = await (eat ? store.eat(dish) : store.prepare(station, dish));
        committed = true;
        feedback = await widget.onAction(item!.action!);
        if (feedback == l.opFailedRetry) feedback = l.kitchenEventPending;
      } catch (_) {
        if (committed) feedback = l.kitchenEventPending;
        stock ??= await store.read().catchError((Object _) => <String, int>{});
      } finally {
        _busy = false;
        if (mounted && widget.roomId == 'kitchen') {
          _js('roomKitchenResult(${jsonEncode(stock)},${jsonEncode(feedback)},${jsonEncode(station)},${jsonEncode(dish)},$committed)');
        }
      }
      return;
    }
    if (event.startsWith('cards:') && widget.furniture.any((f) => f.key == 'game')) {
      final parts = event.split(':');
      final id = int.tryParse(parts.elementAtOrNull(2) ?? '');
      if (id == null) return;
      if (parts[1] == 'catalog') {
        setState(() => _pickerId = id);
        _cartridges.clear();
        final l = AppLocalizations.of(context)!;
        try {
          final games = await ApiClient().getGameCatalog().timeout(const Duration(seconds: 12));
          if (!mounted || _pickerId != id) return;
          _cartridges = {for (final g in games) if (g['game_type'] is String) g['game_type'] as String: g};
          final names = [for (final g in _cartridges.values) {'id': g['game_type'], 'name': gameDisplayName(g['game_type'] as String, l, fallback: g['name'] as String?)}];
          _js('roomCartridges($id,${jsonEncode(names)},${jsonEncode(l.noGamesAvailable)})');
        } catch (_) {
          if (mounted && _pickerId == id) _js('roomCartridges($id,[],${jsonEncode(l.opFailedRetry)})');
        }
      } else if (parts[1] == 'play' && _pickerId == id && parts.length == 4) {
        final game = _cartridges[parts[3]];
        if (game == null) return;
        _busy = true;
        try {
          await widget.onCartridge(game);
        } finally {
          _busy = false;
          if (mounted && _pickerId == id) _js('roomCartridgeReturned($id)');
        }
      }
      return;
    }
    if (event == 'back') {
      widget.onBack();
      return;
    }
    if (event == 'town-door' && widget.roomId == 'living') {
      await _showTownDoor();
      return;
    }
    // 房间内「选择房间」浮层挑中的那间：交给宿主热换（同一个 WebView 只更新配置）
    if (event.startsWith('room:')) {
      final id = event.substring('room:'.length);
      if (widget.pickRooms.any((r) => r['id'] == id)) {
        widget.onRoomPick?.call(id);
      }
      return;
    }
    if (event.startsWith('use:')) {
      final parts = event.split(':');
      if (parts.length != 3 || parts[1] != widget.roomId) return;
      final item = widget.furniture.where((f) => f.key == parts[2]).firstOrNull;
      if (item?.action == null || item!.key == 'game') return;
      _busy = true;
      try {
        final message = await widget.onAction(item.action!);
        if (mounted && widget.roomId == parts[1]) {
          _js('roomActionResult(${jsonEncode(item.key)},${jsonEncode(message)})');
        }
      } finally {
        _busy = false;
      }
      return;
    }
    if (event.startsWith('furniture:')) {
      final key = event.substring('furniture:'.length);
      Furniture? hit;
      for (final f in widget.furniture) {
        if (f.key == key) {
          hit = f;
          break;
        }
      }
      if (hit == null) return;
      _busy = true;
      try {
        await widget.onFurniture(hit);
      } finally {
        _busy = false;
      }
    }
  }

  Future<void> _showTownDoor() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context)!;
    _busy = true;
    try {
      await showSceneDialog<void>(
        context: context,
        builder: (dialogContext) => SceneDialog(
          title: Text(l10n.roomTownDoor),
          content: Text(l10n.roomTownUnavailable),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(l10n.close),
            ),
          ],
        ),
      );
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    HouseWeather.instance.removeListener(_syncWeather);
    _startup?.cancel();
    if (_ready) {
      unawaited(_web?.runJavaScript('roomPause(true)').catchError((Object _) {}));
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    if (_fallback) {
      return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(l10n.loadFailed, style: const TextStyle(color: Colors.white)),
        TextButton(onPressed: widget.onRetry, child: Text(l10n.retry)),
        if (Navigator.canPop(context))
          TextButton(onPressed: widget.onBack, child: Text(l10n.back)),
      ]));
    }
    return PopScope(
      canPop: _pickerId == null && !_inRoomFocus && !widget.hasPreviousRoom,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (_pickerId != null && !_busy) {
          _js('roomCartridgeExit()');
        } else if (_inRoomFocus) {
          _js('roomFocusBack()');
        } else if (widget.hasPreviousRoom) {
          widget.onBack();
        }
      },
      child: Stack(
        fit: StackFit.expand,
      children: [
        if (_web != null)
          RoomSurfaceView(
            controller: _web!,
            gestureRecognizers: {
              Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)
            },
          ),
        if (!_ready)
          const ColoredBox(
            color: Color(0xff2a221a),
            child: Center(child: CircularProgressIndicator()),
          ),
      ],
      ),
    );
  }
}
