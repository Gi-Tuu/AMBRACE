import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import '../../models/user_profile.dart';
import '../../providers/settings_provider.dart';
import '../../services/api_client.dart';
import '../../widgets/message_bubble.dart';
import '../../widgets/photo_stack.dart';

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
    setState(() {
      _loading = true;
      _error = null;
    });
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
        _gender = switch (profile.gender) {
          'male' || '男' => 'male',
          'female' || '女' => 'female',
          'other' || '其他' => 'other',
          _ => '',
        };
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
    final settings = context.read<SettingsProvider?>();
    final nickname = _nameCtrl.text.trim();
    try {
      await ApiClient().updateProfile({
        'nickname': nickname,
        'gender': _gender,
        'birthday': _birthdayCtrl.text.trim(),
        if (_heightCtrl.text.trim().isNotEmpty)
          'height': double.tryParse(_heightCtrl.text.trim()),
        if (_weightCtrl.text.trim().isNotEmpty)
          'weight': double.tryParse(_weightCtrl.text.trim()),
      });
      await settings?.setNickname(nickname);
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
      bool readOnly = false,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: TextFormField(
          controller: ctrl,
          readOnly: readOnly,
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
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(l10n.profileLoadFail(_error!), textAlign: TextAlign.center),
                          TextButton(onPressed: _load, child: Text(l10n.retry)),
                        ],
                      ),
                    )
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
                        field(label: l10n.username, ctrl: _idCtrl, readOnly: true),
                        field(label: l10n.nickname, ctrl: _nameCtrl),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: DropdownButtonFormField<String>(
                            initialValue: _gender.isEmpty ? null : _gender,
                            decoration: InputDecoration(
                                labelText: l10n.gender, isDense: true),
                            items: [
                              DropdownMenuItem(value: 'male', child: Text(l10n.genderMale)),
                              DropdownMenuItem(value: 'female', child: Text(l10n.genderFemale)),
                              DropdownMenuItem(value: 'other', child: Text(l10n.genderOther)),
                            ],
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


/// 镜前「个人描述」：贴在镜框左下角的一张手撕便签。
///
/// 没有输入框轮廓——铅笔字直接写在横线格上；写完按一下图钉就收好（保存）。
/// 卡片本身透明，只有这张纸；矩形由场景按镜框投影上报。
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
      setState(() => _ctrl.text = (r.data['bio'] as String?) ?? '');
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  /// 按图钉＝把便签按回镜框，顺手把描述存掉。
  Future<void> _pin() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await ApiClient().dio.put('/api/v1/auth/profile',
          data: {'bio': _ctrl.text.trim()});
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context)!;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.profileSaveFail(error.toString()))),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Transform.rotate(
      angle: -0.03,
      child: Stack(clipBehavior: Clip.none, children: [
        const Positioned.fill(
          child: CustomPaint(
            painter: TornPaperPainter(seed: 77, tint: PhotoBox.photoBack),
          ),
        ),
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 14, 10),
            child: Column(children: [
              SizedBox(
                width: double.infinity,
                child: PencilNote(text: l10n.profileBio, align: TextAlign.left),
              ),
              const SizedBox(height: 2),
              Expanded(child: _RuledNote(controller: _ctrl)),
              const SizedBox(height: 2),
              PencilNote(text: l10n.bioPinHint),
            ]),
          ),
        ),
        Positioned(
          top: -9,
          left: 0,
          right: 0,
          child: Center(child: _BrassPin(busy: _saving, onTap: _pin)),
        ),
      ]),
    );
  }
}

/// 横线格上的铅笔字：格子是画出来的，字直接落在格子上，没有输入框轮廓。
class _RuledNote extends StatelessWidget {
  const _RuledNote({required this.controller});

  final TextEditingController controller;

  static const _line = 24.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, bounds) {
          final lines = (bounds.maxHeight / _line).floor().clamp(3, 40);
          return Stack(children: [
            Positioned.fill(
              child: CustomPaint(painter: _NoteRules(lines: lines, line: _line)),
            ),
            Positioned.fill(
              child: TextField(
                controller: controller,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                style: const TextStyle(
                  fontSize: 15,
                  height: _line / 15,
                  color: PhotoBox.ink,
                ),
                cursorColor: PhotoBox.pencil,
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
          ]);
        },
      );
}

class _NoteRules extends CustomPainter {
  const _NoteRules({required this.lines, required this.line});

  final int lines;
  final double line;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = PhotoBox.ruling
      ..strokeWidth = 0.8;
    for (var i = 1; i <= lines; i++) {
      final y = i * line - 0.4;
      if (y > size.height) break;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_NoteRules old) => old.lines != lines || old.line != line;
}

/// 黄铜图钉：按一下把便签按回镜框（保存）。命中区比钉头大，免得手指点不中。
class _BrassPin extends StatelessWidget {
  const _BrassPin({required this.busy, required this.onTap});

  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        key: const Key('bio-pin'),
        behavior: HitTestBehavior.opaque,
        onTap: busy ? null : onTap,
        child: SizedBox(
          width: 46,
          height: 34,
          child: Center(
            child: Container(
              width: 24,
              height: 24,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  center: Alignment(-0.35, -0.45),
                  radius: 0.95,
                  colors: [
                    Color(0xffe9cf86),
                    Color(0xffa8873f),
                    Color(0xff6d5322),
                  ],
                ),
                boxShadow: [
                  BoxShadow(
                    color: Color(0x4d2a1c10),
                    blurRadius: 4,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: busy
                  ? const Padding(
                      padding: EdgeInsets.all(6),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Color(0xff4d3c2c),
                      ),
                    )
                  : null,
            ),
          ),
        ),
      );
}
