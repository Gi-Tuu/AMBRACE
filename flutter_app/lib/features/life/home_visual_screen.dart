import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:dio/dio.dart' show DioException;
import 'package:provider/provider.dart';
import '../../services/api_client.dart';
import '../../providers/pets_provider.dart';
import '../home/room_object_route.dart';
import '../home/room_pointer_gate_io.dart'
    if (dart.library.html) '../home/room_pointer_gate_web.dart' as room_pointer;
import '../character/pet_screen.dart';
import '../game/game_console_screen.dart';
import 'home_visual_models.dart';
import 'life_room_3d_view.dart';

class HomeVisualScreen extends StatefulWidget {
  const HomeVisualScreen({super.key, this.initialRoomId, this.previousRooms = const [], this.restorePicker = false});
  final bool restorePicker;
  final List<String> previousRooms;
  final String? initialRoomId;
  @override
  State<HomeVisualScreen> createState() => _HomeVisualScreenState();
}

Map<String, String> _kActionLabels(AppLocalizations l10n) => {
  'sleep': l10n.actionSleep,
  'work': l10n.actionWork,
  'cook': l10n.actionCook,
  'eat': l10n.actionEat,
  'tv': l10n.actionTv,
  'read': l10n.actionRead,
  'shower': l10n.actionShower,
  'exercise': l10n.actionExercise,
  'music': l10n.actionMusic,
  'game': l10n.actionGame,
};

class _HomeVisualScreenState extends State<HomeVisualScreen> {

  bool _loading = true;
  String? _error;
  int _characterId = 0;
  int _sceneGeneration = 0;
  List<Room> _rooms = const [];
  String? _roomId;
  bool _restoreKeys = false;
  final _roomHistory = <String>[];
  List<Map<String, dynamic>> _roomPets = const [];
  int _petLoadVersion = 0;

  void _syncRoomPointer() => room_pointer.setRoomPointerEnabled(
      !RoomCardGate.lockedListenable.value);

  @override
  void initState() {
    super.initState();
    _roomHistory.addAll(widget.previousRooms);
    _restoreKeys = widget.restorePicker;
    RoomCardGate.lockedListenable.addListener(_syncRoomPointer);
    _syncRoomPointer();
    _load();
  }

  @override
  void dispose() {
    RoomCardGate.lockedListenable.removeListener(_syncRoomPointer);
    room_pointer.setRoomPointerEnabled(true);
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    if (!refresh) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final r = await ApiClient().getLifeHomeState(characterId: _characterId);
      if (!mounted) return;
      setState(() {
        _characterId = (r['character_id'] as int?) ?? 0;
        _rooms = ((r['rooms'] as List?) ?? const [])
            .map((e) => Room.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList();
        final requested = _roomId ?? widget.initialRoomId ?? r['current_room'];
        _roomId = _rooms.any((room) => room.id == requested)
            ? requested as String : _rooms.firstOrNull?.id;
        _loading = false;
      });
      await _loadOwnedPets();
    } catch (e) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context)!;
      if (refresh) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.opFailedRetry)));
        return;
      }
      setState(() {
        _loading = false;
        // 2026-08-24：新机无角色时后端返回 404（no_character），显示友好空状态而非 DioException 原文
        if (e is DioException && e.response?.statusCode == 404) {
          _error = l10n.noCharacters;
        } else {
          _error = l10n.loadHomeFailed(e.toString());
        }
      });
    }
  }

  Future<void> _loadOwnedPets() async {
    // The dedicated endpoint also scopes ownership on older home-state servers.
    final version = ++_petLoadVersion;
    try {
      final pets = await ApiClient().getPets();
      if (!mounted || version != _petLoadVersion) return;
      setState(() => _roomPets = [
        for (final pet in pets)
          {'id': pet.id, 'species': pet.species, 'name': pet.name},
      ]);
    } catch (_) {
      // Keep the last known owned list if a refresh fails.
    }
  }

  Future<void> _openFurniture(Furniture f) async {
    if (f.key == 'petbed') await _openPets();
  }

  Future<void> _openPets() async {
    // 还没宠物：整屏就是领养契约纸（纸面容器，不套手机壳）；
    // 已有宠物：内嵌 Navigator 的卡片，子页留在卡片内，关闭后无条件刷新状态。
    final pets = context.read<PetsProvider>();
    await pets.loadPets();
    if (!mounted) return;
    final empty = pets.pets.isEmpty;
    await showRoomObject(
      context,
      paper: empty,
      handset: !empty,
      builder: (_) => const PetScreen(inHandset: true),
    );
    if (mounted) await _load(refresh: true);
  }

  /// 实体卡带入槽后，由电视的嵌套导航承载选人与对局。
  Future<void> _openGameConsole(Map<String, dynamic> game) async {
    await showRoomObject(
      context,
      paper: false,
      handset: true,
      bezel: false,
      television: true,
      builder: (_) => GameConsoleScreen(cartridge: game),
    );
  }

  Future<String> _runEvent(String action) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final r = await ApiClient().postLifeHomeEvent(
        characterId: _characterId,
        action: action,
      );
      if (!mounted) return l10n.completed;
      final player = r['player'] as Map<String, dynamic>?;
      return [
        l10n.completed,
        for (final (key, label) in [
          ('stamina', l10n.stamina), ('mood', l10n.mood), ('hunger', l10n.petHunger),
        ])
          if (player?[key] case final num value) '$label ${value.toInt()}',
      ].join(' · ');
    } catch (_) {
      return l10n.opFailedRetry;
    }
  }

  void _pickRoom(String id) {
    if (_rooms.any((room) => room.id == id)) {
      if (id == _roomId) return;
      if (_roomId case final previous?) _roomHistory.add(previous);
      setState(() { _restoreKeys = false; _roomId = id; });
    } else if (id == 'master' || id == 'attic') {
      Navigator.of(context).pop([..._roomHistory, if (_roomId != null) _roomId!, id]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final roomNames = {'living':l10n.roomLiving, 'bedroom':l10n.roomGuest,
      'kitchen':l10n.roomKitchen, 'bathroom':l10n.roomBathroom};
    final room = _rooms.where((item) => item.id == _roomId).firstOrNull;
    return Scaffold(
      backgroundColor: const Color(0xff2a221a),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null || room == null
              ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_error ?? l10n.homeRoomsEmpty, style: const TextStyle(color: Colors.white)),
                  TextButton(onPressed: _load, child: Text(l10n.retry)),
                  if (Navigator.canPop(context))
                    TextButton(onPressed: () => Navigator.maybePop(context), child: Text(l10n.back)),
                ]))
              : LifeRoom3DView(
                  key: ValueKey(_sceneGeneration),
                  roomId: room.id,
                  roomName: roomNames[room.id] ?? room.name,
                  furniture: room.furniture,
                  pets: _roomPets,
                  restoreKeys: _restoreKeys,
                  hasPreviousRoom: _roomHistory.isNotEmpty,
                  onBack: () {
                    if (_roomHistory.isNotEmpty) {
                      setState(() { _restoreKeys = true; _roomId = _roomHistory.removeLast(); });
                    } else {
                      Navigator.of(context).maybePop();
                    }
                  },
                  onRetry: () => setState(() => _sceneGeneration++),
                  tapBlankToLeave: true,
                  pickRooms: [
                    for (final r in _rooms) {'id': r.id, 'name': roomNames[r.id] ?? r.name},
                    if (Navigator.canPop(context)) ...[
                      {'id': 'master', 'name': l10n.roomMaster},
                      {'id': 'attic', 'name': l10n.roomAttic},
                    ],
                  ],
                  onRoomPick: _pickRoom,
                  onFurniture: _openFurniture,
                  onCartridge: _openGameConsole,
                  actionLabels: _kActionLabels(l10n),
                  onAction: _runEvent,
                ),
    );
  }
}
