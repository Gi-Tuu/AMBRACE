import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:async';

import 'package:flutter/material.dart';

import 'ledger_paper.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_localizations.dart';
import '../../services/api_client.dart';
import '../../services/server_identity.dart';

/// Standalone entry used outside the porch. The ledger embeds the same fields.
class PairServerScreen extends StatelessWidget {
  const PairServerScreen({super.key, this.initialServerUrl});
  final String? initialServerUrl;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.serverIdentityTitle)),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: PairServerForm(initialServerUrl: initialServerUrl),
      ),
    );
  }
}

class PairServerForm extends StatefulWidget {
  const PairServerForm(
      {super.key, this.initialServerUrl, this.onBack, this.onPaired});
  final String? initialServerUrl;
  final VoidCallback? onBack;
  final ValueChanged<String>? onPaired;

  @override
  State<PairServerForm> createState() => _PairServerFormState();
}

class _PairServerFormState extends State<PairServerForm> {
  PairResult? _candidate;
  Completer<bool>? _confirmation;
  final _codeCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  bool _loading = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    final identity = ServerIdentity.instance;
    identity.ensureLoaded().then((_) {
      if (!mounted) return;
      setState(() {});
    });
    _urlCtrl.text = kIsWeb ? Uri.base.origin : widget.initialServerUrl ?? ApiClient().baseUrl;
  }

  @override
  void dispose() {
    _answer(false);
    _codeCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  String _failureText(AppLocalizations l10n, String? failure) {
    switch (failure) {
      case 'no_code':
        return l10n.serverIdentityNoCode;
      case 'network':
        return l10n.serverIdentityNetworkFail;
      case 'unsupported':
        return l10n.serverIdentityUnsupported;
      case 'fp_mismatch':
        return l10n.serverIdentityFpMismatch;
      default:
        return l10n.serverIdentityFailedBody;
    }
  }

  Future<bool> _reviewFingerprint(PairResult candidate) {
    if (!mounted) return Future.value(false);
    final answer = Completer<bool>();
    setState(() {
      _candidate = candidate;
      _confirmation = answer;
    });
    return answer.future;
  }

  void _answer(bool confirmed) {
    final answer = _confirmation;
    if (answer != null && !answer.isCompleted) answer.complete(confirmed);
  }

  Future<void> _startPairing() async {
    if (_loading) return;
    final l10n = AppLocalizations.of(context)!;
    final code = _codeCtrl.text.trim().toUpperCase();
    final url = _urlCtrl.text.trim();
    if (!ServerIdentity.isPairingCodeValid(code)) {
      setState(() => _message = l10n.serverIdentityCodeInvalid);
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty) {
      setState(() => _message = l10n.loginServerInvalid);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _loading = true;
      _message = l10n.serverIdentityPairing;
    });
    try {
      final identity = ServerIdentity.instance;
      await identity.ensureLoaded();
      if (!mounted) return;
      final result = await identity.pair(code, url,
          confirmFingerprint: _reviewFingerprint);
      if (!mounted) return;
      if (result.ok || result.failure == 'cancelled') _codeCtrl.clear();
      setState(() {
        _message = result.ok
            ? result.fingerprintDisplay
            : result.failure == 'cancelled'
                ? l10n.cancelled
                : _failureText(l10n, result.failure);
      });
      if (result.ok) widget.onPaired?.call(url);
    } catch (_) {
      if (mounted) setState(() => _message = l10n.serverIdentityFailedBody);
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _candidate = null;
          _confirmation = null;
        });
      }
    }
  }

  Future<void> _unpair() async {
    final l10n = AppLocalizations.of(context)!;
    await ServerIdentity.instance.unpair();
    if (!mounted) return;
    setState(() => _message = l10n.serverIdentityRevoked);
  }

  Future<void> _setMode(String mode) async {
    await ServerIdentity.instance.saveVerifyMode(mode);
    if (!mounted) return;
    setState(() {});
  }

  /// 三态显示（方案 §4.5：不许制造全绿错觉）。已配对但没开校验时说「未开启校验」，
  /// 「受保护」也限定在「白名单端点」，图片/音频直链等未覆盖通道由下面的说明文案点明。
  String _stateText(AppLocalizations l10n, ServerIdentity identity) {
    final fp = identity.fingerprintDisplay;
    final state = widget.onBack == null
        ? identity.protectionState
        : identity.protectionStateFor(_urlCtrl.text.trim());
    switch (state) {
      case ProtectionState.unpaired:
        return l10n.serverIdentityStatusUnpaired;
      case ProtectionState.unprotected:
        return l10n.serverIdentityStatusUnprotected(fp);
      case ProtectionState.guarded:
        return l10n.serverIdentityStatusGuarded(fp);
      case ProtectionState.partial:
        return l10n.serverIdentityStatusPartial(fp);
    }
  }

  Widget _statusCard(AppLocalizations l10n, ServerIdentity identity) {
    final paired = widget.onBack == null
        ? identity.isPaired
        : identity.isPairedFor(_urlCtrl.text.trim());
    final counters = identity.verifiedCount +
        identity.mismatchCount +
        identity.unsignedCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_stateText(l10n, identity)),
        if (paired && counters > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(l10n.serverIdentityUnverifiedWarn(
                identity.verifiedCount,
                identity.mismatchCount,
                identity.unsignedCount)),
          ),
        if (paired && widget.onBack != null) ...[
          Text(l10n.serverIdentityModeLabel),
          Wrap(spacing: 4, children: [
            for (final entry in {
              'off': l10n.serverIdentityModeOff,
              'shadow': l10n.serverIdentityModeShadow,
              'enforce': l10n.serverIdentityModeEnforce
            }.entries)
              LedgerChoice(entry.value,
                  selected: identity.verifyMode == entry.key,
                  onPressed: _loading ? null : () => _setMode(entry.key)),
          ]),
        ],
        if (paired && widget.onBack == null)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(l10n.serverIdentityModeLabel),
              const SizedBox(width: 8),
              DropdownButton<String>(
                value: identity.verifyMode,
                onChanged:
                    _loading ? null : (v) => v == null ? null : _setMode(v),
                items: [
                  DropdownMenuItem(
                      value: 'off', child: Text(l10n.serverIdentityModeOff)),
                  DropdownMenuItem(
                      value: 'shadow',
                      child: Text(l10n.serverIdentityModeShadow)),
                  DropdownMenuItem(
                      value: 'enforce',
                      child: Text(l10n.serverIdentityModeEnforce)),
                ],
              ),
            ],
          ),
        if (paired)
          TextButton(
            onPressed: _loading ? null : _unpair,
            child: Text(l10n.serverIdentityUnpair),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final identity = ServerIdentity.instance;
    final candidate = _candidate;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.onBack != null)
          LedgerHeading(l10n.serverIdentityTitle,
              trailing:
                  TextButton(onPressed: widget.onBack, child: Text(l10n.back))),
        if (candidate != null) ...[
          Text(l10n.serverIdentityFingerprintConfirm(
              candidate.serverName.isEmpty ? '-' : candidate.serverName,
              candidate.fingerprintDisplay)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, children: [
            TextButton(
                onPressed: () => _answer(false),
                child: Text(l10n.serverIdentityConfirmNo)),
            FilledButton(
                onPressed: () => _answer(true),
                child: Text(l10n.serverIdentityConfirmYes)),
          ]),
        ] else ...[
          _statusCard(l10n, identity),
          const SizedBox(height: 12),
          TextField(
            enabled: !_loading,
            controller: _urlCtrl,
            readOnly: kIsWeb,
            onChanged: (_) => setState(() {}),
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: l10n.serverAddress,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            enabled: !_loading,
            enableSuggestions: false,
            autocorrect: false,
            controller: _codeCtrl,
            textCapitalization: TextCapitalization.characters,
            maxLength: ServerIdentity.codeLength,
            inputFormatters: [
              FilteringTextInputFormatter.allow(
                  RegExp('[${ServerIdentity.codeAlphabet}a-z]')),
              UpperCaseFormatter(),
            ],
            decoration: InputDecoration(
              labelText: l10n.channelQrNeedVerifyTitle,
              hintText: l10n.serverIdentityCodeHint,
              counterText: '',
            ),
          ),
          const SizedBox(height: 8),
          Text(l10n.serverIdentityNote,
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          Align(
              alignment: widget.onBack == null
                  ? Alignment.center
                  : Alignment.centerRight,
              widthFactor: 1,
              child: SizedBox(
                  width: widget.onBack == null ? double.infinity : null,
                  child: FilledButton(
                    onPressed: _loading ? null : _startPairing,
                    child: Text(_loading
                        ? l10n.serverIdentityPairing
                        : l10n.serverIdentityPair),
                  ))),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_message!,
                  style: Theme.of(context).textTheme.bodyMedium),
            ),
        ],
      ],
    );
  }
}

/// 配对码统一按大写处理（后端派生前也会 `upper()`，此处只为显示一致）
class UpperCaseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    return newValue.copyWith(text: newValue.text.toUpperCase());
  }
}
