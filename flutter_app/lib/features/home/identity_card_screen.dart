import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import '../../models/user_profile.dart';
import '../../services/api_client.dart';

/// 拥爱身份证近景里的可编辑资料卡：点右下「更新身份」写回用户资料。
class IdentityCardScreen extends StatefulWidget {
  const IdentityCardScreen({super.key});

  @override
  State<IdentityCardScreen> createState() => _IdentityCardScreenState();
}

class _IdentityCardScreenState extends State<IdentityCardScreen> {
  final _formKey = GlobalKey<FormState>();
  final _idCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _birthdayCtrl = TextEditingController();
  final _heightCtrl = TextEditingController();
  final _weightCtrl = TextEditingController();
  String _gender = '';
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await ApiClient().dio.get('/api/v1/auth/profile');
      final profile = UserProfile.fromJson(r.data as Map<String, dynamic>);
      if (!mounted) return;
      setState(() {
        _idCtrl.text = profile.username;
        _nameCtrl.text = profile.nickname;
        _birthdayCtrl.text = profile.birthday ?? '';
        _heightCtrl.text = profile.height?.toStringAsFixed(1) ?? '';
        _weightCtrl.text = profile.weight?.toStringAsFixed(1) ?? '';
        _gender = profile.gender ?? '';
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final l10n = AppLocalizations.of(context)!;
    try {
      await ApiClient().dio.put('/api/v1/auth/profile', data: {
        'username': _idCtrl.text.trim(),
        'nickname': _nameCtrl.text.trim(),
        'gender': _gender,
        'birthday': _birthdayCtrl.text.trim(),
        if (_heightCtrl.text.trim().isNotEmpty)
          'height': double.tryParse(_heightCtrl.text.trim()),
        if (_weightCtrl.text.trim().isNotEmpty)
          'weight': double.tryParse(_weightCtrl.text.trim()),
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.profileSaveSuccess)),
        );
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.profileSaveFail(e.toString()))),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _idCtrl.dispose();
    _nameCtrl.dispose();
    _birthdayCtrl.dispose();
    _heightCtrl.dispose();
    _weightCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final ink = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff795030),
        onSurface: const Color(0xff3a2819),
        onSurfaceVariant: const Color(0xff604530),
      ),
    );
    Widget field({
      required String label,
      required TextEditingController ctrl,
      TextInputType? keyboard,
      String? hint,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: TextFormField(
          controller: ctrl,
          keyboardType: keyboard,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            isDense: true,
            border: const UnderlineInputBorder(),
          ),
        ),
      );
    }

    return Theme(
      data: ink,
      child: Material(
        type: MaterialType.transparency,
        child: Form(
          key: _formKey,
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xfff5e7d1),
              borderRadius: BorderRadius.circular(14),
              boxShadow: const [
                BoxShadow(color: Color(0x552a1c0d), blurRadius: 12, offset: Offset(0, 4)),
              ],
            ),
            padding: const EdgeInsets.all(14),
            child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(child: Text(_error!))
                  : ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
                      children: [
                        Row(children: [
                          CircleAvatar(
                            radius: 22,
                            backgroundColor: const Color(0xffc9b79b),
                            child: Text(_nameCtrl.text.isNotEmpty
                                ? _nameCtrl.text[0]
                                : '?'),
                          ),
                          const SizedBox(width: 12),
                          Expanded(child: Text(l10n.profileEditInfo,
                              style: const TextStyle(
                                  fontFamily: 'Georgia',
                                  fontSize: 19,
                                  fontWeight: FontWeight.bold))),
                        ]),
                        const SizedBox(height: 8),
                        field(label: l10n.username, ctrl: _idCtrl),
                        field(label: l10n.nickname, ctrl: _nameCtrl),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: DropdownButtonFormField<String>(
                            initialValue: _gender.isEmpty ? null : _gender,
                            decoration: InputDecoration(
                                labelText: l10n.gender, isDense: true),
                            items: [
                              l10n.genderMale,
                              l10n.genderFemale,
                              l10n.genderOther,
                            ].map((label) => DropdownMenuItem(
                                value: label, child: Text(label))).toList(),
                            onChanged: (v) => setState(() => _gender = v ?? ''),
                          ),
                        ),
                        field(label: l10n.birthday, ctrl: _birthdayCtrl,
                            hint: l10n.birthdayHint,
                            keyboard: TextInputType.datetime),
                        Row(children: [
                          Expanded(child: field(label: l10n.profileHeightCm,
                              ctrl: _heightCtrl, keyboard: TextInputType.number)),
                          const SizedBox(width: 12),
                          Expanded(child: field(label: l10n.profileWeightKg,
                              ctrl: _weightCtrl, keyboard: TextInputType.number)),
                        ]),
                        const SizedBox(height: 14),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton.icon(
                            onPressed: _saving ? null : _save,
                            icon: _saving
                                ? const SizedBox(width: 16, height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.save_outlined),
                            label: Text(l10n.identityUpdate),
                          ),
                        ),
                      ],
                    ),
          ),
        ),
      ),
    );
  }
}


/// 化妆品热点里的「个人描述」独立编辑卡，不再从旧编辑资料页进入。
class PersonalBioScreen extends StatefulWidget {
  const PersonalBioScreen({super.key});
  @override
  State<PersonalBioScreen> createState() => _PersonalBioScreenState();
}

class _PersonalBioScreenState extends State<PersonalBioScreen> {
  final _ctrl = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    ApiClient().dio.get('/api/v1/auth/profile').then((r) {
      if (!mounted) return;
      _ctrl.text = (r.data['bio'] as String?) ?? '';
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _ctrl,
            maxLines: 5,
            decoration: InputDecoration(
              labelText: l10n.profileBio,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: _saving ? null : () async {
                setState(() => _saving = true);
                try {
                  await ApiClient().dio.put('/api/v1/auth/profile',
                      data: {'bio': _ctrl.text.trim()});
                  if (!context.mounted) return;
                  Navigator.of(context).pop(true);
                } finally {
                  if (mounted) setState(() => _saving = false);
                }
              },
              icon: const Icon(Icons.save_outlined),
              label: Text(l10n.save),
            ),
          ),
        ]),
      ),
    );
  }
}
