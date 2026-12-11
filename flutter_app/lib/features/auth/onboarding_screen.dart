import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../global_keys.dart';
import '../../models/character.dart';
import '../../providers/chat_provider.dart';
import '../../providers/settings_provider.dart';
import '../../services/api_client.dart';
import '../../services/fcm_push_service.dart';
import '../../services/server_identity.dart';
import '../../theme/skins/aegean/aegean_motifs.dart';
import '../../theme/skins/aegean/aegean_architects.dart';
import '../../theme/skins/aegean/aegean_geometry.dart';
import '../../theme/skins/aegean/aegean_palette.dart';
import '../../theme/tokens.dart';
import '../../widgets/app_page_route.dart';
import '../../features/chat/chat_screen.dart';
import '../../features/settings/api_config_screen.dart';
import '../../features/settings/api_config_form_sheet.dart' show kLlmPresets;
import 'package:ai_companion/l10n/app_localizations.dart';
import '../../widgets/scene_dialog.dart';
import 'pair_server_screen.dart';
import 'ledger_paper.dart';

/// AMBRACE 首次使用引导（Onboarding，2026-08-24）。
///
/// 3-4 步引导全新用户：连接服务器 → 账号（登录/注册）→ 创建角色 → 内嵌 API Key 配置。
/// 完成后自动创建角色会话并发送首条消息，进入聊天页。
/// 触发时机由 [SettingsProvider.needsOnboarding] 决定（仅全新设备，不打扰已配置用户）。
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key}) : initialUrl = null, pairing = false,
      onExit = null, onPair = null, onPairBack = null, onFinish = null, onServerSaved = null;

  const OnboardingScreen.ledger({super.key, required this.initialUrl,
    required this.pairing, required this.onExit, required this.onPair,
    required this.onPairBack, required this.onServerSaved, required this.onFinish});

  final String? initialUrl;
  final bool pairing;
  final VoidCallback? onExit, onPair, onPairBack;
  final ValueChanged<String>? onServerSaved;
  final Future<void> Function(VoidCallback afterHome)? onFinish;
  bool get fromEntrance => onFinish != null;

  @override
  OnboardingScreenState createState() => OnboardingScreenState();
}

class OnboardingScreenState extends State<OnboardingScreen> {
  String? _paperMessage;
  Completer<bool>? _greetingChoice;
  bool _finishing = false;
  bool get _working => _testingServer || _busyAccount || _busyCharacter || _testingApi || _savingApi || _finishing;
  static const int _stepCount = 4;

  int _step = 0;

  // ── 步骤 1：服务器 ──
  final _serverUrlCtrl = TextEditingController();
  bool _testingServer = false;
  bool _serverConnected = false;
  String _connStatus = '';

  // ── 步骤 2：账号（登录/注册）──
  bool _isRegister = false;
  final _usernameCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _nicknameCtrl = TextEditingController();
  bool _busyAccount = false;
  bool _accountDone = false;

  // ── 步骤 3：创建角色 ──
  final _charNameCtrl = TextEditingController();
  final _charPersonalityCtrl = TextEditingController();
  bool _busyCharacter = false;
  AICharacter? _createdCharacter;
  String _generatedGreeting = ''; // 创建后生成的开场白（有值则作为首条消息）

  // ── 步骤 4：API Key ──
  final _apiBaseUrlCtrl = TextEditingController();
  final _apiKeyCtrl = TextEditingController();
  final _apiModelCtrl = TextEditingController();
  final _apiProviderCtrl = TextEditingController();
  bool _savingApi = false;
  bool _testingApi = false;

  @override
  void initState() {
    super.initState();
    _serverUrlCtrl.text = kIsWeb ? Uri.base.origin : widget.initialUrl ?? context.read<SettingsProvider>().serverUrl;
    // 批 0-3 M0-b：后台读一次服务器身份状态，读不到就按「未配对」不显示提示（零行为变化）
    ServerIdentity.instance
        .ensureLoaded()
        .catchError((Object _) {})
        .then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _answerGreeting(false);
    _serverUrlCtrl.dispose();
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    _nicknameCtrl.dispose();
    _charNameCtrl.dispose();
    _charPersonalityCtrl.dispose();
    _apiBaseUrlCtrl.dispose();
    _apiKeyCtrl.dispose();
    _apiModelCtrl.dispose();
    _apiProviderCtrl.dispose();
    super.dispose();
  }

  // ───────────────────────── 步骤 1：连接服务器 ─────────────────────────

  Future<void> _testServer() async {
    final l10n = AppLocalizations.of(context)!;
    final url = _serverUrlCtrl.text.trim();
    if (_working) return;
    final uri = Uri.tryParse(url);
    if (uri == null || !{'http','https'}.contains(uri.scheme) || uri.host.isEmpty) {
      _toast(l10n.loginServerInvalid);
      return;
    }
    setState(() {
      _testingServer = true;
      _connStatus = l10n.checking;
      _serverConnected = false;
    });
    final settings = context.read<SettingsProvider>();
    try {
      // 复用既有 ApiClient baseUrl 配置与登录页连接测试逻辑（GET /api/v1/system/health）
      ApiClient().updateBaseUrl(url);
      final r = await ApiClient().dio.get(
            '/api/v1/system/health',
            options: Options(connectTimeout: const Duration(seconds: 3)),
          );
      final ok = r.statusCode == 200;
      if (!mounted) return;
      setState(() {
        _serverConnected = ok;
        _connStatus = ok ? l10n.connectSuccess : l10n.connectFailed;
      });
      if (ok) {
        await settings.setServerUrl(url);
        if (mounted) widget.onServerSaved?.call(url);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _serverConnected = false;
        _connStatus = l10n.connectFail;
      });
    } finally {
      if (mounted) setState(() => _testingServer = false);
    }
  }

  // ───────────────────────── 步骤 2：账号 ─────────────────────────

  Future<void> _submitAccount() async {
    final l10n = AppLocalizations.of(context)!;
    if (_working) return;
    final username = _usernameCtrl.text.trim();
    final password = _passwordCtrl.text;
    if (username.isEmpty || password.isEmpty) {
      _toast(l10n.onboardingWarningUsername);
      return;
    }
    setState(() => _busyAccount = true);
    final settings = context.read<SettingsProvider>();
    try {
      final dio = ApiClient().dio;
      final path = _isRegister ? '/api/v1/auth/register' : '/api/v1/auth/login';
      final body = {'username': username, 'password': password};
      if (_isRegister) {
        body['nickname'] = _nicknameCtrl.text.trim().isEmpty
            ? username
            : _nicknameCtrl.text.trim();
      }
      final r = await dio.post(path, data: body,
          options: Options(connectTimeout: const Duration(seconds: 5)));
      final data = r.data as Map<String, dynamic>;
      final token = data['access_token'] as String;
      final userId = data['user_id'] as int;
      final nickname = data['nickname'] as String;
      await settings.setAuth(token, userId, nickname);
      ApiClient().configure(baseUrl: settings.serverUrl, token: token);
      if (!kIsWeb) FcmPushService.instance.initInBackground(); // 不阻塞登录跳转（09-13 卡顿修复）
      await settings.syncProfileFromServer();
      if (!mounted) return;
      setState(() => _accountDone = true);
      // 登录老用户（已有角色）→ 跳过创建角色/API 配置，直接进主页
      if (!_isRegister && await _hasCharacters()) {
        await settings.setOnboardingDone(true);
        if (!mounted) return;
        _enterApp(autoChat: false, greeting: '');
        return;
      }
      _next();
    } on DioException catch (e) {
      if (mounted) _toast(e.response?.data?['detail']?.toString() ?? l10n.loginFailed);
    } catch (_) {
      if (mounted) _toast(l10n.connectFailed);
    } finally {
      if (mounted) setState(() => _busyAccount = false);
    }
  }

  /// 判断该账号是否已有角色：复用现有角色列表接口（GET /api/v1/characters）。
  /// 有任意角色返回 true；接口报错或无角色返回 false（按新用户走）。
  Future<bool> _hasCharacters() async {
    try {
      final chars = await ApiClient().getCharacters();
      return chars.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  // ───────────────────────── 步骤 3：创建角色 ─────────────────────────

  Future<void> _createCharacter() async {
    if (_working) return;
    final l10n = AppLocalizations.of(context)!;
    final name = _charNameCtrl.text.trim();
    if (name.isEmpty) {
      _toast(l10n.nameRequired);
      return;
    }
    setState(() => _busyCharacter = true);
    try {
      final data = <String, dynamic>{
        'name': name,
        'personality': _charPersonalityCtrl.text.trim(),
      };
      final char = await ApiClient().createCharacter(data);
      if (!mounted) return;
      setState(() => _createdCharacter = char);
      _toast(l10n.onboardingCharacterCreated);
      // 创建后一次性询问生成问候语（与编辑页同一套，落库 greeting_message）
      await _maybeGenerateGreeting(char);
      if (!mounted) return;
      _next();
    } catch (_) {
      if (mounted) _toast(l10n.saveFailed);
    } finally {
      if (mounted) setState(() => _busyCharacter = false);
    }
  }

  /// 创建角色成功后一次性询问「是否生成问候语？」；点生成则 LLM 生成并写回 greeting_message。
  Future<void> _maybeGenerateGreeting(AICharacter char) async {
    final l10n = AppLocalizations.of(context)!;
    final bool? want;
    if (widget.fromEntrance) {
      final answer = Completer<bool>();
      setState(() => _greetingChoice = answer);
      want = await answer.future;
      if (!mounted) return;
      setState(() => _greetingChoice = null);
    } else {
      want = await showSceneDialog<bool>(
        context: context,
        builder: (ctx) => SceneDialog(
          title: Text(l10n.generateGreetingAsk),
          content: Text(l10n.generateGreetingDesc),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.generateGreetingSkip),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l10n.generateGreetingDo),
            ),
          ],
        ),
      );
    }
    if (want != true || !mounted) return;
    try {
      final res = await ApiClient().generateGreeting(char.id);
      if (mounted) {
        _generatedGreeting = res['greeting_message']?.toString() ?? '';
        _toast(l10n.generateGreetingDone);
      }
    } catch (_) {
      if (mounted) _toast(l10n.generateGreetingFail);
    }
  }

  /// 跳过创建角色：不建角色也可继续到下一步（后续在主页补充），无副作用。
  void _answerGreeting(bool value) {
    final answer = _greetingChoice;
    if (answer != null && !answer.isCompleted) answer.complete(value);
  }

  void _skipCharacter() {
    if (_busyCharacter) return;
    _next();
  }

  // ───────────────────────── 步骤 4：API Key ─────────────────────────

  Map<String, dynamic> _apiBody() => {
        'enabled': true,
        'base_url': _apiBaseUrlCtrl.text.trim(),
        'model': _apiModelCtrl.text.trim(),
        'provider': _apiProviderCtrl.text.trim(),
        if (_apiKeyCtrl.text.trim().isNotEmpty) 'api_key': _apiKeyCtrl.text.trim(),
      };

  Future<void> _testApi() async {
    if (_working) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _testingApi = true);
    try {
      final r = await ApiClient().testApiConnection(_apiBody());
      if (!mounted) return;
      final ok = r['ok'] == true;
      _toast(ok ? l10n.onboardingApiTestOk : l10n.onboardingApiTestFail);
    } catch (_) {
      if (mounted) _toast(l10n.onboardingApiTestFail);
    } finally {
      if (mounted) setState(() => _testingApi = false);
    }
  }

  Future<bool> _saveApiConfig() async {
    final l10n = AppLocalizations.of(context)!;
    if (_apiBaseUrlCtrl.text.trim().isEmpty || _apiKeyCtrl.text.trim().isEmpty) {
      _toast(l10n.onboardingApiKeyEmpty);
      return false;
    }
    setState(() => _savingApi = true);
    try {
      final settings = context.read<SettingsProvider>();
      // 主账号写服务器级 LLM 配置（onboarding 第一个账号即主账号）；否则写用户级 BYOK。
      if (settings.isAdmin) {
        await ApiClient().updateServerApiConfig(_apiBody());
      } else {
        await ApiClient().updateApiConfig(_apiBody());
      }
      if (mounted) _toast(l10n.onboardingApiKeySaved);
      return true;
    } catch (_) {
      if (mounted) _toast(l10n.saveFailed);
      return false;
    } finally {
      if (mounted) setState(() => _savingApi = false);
    }
  }

  // ───────────────────────── 完成 / 跳过 ─────────────────────────

  /// 完成引导（已配置 API Key）：写完成标志 → 进入主页 → 进入聊天页并自动发送首条消息。
  Future<void> _finish() async {
    final l10n = AppLocalizations.of(context)!;
    if (_working) return;
    setState(() => _finishing = true);
    if (!await _saveApiConfig() || !mounted) {
      if (mounted) setState(() => _finishing = false);
      return;
    }
    if (!await _markFinished() || !mounted) return;
    _enterApp(
      autoChat: true,
      greeting: _generatedGreeting.isNotEmpty ? _generatedGreeting : l10n.onboardingFirstMessage,
    );
  }

  /// 跳过 API Key（稍后设置）：写完成标志 → 进入主页 → 引导到设置页（API 配置）。
  Future<void> _skipApi() async {
    if (_working) return;
    setState(() => _finishing = true);
    if (!await _markFinished() || !mounted) return;
    _enterApp(autoChat: false, greeting: '', guideToApi: true);
  }

  Future<bool> _markFinished() async {
    try {
      await context.read<SettingsProvider>().setOnboardingDone(true);
      return true;
    } catch (_) {
      if (mounted) {
        setState(() => _finishing = false);
        _toast(AppLocalizations.of(context)!.saveFailed);
      }
      return false;
    }
  }

  /// 进入应用：替换到主页；按需推入聊天页并自动发送首条消息。
  /// [guideToApi] 仅在跳过 API 配置时使用：引导到设置页（API 配置），主页在下一层可返回；
  /// 否则留在主页，由主页优雅处理未建角色/未配 API 的情况。
  void _enterApp({required bool autoChat, required String greeting, bool guideToApi = false}) {
    final nav = widget.fromEntrance ? Navigator.of(context) : appNavigatorKey.currentState;
    if (nav == null) return;
    final character = _createdCharacter;
    final chat = autoChat && character != null ? context.read<ChatProvider>() : null;
    void afterHome() {
      if (chat != null && character != null) {
        chat.setCharacter(character);
        chat.setInitialGreeting(greeting);
        nav.push(AppPageRoute(builder: (_) => const ChatScreen()));
      } else if (guideToApi) {
        nav.push(AppPageRoute(builder: (_) => const ApiConfigScreen()));
      }
    }
    if (widget.onFinish case final finish?) {
      unawaited(finish(afterHome));
    } else {
      nav.pushReplacementNamed('/home');
      afterHome();
    }
  }

  // ───────────────────────── 通用导航 ─────────────────────────

  bool get _stepDone {
    switch (_step) {
      case 0:
        return _serverConnected;
      case 1:
        return _accountDone;
      case 2:
        return _createdCharacter != null;
      case 3:
        return true;
    }
    return false;
  }

  void _next() {
    if (_step >= _stepCount - 1) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() { _step++; _paperMessage = null; });
  }

  void _back() {
    if (_step <= 0) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() { _step--; _paperMessage = null; });
  }

  void backOnPaper() {
    if (_working) return;
    if (_step == 0) {
      widget.onExit?.call();
    } else {
      _back();
    }
  }

  void _toast(String msg) {
    if (widget.fromEntrance) {
      setState(() => _paperMessage = msg);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  // ───────────────────────── UI ─────────────────────────

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    if (widget.fromEntrance) {
      final content = widget.pairing
        ? PairServerForm(initialServerUrl: _serverUrlCtrl.text, onBack: widget.onPairBack,
            onPaired: (url) {
              if (_serverUrlCtrl.text != url) {
                setState(() { _serverUrlCtrl.text = url; _serverConnected = false; _connStatus = ''; });
              }
              widget.onServerSaved?.call(url);
            })
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            LedgerHeading('${l10n.entranceSetup}  ${_step+1}/$_stepCount',
              trailing: TextButton(onPressed: _working ? null : backOnPaper, child: Text(l10n.back))),
            if (_greetingChoice != null) ...[
              Text(l10n.generateGreetingAsk, style: Theme.of(context).textTheme.titleLarge),
              Text(l10n.generateGreetingDesc),
              Wrap(children: [
                TextButton(onPressed: () => _answerGreeting(false), child: Text(l10n.generateGreetingSkip)),
                FilledButton(onPressed: () => _answerGreeting(true), child: Text(l10n.generateGreetingDo)),
              ]),
            ] else ...[
              _buildStep(l10n),
              if (_paperMessage case final msg?) Semantics(liveRegion: true, child: Text(msg)),
              _footer(l10n),
            ],
          ]);
      return SingleChildScrollView(
        key: ValueKey((_step, widget.pairing, _greetingChoice != null)),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: content);
    }
    // §6.6：aegean 引导页左右边缘放低透明石柱水印；其它皮肤零变化。
    final isAegean = context.watch<SettingsProvider>().skinId == 'aegean';
    final b = Theme.of(context).brightness;
    final body = SafeArea(
        child: Column(
          children: [
            _header(l10n),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: KeyedSubtree(
                  key: ValueKey(_step),
                  child: _buildStep(l10n),
                ),
              ),
            ),
            _footer(l10n),
          ],
        ),
      );
    return Scaffold(
      body: isAegean
          ? Stack(
              fit: StackFit.expand,
              children: [
                Positioned(
                  left: 6,
                  child: Center(
                    child: SizedBox(
                      width: 44, height: 200,
                      child: AegeanColumn(
                        order: AegeanOrder.ionic,
                        color: AegeanPalette.goldDeep(b),
                        opacity: 0.4,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 6,
                  child: Center(
                    child: SizedBox(
                      width: 44, height: 200,
                      child: AegeanColumn(
                        order: AegeanOrder.ionic,
                        color: AegeanPalette.goldDeep(b),
                        opacity: 0.4,
                      ),
                    ),
                  ),
                ),
                body,
              ],
            )
          : body,
    );
  }

  Widget _header(AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.sm, AppSpacing.sm, 0),
      child: Column(
        children: [
          Row(
            children: [
              if (_step > 0 || widget.fromEntrance)
                IconButton(
                  onPressed: _step > 0 ? _back : () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.arrow_back),
                  tooltip: l10n.back,
                )
              else
                const SizedBox(width: 48),
              Expanded(
                child: Text(
                  l10n.onboardingTitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: AppTypography.titleSize,
                    fontWeight: AppTypography.titleWeight,
                  ),
                ),
              ),
              const SizedBox(width: 48),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            l10n.onboardingSubtitle,
            style: TextStyle(fontSize: AppTypography.helperSize, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < _stepCount; i++) ...[
                if (i > 0) _connector(i),
                Expanded(child: _stepColumn(l10n, i)),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _connector(int index) {
    final done = index <= _step;
    final color = done ? Theme.of(context).colorScheme.primary : AppColors.dividerDark;
    return Container(
      width: 14,
      height: 2,
      margin: const EdgeInsets.only(top: 5, left: 3, right: 3),
      color: color.withValues(alpha: done ? 1 : 0.4),
    );
  }

  Widget _stepColumn(AppLocalizations l10n, int index) {
    final active = index == _step;
    final done = index < _step;
    final scheme = Theme.of(context).colorScheme;
    final color = (active || done) ? scheme.primary : scheme.surfaceContainerHighest;
    final label = switch (index) {
      0 => l10n.onboardingStepServer,
      1 => l10n.onboardingStepAccount,
      2 => l10n.onboardingStepCharacter,
      _ => l10n.onboardingStepApiKey,
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: active ? 12 : 10,
          height: active ? 12 : 10,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: active ? Border.all(color: scheme.onPrimary, width: 2) : null,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: AppTypography.captionSize,
            color: active ? scheme.primary : scheme.onSurfaceVariant,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ],
    );
  }

  Widget _buildStep(AppLocalizations l10n) {
    switch (_step) {
      case 0:
        return _stepServer(l10n);
      case 1:
        return _stepAccount(l10n);
      case 2:
        return _stepCharacter(l10n);
      case 3:
        return _stepApiKey(l10n);
    }
    return const SizedBox();
  }

  Widget _scroll({required List<Widget> children}) {
    if (widget.fromEntrance) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  Widget _title(AppLocalizations l10n, String title, String desc) {
    final scheme = Theme.of(context).colorScheme;
    final isAegean = context.watch<SettingsProvider>().skinId == 'aegean';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        widget.fromEntrance
          ? Text(title, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontFamily: 'serif'))
          : isAegean
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Transform.flip(flipX: true, child: AegeanWings(size: 22, both: false)),
                  const SizedBox(width: 8),
                  Text(title,
                      style: const TextStyle(
                          fontSize: 22, fontWeight: FontWeight.bold, fontFamily: 'serif')),
                  const SizedBox(width: 8),
                  AegeanWings(size: 22, both: false),
                ],
              )
            : Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        Text(desc, style: TextStyle(fontSize: AppTypography.bodySize, color: scheme.onSurfaceVariant)),
        const SizedBox(height: AppSpacing.lg),
      ],
    );
  }

  Widget _field(TextEditingController ctrl,
      {required String label, String? hint, bool obscure = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: TextField(
        controller: ctrl,
        readOnly: kIsWeb && ctrl == _serverUrlCtrl,
        enabled: !_working,
        onChanged: ctrl == _serverUrlCtrl ? (_) => setState(() {
          _serverConnected = false; _connStatus = ''; _accountDone = false;
        }) : null,
        obscureText: obscure,
        decoration: widget.fromEntrance ? InputDecoration(labelText: label, hintText: hint) : InputDecoration(
          labelText: label,
          hintText: hint,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
            borderSide: BorderSide.none,
          ),
          filled: true,
          fillColor: Theme.of(context).colorScheme.surface,
          contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 12),
        ),
      ),
    );
  }

  Widget _primaryButton({required String text, required VoidCallback? onPressed, bool loading = false}) {
    if (widget.fromEntrance) {
      return Align(alignment: Alignment.centerRight, child: FilledButton(
        onPressed: loading ? null : onPressed,
        child: loading ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(text)));
    }
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: loading ? null : onPressed,
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
        ),
        child: loading
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : Text(text),
      ),
    );
  }

  Widget _outlineButton({required String text, required VoidCallback? onPressed}) {
    if (widget.fromEntrance) {
      return Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: onPressed, child: Text(text)));
    }
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
        ),
        child: Text(text),
      ),
    );
  }

  /// 批 0-3 M0-b：服务器身份「未配对」提示与入口（方案 §4.3.4）。
  /// 只做提示与跳转，不在引导页做任何信任判定；状态读不到 / 已配对时不显示。
  Widget _identityHint(AppLocalizations l10n) {
    final identity = ServerIdentity.instance;
    final paired = widget.fromEntrance
        ? identity.isPairedFor(_serverUrlCtrl.text.trim())
        : identity.isPaired;
    if (!identity.isLoaded || paired) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        children: [
          Icon(Icons.shield_outlined, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              // 本机存有旧指纹 ⇒ 是「换过服务器」，不是首次未配对
              identity.fingerprint.isNotEmpty
                  ? l10n.serverIdentityReconnectNeeded
                  : l10n.serverIdentityEntryHint,
              style: TextStyle(fontSize: AppTypography.helperSize),
            ),
          ),
          TextButton(
            onPressed: _working ? null : (widget.onPair ?? () => Navigator.of(context).pushNamed('/pair-server')),
            child: Text(l10n.serverIdentityEntryPair),
          ),
        ],
      ),
    );
  }

  Widget _stepServer(AppLocalizations l10n) {
    return _scroll(children: [
      _title(l10n, l10n.onboardingServerTitle, widget.fromEntrance ? l10n.ledgerServerNote : l10n.onboardingServerDesc),
      _field(_serverUrlCtrl, label: l10n.serverAddress, hint: l10n.serverUrlHint),
      Align(
        alignment: Alignment.centerLeft,
        child: Text(
          _connStatus.isNotEmpty ? _connStatus : l10n.serverAddressHint,
          style: TextStyle(
            fontSize: AppTypography.helperSize,
            color: _serverConnected
                ? AppColors.success
                : (_connStatus.isNotEmpty ? AppColors.error : Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      _identityHint(l10n),
      _outlineButton(
        text: l10n.testConnection,
        onPressed: _testingServer ? null : _testServer,
      ),
      const SizedBox(height: AppSpacing.lg),
    ]);
  }

  Widget _stepAccount(AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    return _scroll(children: [
      _title(l10n, l10n.onboardingAccountTitle, widget.fromEntrance ? l10n.ledgerAccountNote : l10n.onboardingAccountDesc),
      if (widget.fromEntrance)
        Wrap(children: [
          for (final register in [false, true])
            LedgerChoice(register ? l10n.register : l10n.login, selected: register == _isRegister,
              onPressed: _working ? null : () => setState(() { _isRegister = register; _accountDone = false; })),
        ])
      else SegmentedButton<bool>(
        segments: [
          ButtonSegment(value: false, label: Text(l10n.login), icon: const Icon(Icons.login)),
          ButtonSegment(value: true, label: Text(l10n.register), icon: const Icon(Icons.person_add)),
        ],
        selected: {_isRegister},
        onSelectionChanged: _working ? null : (s) => setState(() {
          _isRegister = s.first;
          _accountDone = false;
        }),
      ),
      const SizedBox(height: AppSpacing.md),
      _field(_usernameCtrl, label: l10n.username),
      if (_isRegister) _field(_nicknameCtrl, label: l10n.nicknameOptional),
      _field(_passwordCtrl, label: l10n.password, obscure: true),
      _primaryButton(
        text: _isRegister ? l10n.register : l10n.login,
        onPressed: _submitAccount,
        loading: _busyAccount,
      ),
      if (_accountDone)
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.md),
          child: Row(
            children: [
              Icon(Icons.check_circle, color: scheme.primary, size: 18),
              const SizedBox(width: 6),
              Text(l10n.onboardingAccountDone, style: TextStyle(color: scheme.primary)),
            ],
          ),
        ),
      const SizedBox(height: AppSpacing.lg),
    ]);
  }

  Widget _stepCharacter(AppLocalizations l10n) {
    return _scroll(children: [
      _title(l10n, l10n.onboardingCharacterTitle, widget.fromEntrance ? l10n.ledgerCompanionNote : l10n.onboardingCharacterDesc),
      _field(_charNameCtrl, label: l10n.name),
      _field(_charPersonalityCtrl, label: l10n.onboardingCharacterPersonalityLabel, hint: l10n.onboardingCharacterPersonalityHint),
      _primaryButton(
        text: l10n.onboardingCharacterCreate,
        onPressed: _createCharacter,
        loading: _busyCharacter,
      ),
      const SizedBox(height: AppSpacing.sm),
      _outlineButton(
        text: l10n.onboardingCharacterSkip,
        onPressed: _busyCharacter ? null : _skipCharacter,
      ),
      if (_createdCharacter != null)
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.md),
          child: Row(
            children: [
              const Icon(Icons.check_circle, color: AppColors.success, size: 18),
              const SizedBox(width: 6),
              Text('${l10n.onboardingCharacterCreated}: ${_createdCharacter!.name}',
                  style: const TextStyle(color: AppColors.success)),
            ],
          ),
        ),
      const SizedBox(height: AppSpacing.lg),
    ]);
  }

  void _applyPreset(String? name) {
    if (name == null) return;
    final preset = kLlmPresets[name]!;
    setState(() {
      _apiBaseUrlCtrl.text = preset['base_url'] ?? '';
      _apiModelCtrl.text = preset['model'] ?? '';
      _apiProviderCtrl.text = preset['provider'] ?? '';
      _showPresets = false;
    });
  }

  bool _showPresets = false;
  Widget _stepApiKey(AppLocalizations l10n) {
    return _scroll(children: [
      _title(l10n, l10n.onboardingApiKeyTitle, widget.fromEntrance ? l10n.ledgerServiceNote : l10n.onboardingApiKeyHint),
      if (widget.fromEntrance) ...[
        Align(alignment: Alignment.centerLeft, child: TextButton.icon(
          onPressed: _working ? null : () => setState(() => _showPresets = !_showPresets),
          icon: Icon(_showPresets ? Icons.expand_less : Icons.expand_more),
          label: Text(l10n.onboardingApiKeyPreset))),
        if (_showPresets) Wrap(children: [
          for (final name in kLlmPresets.keys)
            TextButton(onPressed: () => _applyPreset(name), child: Text(name)),
        ]),
      ] else
      DropdownButtonFormField<String>(
        initialValue: null,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: l10n.onboardingApiKeyPreset,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
            borderSide: BorderSide.none,
          ),
          filled: true,
          fillColor: Theme.of(context).colorScheme.surface,
        ),
        items: [
          for (final e in kLlmPresets.entries)
            DropdownMenuItem(value: e.key, child: Text(e.key)),
        ],
        onChanged: _applyPreset,
      ),
      const SizedBox(height: AppSpacing.md),
      _field(_apiBaseUrlCtrl, label: 'Base URL', hint: 'https://api.deepseek.com/v1'),
      _field(_apiModelCtrl, label: l10n.model, hint: 'deepseek-chat'),
      _field(_apiProviderCtrl, label: l10n.provider, hint: 'deepseek'),
      _field(_apiKeyCtrl, label: l10n.apiKeyKeep, hint: 'sk-...', obscure: true),
      const SizedBox(height: AppSpacing.xs),
      Row(
        children: [
          Expanded(
            child: _outlineButton(
              text: l10n.testConnection,
              onPressed: _working ? null : _testApi,
            ),
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.sm),
      Text(
        l10n.onboardingApiKeySkipTip,
        style: TextStyle(fontSize: AppTypography.helperSize, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
      const SizedBox(height: AppSpacing.lg),
    ]);
  }

  Widget _footer(AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, AppSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_step < _stepCount - 1)
            _primaryButton(
              text: l10n.onboardingNext,
              onPressed: _stepDone && !_working ? _next : null,
            )
          else ...[
            _primaryButton(
              text: l10n.onboardingApiKeySaveDone,
              onPressed: _working ? null : _finish,
              loading: _savingApi,
            ),
            const SizedBox(height: AppSpacing.sm),
            TextButton(
              onPressed: _working ? null : _skipApi,
              child: Text(l10n.onboardingApiKeySkip, style: TextStyle(color: scheme.onSurfaceVariant)),
            ),
          ],
        ],
      ),
    );
  }
}
