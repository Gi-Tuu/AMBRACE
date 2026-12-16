import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../providers/settings_provider.dart';
import '../../services/api_client.dart';
import '../../services/request_timeouts.dart';
import '../../services/fcm_push_service.dart';
import '../home/room_pointer_gate_io.dart'
    if (dart.library.html) '../home/room_pointer_gate_web.dart' as room_pointer;
import 'entrance_door.dart';
import 'ledger_paper.dart';
import 'onboarding_screen.dart';
import 'pair_server_screen.dart';
import '../../widgets/scene_dialog.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.client});

  final Dio? client;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with SingleTickerProviderStateMixin {
  late final Dio _client = widget.client ?? Dio();
  late final AnimationController _door = AnimationController(
    vsync: this,
    duration: EntranceDoor.passageDuration,
  );
  final _serverUrlCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _newUsername = TextEditingController();
  final _newPassword = TextEditingController();
  final _nickname = TextEditingController();
  final _setupKey = GlobalKey<OnboardingScreenState>();
  final _pages = <LedgerPage>[LedgerPage.login];
  bool get _registering => _pages.last == LedgerPage.registration;
  bool _restoring = true;
  bool _offerSetup = false;
  CancelToken? _healthCheck;
  bool _loading = false;
  bool _entering = false;
  bool _reading = false;
  bool _isConnected = false;
  String? _connStatus;
  String? _error;

  bool get _busy => _restoring || _loading || _entering;

  String? get _serverAddress {
    if (kIsWeb) return Uri.base.origin;
    final input = _serverUrlCtrl.text.trim();
    final uri = Uri.tryParse(input);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    return input.replaceFirst(RegExp(r'/+$'), '');
  }

  String? _requireServer(AppLocalizations l10n) {
    final url = _serverAddress;
    if (url == null) setState(() => _error = l10n.loginServerInvalid);
    return url;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_restore()));
  }

  Future<void> _restore() async {
    if (!mounted) return;
    final settings = context.read<SettingsProvider>();
    try {
      await settings.load();
    } catch (_) {
      if (mounted) _error = AppLocalizations.of(context)!.connectFailed;
    } finally {
      if (mounted) {
        _serverUrlCtrl.text = settings.serverUrl;
        setState(() {
          _offerSetup = settings.needsOnboarding;
          _restoring = false;
        });
      }
    }
    if (!mounted) return;
    if (settings.isLoggedIn) {
      ApiClient().configure(baseUrl: settings.serverUrl, token: settings.token);
      if (!kIsWeb) FcmPushService.instance.initInBackground();
      await _enterHome(animate: false);
    } else if (_serverAddress != null) {
      unawaited(_testConnection());
    }
  }

  Future<void> _testConnection() async {
    if (_healthCheck != null || _busy) return;
    final l10n = AppLocalizations.of(context)!;
    final url = _requireServer(l10n);
    if (url == null) return;
    final settings = context.read<SettingsProvider>();
    final check = CancelToken();
    setState(() {
      _healthCheck = check;
      _isConnected = false;
      _connStatus = l10n.checking;
      _error = null;
    });
    try {
      final response = await _client.get(
        '$url/api/v1/system/health',
        cancelToken: check,
        options: RequestTimeouts.request(),
      );
      if (!mounted || check.isCancelled || _serverAddress != url) return;
      if (response.statusCode == 200) {
        if (!_busy) await settings.setServerUrl(url);
        if (!mounted || check.isCancelled || _serverAddress != url) return;
        setState(() {
          _isConnected = true;
          _connStatus = l10n.connectSuccess;
        });
      } else {
        setState(() => _connStatus = l10n.connectFailed);
      }
    } catch (error) {
      if (mounted && !check.isCancelled && _serverAddress == url) {
        setState(() => _connStatus = RequestTimeouts.isTimeout(error)
            ? l10n.apiTimeout
            : l10n.connectFail);
      }
    } finally {
      if (mounted && _healthCheck == check) {
        setState(() => _healthCheck = null);
      }
    }
  }

  Future<void> _submitLedger() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context)!;
    final username = (_registering ? _newUsername : _usernameCtrl).text.trim();
    final password = (_registering ? _newPassword : _passwordCtrl).text.trim();
    final url = _requireServer(l10n);
    if (url == null) return;
    if (username.isEmpty || password.isEmpty) {
      setState(() => _error = l10n.onboardingWarningUsername);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final settings = context.read<SettingsProvider>();

    try {
      await settings.setServerUrl(url);
      if (!mounted) return;
      final action = _registering ? 'register' : 'login';
      final nickname = _nickname.text.trim();
      final response = await _client.post(
        '$url/api/v1/auth/$action',
        data: {
          'username': username,
          'password': password,
          if (_registering) 'nickname': nickname.isEmpty ? username : nickname,
        },
        options: RequestTimeouts.request(),
      );
      if (!mounted) return;
      final data = response.data as Map<String, dynamic>;
      final token = data['access_token'] as String;
      await settings.setAuth(
          token, data['user_id'] as int, data['nickname'] as String);
      if (!mounted) return;
      ApiClient().configure(baseUrl: url, token: token);
      if (!kIsWeb) FcmPushService.instance.initInBackground();
      TextInput.finishAutofillContext();
      await _enterHome();
    } on DioException catch (error) {
      final detail = error.response?.data;
      if (mounted) {
        setState(() => _error = detail is Map && detail['detail'] != null
            ? detail['detail'].toString()
            : (_registering ? l10n.registerFailed : l10n.loginFailed));
      }
    } catch (_) {
      if (mounted) setState(() => _error = l10n.connectFailed);
    } finally {
      if (mounted && !_entering) setState(() => _loading = false);
    }
  }

  Future<void> _enterHome(
      {bool animate = true, VoidCallback? afterHome}) async {
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    if (route?.isCurrent != true) return;
    final still = context.read<SettingsProvider>().reduceMotion ||
        MediaQuery.disableAnimationsOf(context);
    FocusManager.instance.primaryFocus?.unfocus();
    if (animate && !still) {
      setState(() => _entering = true);
      try {
        await _door.forward().orCancel;
      } on TickerCanceled {
        return;
      }
    }
    if (!mounted || !navigator.mounted || route?.isCurrent != true) return;
    unawaited(navigator.pushNamedAndRemoveUntil<void>('/home', (_) => false));
    afterHome?.call();
  }

  void _turnLedger([LedgerPage? next]) {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      if (next == null) {
        _pages.removeLast();
      } else {
        _pages.add(next);
      }
      _error = null;
    });
  }

  void _exitSetup() {
    if (context.read<SettingsProvider>().isLoggedIn) {
      unawaited(_enterHome());
    } else {
      _turnLedger();
    }
  }

  Future<void> _forgotPassword() async {
    final l10n = AppLocalizations.of(context)!;
    final url = _requireServer(l10n);
    if (url == null) {
      setState(() => _reading = true);
      return;
    }
    final username = TextEditingController(text: _usernameCtrl.text);
    final password = TextEditingController();
    final confirmation = TextEditingController();
    final route = DialogRoute<bool>(
      context: context,
      builder: (dialogContext) => SceneDialog(
        title: Text(l10n.loginForgotPassword),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: username,
                decoration: InputDecoration(labelText: l10n.username)),
            const SizedBox(height: 8),
            TextField(
                controller: password,
                obscureText: true,
                decoration: InputDecoration(labelText: l10n.loginNewPassword)),
            const SizedBox(height: 8),
            TextField(
                controller: confirmation,
                obscureText: true,
                decoration:
                    InputDecoration(labelText: l10n.loginConfirmNewPassword)),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(l10n.cancel)),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(l10n.confirm)),
        ],
      ),
    );
    room_pointer.setRoomPointerEnabled(false);
    final accepted = await Navigator.of(context).push(route);
    if (mounted && !_reading) room_pointer.setRoomPointerEnabled(true);
    final name = username.text.trim();
    final newPassword = password.text.trim();
    final repeated = confirmation.text.trim();
    unawaited(route.completed.then((_) {
      username.dispose();
      password.dispose();
      confirmation.dispose();
    }));
    if (accepted != true || !mounted) return;
    if (name.isEmpty || newPassword.isEmpty || newPassword != repeated) {
      _showMessage(l10n.loginResetInvalid);
      return;
    }
    try {
      await _client.post(
        '$url/api/v1/auth/forgot-password',
        data: {'username': name, 'new_password': newPassword},
        options: RequestTimeouts.request(),
      );
      if (mounted) _showMessage(l10n.loginResetOk);
    } catch (_) {
      if (mounted) _showMessage(l10n.loginResetFail);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    _healthCheck?.cancel();
    _newUsername.dispose();
    _newPassword.dispose();
    _nickname.dispose();
    _door.dispose();
    _serverUrlCtrl.dispose();
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    if (widget.client == null) _client.close(force: true);
    super.dispose();
  }

  void _leaveLedger() {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_pages.last == LedgerPage.setup) {
      _setupKey.currentState?.backOnPaper();
    } else if (_pages.length > 1) {
      _turnLedger();
    } else {
      setState(() => _reading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = ledgerPaperTheme();
    final scheme = theme.colorScheme;
    final form = Theme(
      data: theme,
      child: _pages.last == LedgerPage.pairing
          ? PairServerForm(
              initialServerUrl: _serverUrlCtrl.text.trim(),
              onBack: _leaveLedger,
              onPaired: (url) => setState(() {
                _serverUrlCtrl.text = url;
                _connStatus = null;
                _isConnected = false;
              }),
            )
          : AutofillGroup(
              onDisposeAction: AutofillContextAction.cancel,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LedgerHeading(
                      _registering ? l10n.register : l10n.ledgerArrival),
                  TextField(
                    controller: _registering ? _newUsername : _usernameCtrl,
                    enabled: !_busy,
                    autofillHints: [
                      _registering
                          ? AutofillHints.newUsername
                          : AutofillHints.username
                    ],
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(labelText: l10n.username),
                  ),
                  const SizedBox(height: 12),
                  if (_registering) ...[
                    TextField(
                      controller: _nickname,
                      enabled: !_busy,
                      autofillHints: const [AutofillHints.nickname],
                      textInputAction: TextInputAction.next,
                      decoration:
                          InputDecoration(labelText: l10n.nicknameOptional),
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextField(
                    controller: _registering ? _newPassword : _passwordCtrl,
                    enabled: !_busy,
                    autofillHints: [
                      _registering
                          ? AutofillHints.newPassword
                          : AutofillHints.password
                    ],
                    obscureText: true,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(labelText: l10n.password),
                    onSubmitted: (_) => _submitLedger(),
                  ),
                  if (_error case final error?) ...[
                    const SizedBox(height: 8),
                    Semantics(
                      liveRegion: true,
                      child: Text(error, style: TextStyle(color: scheme.error)),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton(
                        onPressed: _busy ? null : _submitLedger,
                        child: _loading
                            ? const SizedBox.square(
                                dimension: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : Text(_registering ? l10n.register : l10n.login),
                      )),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      TextButton(
                          onPressed: _busy
                              ? null
                              : () => _turnLedger(_registering
                                  ? null
                                  : LedgerPage.registration),
                          child: Text(_registering
                              ? l10n.login
                              : l10n.noAccountRegister)),
                      if (!_registering)
                        TextButton(
                            onPressed: _busy ? null : _forgotPassword,
                            child: Text(l10n.loginForgotPassword)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Divider(),
                  Text(l10n.ledgerConnection,
                      style: theme.textTheme.titleMedium),
                  if (!_registering && _offerSetup) ...[
                    Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => _turnLedger(LedgerPage.setup),
                          child: Text(l10n.entranceSetup),
                        )),
                    const SizedBox(height: 12),
                  ],
                  TextField(
                    controller: _serverUrlCtrl,
                    readOnly: kIsWeb,
                    enabled: !_busy,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: l10n.serverAddress,
                      hintText: l10n.serverUrlHint,
                    ),
                    onChanged: (_) => setState(() {
                      _healthCheck?.cancel();
                      _healthCheck = null;
                      _connStatus = null;
                      _isConnected = false;
                      _error = null;
                    }),
                  ),
                  Semantics(
                    liveRegion: _connStatus != null,
                    child: Text(
                      _connStatus ?? l10n.serverAddressHint,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: _isConnected
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 6,
                    children: [
                      TextButton(
                          onPressed:
                              _busy || _healthCheck != null ? null : _testConnection,
                          child: Text(l10n.testConnection)),
                      TextButton(
                          onPressed: _busy
                              ? null
                              : () => _turnLedger(LedgerPage.pairing),
                          child: Text(l10n.serverIdentityEntryPair)),
                    ],
                  ),
                  const SizedBox(height: 6),
                ],
              ),
            ),
    );

    final inSetup = _pages.contains(LedgerPage.setup);
    final sheet = inSetup
        ? Theme(
            data: form.data,
            child: OnboardingScreen.ledger(
              key: _setupKey,
              initialUrl: _serverUrlCtrl.text,
              pairing: _pages.last == LedgerPage.pairing,
              onPair: () => _turnLedger(LedgerPage.pairing),
              onPairBack: () => _turnLedger(),
              onExit: _exitSetup,
              onServerSaved: (url) {
                if (_serverUrlCtrl.text == url) return;
                setState(() {
                  _serverUrlCtrl.text = url;
                  _connStatus = null;
                  _isConnected = false;
                });
              },
              onFinish: (afterHome) => _enterHome(afterHome: afterHome),
            ))
        : SingleChildScrollView(
            key: ValueKey(_pages.last),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
            child: form,
          );

    return PopScope(
      canPop: !_reading || _entering,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leaveLedger();
      },
      child: Scaffold(
        backgroundColor: const Color(0xff42382e),
        body: SafeArea(
            child: Stack(fit: StackFit.expand, children: [
          EntranceDoor(
            opening: _door,
            closeUp: _entering,
            reading: _reading,
            page: _pages.last,
            pageIndex: _pages.length - 1,
            still: context.watch<SettingsProvider>().reduceMotion ||
                MediaQuery.disableAnimationsOf(context),
            onMailbox: _busy ? null : _forgotPassword,
            mailboxLabel: l10n.loginForgotPassword,
            ledgerLabel: l10n.entranceLedger,
            onLedger: _busy ? null : () => setState(() => _reading = true),
            onLeaveLedger: _leaveLedger,
            sheet: sheet,
          ),
          if (_entering)
            Positioned(
                bottom: 24,
                left: 0,
                right: 0,
                child: Center(
                    child: Semantics(
                  liveRegion: true,
                  child: Text(l10n.loginEntering,
                      style: const TextStyle(
                          color: Colors.white,
                          shadows: [Shadow(blurRadius: 4)])),
                ))),
        ])),
      ),
    );
  }
}
