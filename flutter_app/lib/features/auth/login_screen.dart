import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../providers/settings_provider.dart';
import '../../services/api_client.dart';
import '../../services/fcm_push_service.dart';
import 'entrance_door.dart';
import 'onboarding_screen.dart';
import 'pair_server_screen.dart';
import 'register_screen.dart';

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
    duration: const Duration(milliseconds: 640),
  );
  final _serverUrlCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  bool _restoring = true;
  bool _offerSetup = false;
  bool _checking = false;
  bool _loading = false;
  bool _entering = false;
  bool _isConnected = false;
  String? _connStatus;
  String? _error;

  bool get _busy => _restoring || _loading || _entering;

  String? get _serverAddress {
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
      FcmPushService.instance.initInBackground();
      await _enterHome(animate: false);
    } else if (_serverAddress != null) {
      unawaited(_testConnection());
    }
  }

  Future<void> _testConnection() async {
    if (_checking || _busy) return;
    final l10n = AppLocalizations.of(context)!;
    final url = _requireServer(l10n);
    if (url == null) return;
    final settings = context.read<SettingsProvider>();
    setState(() {
      _checking = true;
      _isConnected = false;
      _connStatus = l10n.checking;
      _error = null;
    });
    try {
      final response = await _client.get(
        '$url/api/v1/system/health',
        options: Options(connectTimeout: const Duration(seconds: 3)),
      );
      if (!mounted || _serverAddress != url) return;
      if (response.statusCode == 200) {
        if (!_busy) await settings.setServerUrl(url);
        if (!mounted || _serverAddress != url) return;
        setState(() {
          _isConnected = true;
          _connStatus = l10n.connectSuccess;
        });
      } else {
        setState(() => _connStatus = l10n.connectFailed);
      }
    } catch (_) {
      if (mounted && _serverAddress == url) {
        setState(() => _connStatus = l10n.connectFail);
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _login() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context)!;
    final username = _usernameCtrl.text.trim();
    final password = _passwordCtrl.text.trim();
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
      final response = await _client.post(
        '$url/api/v1/auth/login',
        data: {'username': username, 'password': password},
        options: Options(connectTimeout: const Duration(seconds: 5)),
      );
      if (!mounted) return;
      final data = response.data as Map<String, dynamic>;
      final token = data['access_token'] as String;
      await settings.setAuth(
          token, data['user_id'] as int, data['nickname'] as String);
      if (!mounted) return;
      ApiClient().configure(baseUrl: url, token: token);
      FcmPushService.instance.initInBackground();
      TextInput.finishAutofillContext();
      await _enterHome();
    } on DioException catch (error) {
      final detail = error.response?.data;
      if (mounted) {
        setState(() => _error = detail is Map && detail['detail'] != null
            ? detail['detail'].toString()
            : l10n.loginFailed);
      }
    } catch (_) {
      if (mounted) setState(() => _error = l10n.connectFailed);
    } finally {
      if (mounted && !_entering) setState(() => _loading = false);
    }
  }

  Future<void> _enterHome({bool animate = true}) async {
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
  }

  Future<void> _openRegistration() async {
    final url = _requireServer(AppLocalizations.of(context)!);
    if (url == null) return;
    final settings = context.read<SettingsProvider>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await settings.setServerUrl(url);
      if (!mounted) return;
      final registered = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) =>
              RegisterScreen(client: _client, returnToEntrance: true),
        ),
      );
      if (mounted && registered == true) await _enterHome();
    } catch (_) {
      if (mounted) {
        setState(() => _error = AppLocalizations.of(context)!.connectFailed);
      }
    } finally {
      if (mounted && !_entering) setState(() => _loading = false);
    }
  }

  Future<void> _openSetup() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
          builder: (_) => const OnboardingScreen(fromEntrance: true)),
    );
    if (mounted && context.read<SettingsProvider>().isLoggedIn) {
      await _enterHome();
    }
  }

  void _openPairing() {
    Navigator.of(context).push(
      MaterialPageRoute(
        settings: const RouteSettings(name: '/pair-server'),
        builder: (_) => PairServerScreen(initialServerUrl: _serverAddress),
      ),
    );
  }

  Future<void> _forgotPassword() async {
    final l10n = AppLocalizations.of(context)!;
    final url = _requireServer(l10n);
    if (url == null) return;
    final username = TextEditingController(text: _usernameCtrl.text);
    final password = TextEditingController();
    final confirmation = TextEditingController();
    final route = DialogRoute<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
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
    final accepted = await Navigator.of(context).push(route);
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
        options: Options(connectTimeout: const Duration(seconds: 5)),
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
    _door.dispose();
    _serverUrlCtrl.dispose();
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    if (widget.client == null) _client.close(force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final scheme = theme.colorScheme.copyWith(
      primary: dark ? const Color(0xffe1c990) : const Color(0xff365747),
      onPrimary: dark ? const Color(0xff22251d) : const Color(0xfffffcf3),
      onSurface: dark ? const Color(0xfff4efdf) : const Color(0xff253329),
      onSurfaceVariant:
          dark ? const Color(0xffc9cdbf) : const Color(0xff535e52),
    );
    final paper = dark ? const Color(0xff242b25) : const Color(0xfff4efe3);
    final inputFill = dark ? const Color(0xff343e36) : const Color(0xfffffcf4);
    if (_entering) {
      return Scaffold(
        backgroundColor: paper,
        body: Stack(
          fit: StackFit.expand,
          children: [
            ClipRect(child: EntranceDoor(opening: _door, closeUp: true)),
            SafeArea(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Material(
                    color: paper,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(l10n.loginEntering,
                            style: TextStyle(color: scheme.onSurface)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final fieldBorder =
        OutlineInputBorder(borderRadius: BorderRadius.circular(8));
    final form = Theme(
      data: theme.copyWith(
        colorScheme: scheme,
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: inputFill,
          border: fieldBorder,
          enabledBorder: fieldBorder.copyWith(
              borderSide: BorderSide(color: scheme.outlineVariant)),
          focusedBorder: fieldBorder.copyWith(
              borderSide: BorderSide(color: scheme.primary, width: 2)),
        ),
      ),
      child: AutofillGroup(
        onDisposeAction: AutofillContextAction.cancel,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.appName,
              style: theme.textTheme.headlineLarge?.copyWith(
                color: scheme.onSurface,
                fontFamily: 'serif',
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 14),
            if (_offerSetup) ...[
              OutlinedButton(
                onPressed: _busy ? null : _openSetup,
                child: Text(l10n.entranceSetup),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _serverUrlCtrl,
              enabled: !_busy,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: l10n.serverAddress,
                hintText: l10n.serverUrlHint,
                prefixIcon: const Icon(Icons.dns_outlined),
              ),
              onChanged: (_) => setState(() {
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
                  color:
                      _isConnected ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
            ),
            Wrap(
              spacing: 6,
              children: [
                TextButton(
                    onPressed: _busy || _checking ? null : _testConnection,
                    child: Text(l10n.testConnection)),
                TextButton(
                    onPressed: _busy ? null : _openPairing,
                    child: Text(l10n.serverIdentityEntryPair)),
              ],
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _usernameCtrl,
              enabled: !_busy,
              autofillHints: const [AutofillHints.username],
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(labelText: l10n.username),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _passwordCtrl,
              enabled: !_busy,
              autofillHints: const [AutofillHints.password],
              obscureText: true,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(labelText: l10n.password),
              onSubmitted: (_) => _login(),
            ),
            if (_error case final error?) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(error, style: TextStyle(color: scheme.error)),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: scheme.primary,
                foregroundColor: scheme.onPrimary,
                minimumSize: const Size(0, 49),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: _busy ? null : _login,
              child: _loading
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(l10n.login),
            ),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                TextButton(
                    onPressed: _busy ? null : _openRegistration,
                    child: Text(l10n.noAccountRegister)),
                TextButton(
                    onPressed: _busy ? null : _forgotPassword,
                    child: Text(l10n.loginForgotPassword)),
              ],
            ),
          ],
        ),
      ),
    );

    return Scaffold(
      backgroundColor: paper,
      body: SafeArea(
        child: LayoutBuilder(builder: (context, viewport) {
          final wide = viewport.maxWidth >= 760;
          final spacing = wide ? 30.0 : 18.0;
          final scene = ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              width: double.infinity,
              height: wide ? 466 : 184,
              child: EntranceDoor(
                opening: _door,
                onMailbox: _busy ? null : _forgotPassword,
                mailboxLabel: l10n.loginForgotPassword,
              ),
            ),
          );
          return SingleChildScrollView(
            padding: EdgeInsets.all(spacing),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                  minHeight: math.max(0, viewport.maxHeight - spacing * 2)),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: wide ? 960 : 430),
                  child: wide
                      ? Row(
                          children: [
                            Expanded(child: scene),
                            const SizedBox(width: 44),
                            SizedBox(width: 334, child: form),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [scene, const SizedBox(height: 16), form],
                        ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}
