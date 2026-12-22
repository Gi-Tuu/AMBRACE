import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/service_l10n.dart';

import '../features/weave/weave_view_mode.dart';
import '../services/api_client.dart';
import '../services/request_timeouts.dart';
import '../services/notification_destination.dart';
import '../services/secure_token_store.dart';

class SettingsProvider extends ChangeNotifier {
  String _serverUrl = '';
  String? _nickname;
  String _token = '';
  String _avatarUrl = '';
  int _userId = 0;
  bool _isConnected = false;
  bool _isLoggedIn = false;
  bool _isAdmin = false;
  // A2-M2（2026-09-20）：插件管理权已收口到服务器管理员，故与家庭主账号 is_admin 分列
  bool _isServerAdmin = false;
  int? _parentId; // #68 P3 账号关联：父账号 id（NULL=独立主账号）
  bool _isSub = false; // #68 P3 账号关联：是否为子账号
  int _themeModeIndex = 0; // 0=跟随系统 1=浅色 2=深色
  String _localeCode = 'system';
  bool _backgroundKeepalive = true;
  WeaveViewMode _weaveViewMode = WeaveViewMode.auto;
  bool _onboardingDone = false;
  // ⭐ 全局动效/模糊开关（Phase 1，D2）：默认关闭，用户可在外观设置中开启
  bool _reduceMotion = false; // 关闭持续循环动效（浮动/脉冲等），保留必要转场与按压反馈
  bool _ambientSound = true;
  bool get ambientSound => _ambientSound;
  bool _showRoomLabels = true;
  bool get showRoomLabels => _showRoomLabels;
  bool _reduceBlur = false; // 所有 BackdropFilter 的 sigma 减半（最低 4）

  String get serverUrl => _serverUrl;
  String get nickname => _nickname ?? ServiceL10n.current.defaultNickname;
  String get token => _token;
  String get avatarUrl => _avatarUrl;
  int get userId => _userId;
  bool get isConnected => _isConnected;
  bool get isLoggedIn => _isLoggedIn;
  bool get isAdmin => _isAdmin;
  // A2-M2（2026-09-20）：插件管理权已收口到服务器管理员
  bool get isServerAdmin => _isServerAdmin;
  int? get parentId => _parentId;
  bool get isSub => _isSub;
  int get themeModeIndex => _themeModeIndex;
  String get localeCode => _localeCode;
  bool get backgroundKeepalive => _backgroundKeepalive;
  WeaveViewMode get weaveViewMode => _weaveViewMode;
  bool get onboardingDone => _onboardingDone;
  bool get reduceMotion => _reduceMotion;
  bool get reduceBlur => _reduceBlur;

  bool get needsOnboarding => !_onboardingDone && _serverUrl.isEmpty;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _serverUrl = kIsWeb ? Uri.base.origin : prefs.getString('server_url') ?? '';
    _nickname = prefs.getString('nickname');
    _avatarUrl = prefs.getString('avatar_url') ?? '';
    // P2-A：优先安全存储；旧版明文 token 在此处一次性迁移（见 SecureTokenStore.readToken）
    _token = await SecureTokenStore.instance.readToken();
    _userId = prefs.getInt('user_id') ?? 0;
    _isLoggedIn = _token.isNotEmpty;
    _isAdmin = prefs.getBool('is_admin') ?? false;
    // A2-M2（2026-09-20）：插件管理权已收口到服务器管理员（旧后端无此键时为 false，不回落 is_admin）
    _isServerAdmin = prefs.getBool('is_server_admin') ?? false;
    _themeModeIndex = prefs.getInt('theme_mode_index') ?? 0;
    _localeCode = prefs.getString('locale_code') ?? 'system';
    _backgroundKeepalive = prefs.getBool('background_keepalive') ?? true;
    _weaveViewMode = WeaveViewMode.fromStorageValue(
        prefs.getString(WeaveViewMode.storageKey));
    _onboardingDone = prefs.getBool('onboarding_done') ?? false;
    for (final key in [
      'seed_color_index',
      'font_variant',
      'skin_id',
      'glass_background_path',
      'glass_blur',
      'glass_dim',
      'glass_aurora1',
      'glass_aurora2',
    ]) {
      await prefs.remove(key);
    }
    _reduceMotion = prefs.getBool('reduce_motion') ?? false;
    _ambientSound = prefs.getBool('room_ambient_sound') ?? true;
    _showRoomLabels = prefs.getBool('show_room_labels') ?? true;
    _reduceBlur = prefs.getBool('reduce_blur') ?? false;
    notifyListeners();
  }

  Future<void> setThemeModeIndex(int index) async {
    _themeModeIndex = index;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('theme_mode_index', index);
    notifyListeners();
  }

  Future<void> setLocale(String code) async {
    _localeCode = code;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('locale_code', code);
    notifyListeners();
  }

  Future<void> setBackgroundKeepalive(bool value) async {
    _backgroundKeepalive = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('background_keepalive', value);
    notifyListeners();
  }

  Future<void> setWeaveViewMode(WeaveViewMode mode) async {
    if (_weaveViewMode == mode) return;
    _weaveViewMode = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(WeaveViewMode.storageKey, mode.storageValue);
    notifyListeners();
  }

  Future<void> setServerUrl(String url) async {
    _serverUrl = kIsWeb ? Uri.base.origin : url;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('server_url', _serverUrl);
    notifyListeners();
  }

  Future<void> setOnboardingDone(bool value) async {
    if (_onboardingDone == value) return;
    _onboardingDone = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('onboarding_done', value);
    notifyListeners();
  }

  Future<void> setNickname(String name) async {
    _nickname = name;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('nickname', name);
    notifyListeners();
  }

  Future<void> setAvatarUrl(String url) async {
    _avatarUrl = url;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('avatar_url', url);
    notifyListeners();
  }

  Future<void> setAuth(String token, int userId, String nickname) async {
    _token = token;
    _userId = userId;
    _nickname = nickname;
    _isLoggedIn = true;
    final prefs = await SharedPreferences.getInstance();
    // P2-A：凭据入安全存储，同时清除 prefs 中的旧明文（user_id/nickname 非凭据，仍留 prefs）
    await SecureTokenStore.instance.writeToken(token);
    await prefs.setInt('user_id', userId);
    await prefs.setString('nickname', nickname);
    notifyListeners();
  }

  Future<void> syncProfileFromServer() async {
    if (_token.isEmpty || _serverUrl.isEmpty) return;
    try {
      final r = await Dio().get(
        '$_serverUrl/api/v1/auth/profile',
        options: RequestTimeouts.request(
          headers: {"Authorization": "Bearer $_token"},
        ),
      );
      final data = r.data as Map<String, dynamic>;
      final av = data['avatar_url'] as String? ?? "";
      if (av.isNotEmpty && av != _avatarUrl) {
        await setAvatarUrl(av);
      }
      final nick = data['nickname'] as String? ?? "";
      if (nick.isNotEmpty && nick != _nickname) {
        await setNickname(nick);
      }
      final admin = data['is_admin'];
      if (admin is bool) {
        await _setAdmin(admin);
      }
      // A2-M2（2026-09-20）：插件管理权已收口到服务器管理员（服务端未下发该字段则保持 false）
      final serverAdmin = data['server_admin'];
      if (serverAdmin is bool) {
        await _setServerAdmin(serverAdmin);
      }
      final pid = data['parent_id'];
      if (pid == null || pid is int) {
        _parentId = pid as int?;
      }
      final isSub = data['is_sub'];
      if (isSub is bool) {
        _isSub = isSub;
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> logout() async {
    NotificationDestination.pending.value = null;
    _token = '';
    _userId = 0;
    _isLoggedIn = false;
    _parentId = null;
    _isSub = false;
    final prefs = await SharedPreferences.getInstance();
    // P2-A：登出时安全存储与 prefs 两处都清（deleteToken 内部已做降级兜底）
    await SecureTokenStore.instance.deleteToken();
    await prefs.remove('user_id');
    await prefs.remove('avatar_url');
    // B4（2026-09-01 审查）：登出时同步清掉 ApiClient 单例残留的认证头
    try {
      ApiClient().clearAuth();
    } catch (_) {}
    notifyListeners();
  }

  void setConnected(bool value) {
    _isConnected = value;
    notifyListeners();
  }

  Future<void> _setAdmin(bool value) async {
    if (_isAdmin == value) return;
    _isAdmin = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('is_admin', value);
    notifyListeners();
  }

  /// A2-M2（2026-09-20）：插件管理权已收口到服务器管理员（写法照 _setAdmin，键 is_server_admin）
  Future<void> _setServerAdmin(bool value) async {
    if (_isServerAdmin == value) return;
    _isServerAdmin = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('is_server_admin', value);
    notifyListeners();
  }

  Future<bool> testConnection() async {
    try {
      final r = await Dio().get('$_serverUrl/api/v1/system/health',
          options: RequestTimeouts.request());
      _isConnected = r.statusCode == 200;
    } catch (_) {
      _isConnected = false;
    }
    notifyListeners();
    return _isConnected;
  }

  /// 设置全局「减少动效」开关（关闭持续循环动效，保留必要转场/按压反馈）。
  Future<void> setReduceMotion(bool value) async {
    if (_reduceMotion == value) return;
    _reduceMotion = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('reduce_motion', value);
    notifyListeners();
  }

  Future<void> setAmbientSound(bool value) async {
    if (_ambientSound == value) return;
    _ambientSound = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('room_ambient_sound', value);
  }

  Future<void> setShowRoomLabels(bool value) async {
    if (_showRoomLabels == value) return;
    _showRoomLabels = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('show_room_labels', value);
  }

  /// 设置全局「降低模糊」开关（所有 BackdropFilter 的 sigma 减半，最低 4）。
  Future<void> setReduceBlur(bool value) async {
    if (_reduceBlur == value) return;
    _reduceBlur = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('reduce_blur', value);
    notifyListeners();
  }
}
