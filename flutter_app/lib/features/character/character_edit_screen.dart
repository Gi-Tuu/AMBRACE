import 'dart:io';
import 'dart:math';
import 'package:audioplayers/audioplayers.dart';
import 'package:dio/dio.dart';
import 'package:country_flags/country_flags.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../models/character.dart';
import '../../services/api_client.dart';
import '../../services/api_exception.dart';
import '../../theme/aurora_tokens.dart';
import '../../widgets/ios_card_group.dart';
import '../../features/character/edit_form_widgets.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import "package:ai_companion/theme/tokens.dart";

import 'nationalities.dart';

// 音色预设（与后端 tts_service.VOICE_PRESETS 保持一致；显示文案统一走 _voiceLabel(l10n, key) 的 i18n）
const List<({String key})> kVoicePresets = [
  (key: 'xiaoxiao'),
  (key: 'xiaoyi'),
  (key: 'xiaobei'),
  (key: 'xiaoni'),
  (key: 'hiugaai'),
  (key: 'hiumaan'),
  (key: 'hsiaochen'),
  (key: 'yunxi'),
  (key: 'yunjian'),
  (key: 'yunyang'),
  (key: 'yunfeng'),
  (key: 'wanlung'),
];

enum LetterSubmission { created, rejected, retry }

class CharacterEditScreen extends StatefulWidget {
  final AICharacter? character;
  final bool onPaper;
  final bool? letterBack;
  final VoidCallback? onTurnLetter;
  const CharacterEditScreen({super.key, this.character})
      : onPaper = false, letterBack = null, onTurnLetter = null;
  const CharacterEditScreen.letter({
    super.key, this.character, this.letterBack, this.onTurnLetter,
  }) : onPaper = true;

  @override
  CharacterEditScreenState createState() => CharacterEditScreenState();
}

class CharacterEditScreenState extends State<CharacterEditScreen> {
  final _formKey = GlobalKey<FormState>();
  final _letterNameKey = GlobalKey();
  bool _packedLetter = false;
  bool _letterBack = false;
  String? _letterRequestId;
  AICharacter? _updatedCharacter;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _personalityCtrl;
  late final TextEditingController _styleCtrl;
  late final TextEditingController _appearanceCtrl;
  late final TextEditingController _heightCtrl;
  late final TextEditingController _weightCtrl;
  late final TextEditingController _birthdayCtrl;
  late final TextEditingController _bioCtrl;
  String _gender = '';
  String _voice = '';
  double _voiceRate = 1.0;
  double _voicePitch = 0.0;
  String? _nationality;
  bool _nationalityOpen = false;
  String _nationalityQuery = '';
  String? _avatarUrl;
  bool _uploadingAvatar = false;
  bool _saving = false;
  // 话痨度（群聊调度 L1，2026-08-25）：0-100；未触碰时提交 null（后端按性格推断）
  double _talkativeness = 50;
  bool _talkativenessLocked = false;
  bool _talkativenessSet = false;
  // 角色绑定 LLM 配置（#68 P2：默认（不绑定）/ 我的 LLM 配置 / 主账号共享配置）
  int? _llmConfigId;
  List<Map<String, dynamic>> _llmConfigs = [];
  // S3 音色：云端音色清单（服务端可扩，GET /api/v1/system/tts-voices）
  List<Map<String, String>> _cloudVoices = [];
  final AudioPlayer _previewPlayer = AudioPlayer();
  bool _previewing = false;
  bool get isEditing => widget.character != null;

  @override
  void initState() {
    super.initState();
    final c = widget.character;
    _nameCtrl = TextEditingController(text: c?.name ?? '');
    _personalityCtrl = TextEditingController(text: c?.personality ?? '');
    _styleCtrl = TextEditingController(text: c?.chatStyle ?? '');
    _appearanceCtrl = TextEditingController(text: c?.appearance ?? '');
    _heightCtrl = TextEditingController(text: c?.height?.toString() ?? '');
    _weightCtrl = TextEditingController(text: c?.weight?.toString() ?? '');
    _birthdayCtrl = TextEditingController(text: c?.birthday ?? '');
    _bioCtrl = TextEditingController(text: c?.bio ?? '');
    _gender = c?.gender ?? '';
    _voice = c?.voice ?? '';
    _voiceRate = c?.voiceRate ?? 1.0;
    _voicePitch = c?.voicePitch ?? 0.0;
    final nationality = c?.nationality;
    _nationality = const {'TW', 'HK', 'MO'}.contains(nationality)
        ? 'CN'
        : nationality;
    _avatarUrl = c?.avatarUrl;
    _talkativeness = (c?.talkativeness ?? 50).toDouble();
    _talkativenessLocked = c?.talkativenessLocked ?? false;
    _talkativenessSet = c?.talkativeness != null;
    _llmConfigId = c?.userLlmConfigId;
    _loadLlmConfigs();
    _loadCloudVoices();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _personalityCtrl.dispose();
    _styleCtrl.dispose();
    _appearanceCtrl.dispose();
    _heightCtrl.dispose();
    _weightCtrl.dispose();
    _birthdayCtrl.dispose();
    _bioCtrl.dispose();
    _previewPlayer.dispose();
    super.dispose();
  }

  /// 试听当前音色：固定文案合成并播放（音色/语速/语调即时生效）
  Future<void> _loadLlmConfigs() async {
    try {
      final list = await ApiClient().listLlmConfigs();
      if (mounted) setState(() => _llmConfigs = list);
    } catch (_) {
      if (mounted) setState(() => _llmConfigs = []);
    }
  }

  /// S3 音色：拉云端音色清单（服务端可扩）；拉不到只少几个候选，不打断编辑页
  Future<void> _loadCloudVoices() async {
    try {
      final r = await ApiClient().dio.get('/api/v1/system/tts-voices');
      final raw = (r.data as Map)['voices'] as List? ?? const [];
      final list = raw
          .whereType<Map>()
          .map((e) => {
                'id': '${e['id'] ?? ''}',
                'label': '${e['label'] ?? ''}',
              })
          .where((e) => e['id']!.isNotEmpty)
          .toList();
      if (mounted) setState(() => _cloudVoices = list);
    } catch (_) {
      // 静默：下拉仍有「默认 + 本地预设」可用
    }
  }

  Future<void> _previewVoice() async {
    final l10n = AppLocalizations.of(context)!;
    if (_previewing) return;
    setState(() => _previewing = true);
    try {
      final url = await ApiClient().speechPreview(
        voice: _voice,
        voiceRate: _voiceRate,
        voicePitch: _voicePitch,
        gender: _gender,
      );
      if (!mounted) return;
      if (url.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.voicePreviewFailConfig)),
        );
        return;
      }
      await _previewPlayer.stop();
      await _previewPlayer.play(UrlSource(ApiClient().resolveUrl(url)));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.voicePreviewFailNet)),
        );
      }
    } finally {
      if (mounted) setState(() => _previewing = false);
    }
  }

  Future<void> _pickAvatar() async {
    final l10n = AppLocalizations.of(context)!;
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1024,
      maxHeight: 1024,
      imageQuality: 85,
    );
    if (picked == null || !mounted) return;
    setState(() => _uploadingAvatar = true);
    try {
      final up = await ApiClient().uploadAvatar(File(picked.path));
      final url = up["url"] as String? ?? "";
      if (url.isEmpty) throw Exception("empty url");
      if (mounted) setState(() => _avatarUrl = url);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.avatarUploadFail)));
      }
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  bool packLetter() {
    if (!widget.onPaper || isEditing || _saving || _uploadingAvatar) return false;
    if (widget.letterBack == true && _nameCtrl.text.trim().isEmpty) {
      widget.onTurnLetter?.call();
      return false;
    }
    if (_formKey.currentState?.validate() != true) {
      final name = _letterNameKey.currentContext;
      if (name != null) Scrollable.ensureVisible(name);
      return false;
    }
    FocusScope.of(context).unfocus();
    _packedLetter = true;
    return true;
  }

  void extractLetter() {
    _packedLetter = false;
  }

  Future<LetterSubmission> stampLetter() async {
    if (!widget.onPaper || !_packedLetter || _saving) {
      return LetterSubmission.retry;
    }
    final random = Random.secure();
    _letterRequestId ??= List.generate(5, (_) => random.nextInt(1 << 30))
        .map((part) => part.toRadixString(16).padLeft(8, '0')).join();
    return _save();
  }

  Future<AICharacter?> saveLetterEdit() async {
    if (!widget.onPaper || !isEditing || _saving || _uploadingAvatar) {
      return null;
    }
    if (_letterBack && _nameCtrl.text.trim().isEmpty) {
      setState(() => _letterBack = false);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return null;
    }
    if (_formKey.currentState?.validate() != true) {
      final name = _letterNameKey.currentContext;
      if (name != null && name.mounted) Scrollable.ensureVisible(name);
      return null;
    }
    FocusScope.of(context).unfocus();
    return await _save() == LetterSubmission.created ? _updatedCharacter : null;
  }

  Future<LetterSubmission> _save() async {
    final l10n = AppLocalizations.of(context)!;
    if (_saving || (!widget.onPaper && !_formKey.currentState!.validate())) {
      return LetterSubmission.rejected;
    }
    setState(() => _saving = true);

    final api = ApiClient();
    final data = {
      'name': widget.onPaper ? _nameCtrl.text.trim() : _nameCtrl.text,
      'avatar_url': _avatarUrl,
      'personality': _personalityCtrl.text,
      'chat_style': _styleCtrl.text,
      'appearance': _appearanceCtrl.text,
      'height': _heightCtrl.text.isNotEmpty ? int.tryParse(_heightCtrl.text) : null,
      'weight': _weightCtrl.text.isNotEmpty ? int.tryParse(_weightCtrl.text) : null,
      'gender': _gender.isNotEmpty ? _gender : null,
      'birthday': _birthdayCtrl.text.trim().isNotEmpty ? _birthdayCtrl.text.trim() : null,
      'bio': _bioCtrl.text.trim().isNotEmpty ? _bioCtrl.text.trim() : null,
      'voice': _voice.isNotEmpty ? _voice : null,
      'voice_rate': _voiceRate,
      'voice_pitch': _voicePitch,
      'nationality': _nationality,
      'talkativeness': _talkativenessSet ? _talkativeness.round() : null,
      'talkativeness_locked': _talkativenessLocked,
      'user_llm_config_id': _llmConfigId,
    };

    try {
      AICharacter? created;
      if (isEditing) {
        _updatedCharacter = await api.updateCharacter(widget.character!.id, data);
      } else {
        created = await api.createCharacter(data, idempotencyKey: _letterRequestId);
      }
      if (mounted) {
        // 创建角色成功后：一次性询问「是否生成问候语？」（编辑已有角色不弹，保留字段）
        if (!isEditing && created != null) {
          await _maybeGenerateGreeting(created);
        }
        if (mounted && !widget.onPaper) Navigator.pop(context, true);
      }
      return LetterSubmission.created;
    } catch (e) {
      final status = e is DioException ? e.response?.statusCode : null;
      final rejected = status == 400 || status == 403 || status == 422;
      if (rejected) _letterRequestId = null;
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.saveFail)),
        );
      }
      return rejected ? LetterSubmission.rejected : LetterSubmission.retry;
    }
  }

  /// 创建角色成功后一次性询问「是否生成问候语？」；点生成则调 LLM 写回 greeting_message。
  Future<void> _maybeGenerateGreeting(AICharacter created) async {
    final l10n = AppLocalizations.of(context)!;
    final want = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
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
    if (want != true || !mounted) return;
    try {
      await ApiClient().generateGreeting(created.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.generateGreetingDone)),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.generateGreetingFail)),
        );
      }
    }
  }

  String _voiceLabel(AppLocalizations l10n, String key) {
    switch (key) {
      case 'xiaoxiao': return l10n.voiceXiaoxiao;
      case 'xiaoyi': return l10n.voiceXiaoyi;
      case 'xiaobei': return l10n.voiceXiaobei;
      case 'xiaoni': return l10n.voiceXiaoni;
      case 'hiugaai': return l10n.voiceXiaojia;
      case 'hiumaan': return l10n.voiceXiaoman;
      case 'hsiaochen': return l10n.voiceXiaozhen;
      case 'yunxi': return l10n.voiceYunxi;
      case 'yunjian': return l10n.voiceYunjian;
      case 'yunyang': return l10n.voiceYunyang;
      case 'yunfeng': return l10n.voiceYunfeng;
      case 'wanlung': return l10n.voiceYunlong;
      default: return key;
    }
  }

  /// 音色候选（S3）：默认（跟随角色性别）+ 本地预设 + 服务端云端音色清单
  List<DropdownMenuItem<String>> _voiceItems(AppLocalizations l10n) {
    final items = <DropdownMenuItem<String>>[
      DropdownMenuItem(value: '', child: Text(l10n.voiceDefault)),
      ...kVoicePresets.map(
        (v) => DropdownMenuItem(value: v.key, child: Text(_voiceLabel(l10n, v.key))),
      ),
      ..._cloudVoices.map((v) => DropdownMenuItem(
            value: v['id'],
            child: Text(l10n.voiceCloudItem(
                (v['label']?.isEmpty ?? true) ? v['id']! : v['label']!)),
          )),
    ];
    // 已存值可能不在当前候选里（清单被服务端收窄 / 首次帧尚未拉到），补一项否则 Dropdown 抛断言
    if (_voice.isNotEmpty && items.every((i) => i.value != _voice)) {
      items.add(DropdownMenuItem(value: _voice, child: Text(_voiceLabel(l10n, _voice))));
    }
    return items;
  }

  String _genderLabel(AppLocalizations l10n, String g) {
    switch (g) {
      case '男': return l10n.genderMale;
      case '女': return l10n.genderFemale;
      case '其他': return l10n.genderOther;
      default: return g;
    }
  }

  String _nationalityName(BuildContext context, String code) {
    final names = characterNationalities[code]!;
    return Localizations.localeOf(context).languageCode == 'zh' ? names.zh : names.en;
  }

  Widget _nationalityFlag(String? code) {
    if (!characterNationalities.containsKey(code)) {
      return const Icon(Icons.outlined_flag, size: 20);
    }
    return CountryFlag.fromCountryCode(code!,
        theme: const ImageTheme(width: 24, height: 17));
  }

  Widget _nationalityButton(AppLocalizations l10n) {
    return Semantics(
      button: true,
      expanded: _nationalityOpen,
      label: l10n.characterNationality,
      value: characterNationalities.containsKey(_nationality)
          ? _nationalityName(context, _nationality!)
          : null,
      child: IconButton(
        key: const ValueKey('nationality-flag'),
        tooltip: l10n.characterNationality,
        onPressed: () => setState(() {
          _nationalityOpen = !_nationalityOpen;
          _nationalityQuery = '';
        }),
        icon: ExcludeSemantics(child: _nationalityFlag(_nationality)),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 36, height: 38),
      ),
    );
  }

  Widget _nationalityChoices(AppLocalizations l10n) {
    final query = _nationalityQuery.toLowerCase();
    final options = characterNationalities.keys
        .where((code) =>
            code.toLowerCase().contains(query) ||
            _nationalityName(context, code).toLowerCase().contains(query))
        .toList()
      ..sort((a, b) =>
          _nationalityName(context, a).compareTo(_nationalityName(context, b)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          onChanged: (value) => setState(() => _nationalityQuery = value.trim()),
          decoration: InputDecoration(
            hintText: l10n.searchPlaceholder,
            prefixIcon: const Icon(Icons.search, size: 18),
            isDense: true,
          ),
        ),
        SizedBox(
          height: 180,
          child: ListView.builder(
            primary: false,
            itemExtent: 44,
            itemCount: options.length,
            itemBuilder: (context, index) {
              final code = options[index];
              return InkWell(
                onTap: () {
                  FocusScope.of(context).unfocus();
                  setState(() {
                    _nationality = code;
                    _nationalityOpen = false;
                    _nationalityQuery = '';
                  });
                },
                child: Row(children: [
                  ExcludeSemantics(child: _nationalityFlag(code)),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_nationalityName(context, code))),
                  if (code == _nationality) const Icon(Icons.check, size: 18),
                ]),
              );
            },
          ),
        ),
      ],
    );
  }

  /// 头像和名字在上，性别与国籍在同一行。
  Widget _letterIdentity(AppLocalizations l10n, ColorScheme scheme) {
    Widget genderChoice(String value, Widget icon, String label) {
      final selected = _gender == value;
      return Semantics(
        button: true,
        selected: selected,
        label: label,
        child: GestureDetector(
          onTap: () => setState(() => _gender = value),
          child: Container(
            width: 32,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? scheme.primary.withValues(alpha: 0.18) : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              border: selected
                  ? Border.all(color: scheme.primary, width: 1.2)
                  : null,
            ),
            child: icon,
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: _uploadingAvatar ? null : _pickAvatar,
              child: Stack(children: [
                CircleAvatar(
                  radius: 26,
                  backgroundColor: scheme.secondaryContainer,
                  child: _avatarUrl != null && _avatarUrl!.isNotEmpty
                      ? ClipOval(
                          child: Image.network(
                            ApiClient().resolveUrl(_avatarUrl!),
                            width: 52,
                            height: 52,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) =>
                                Text(_nameCtrl.text.isNotEmpty ? _nameCtrl.text[0] : '?'),
                          ),
                        )
                      : Text(_nameCtrl.text.isNotEmpty ? _nameCtrl.text[0] : '?'),
                ),
                Positioned(
                  bottom: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
                    child: Icon(Icons.photo_camera, size: 13, color: scheme.onPrimary),
                  ),
                ),
              ]),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: EditField(
                onPaper: true,
                ctrl: _nameCtrl,
                key: _letterNameKey,
                label: l10n.name,
                validator: (v) => (v == null || v.trim().isEmpty) ? l10n.nameRequired : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(right: 5),
                child: Text(l10n.gender,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: IosCardColors.subtitle)),
              ),
            ),
            genderChoice('男', const Icon(Icons.male, size: 19), l10n.genderMale),
            genderChoice('女', const Icon(Icons.female, size: 19), l10n.genderFemale),
            genderChoice('其他', const _RainbowFlag(), l10n.characterGenderDiverse),
            const SizedBox(width: 6),
            _nationalityButton(l10n),
          ],
        ),
        if (_nationalityOpen) _nationalityChoices(l10n),
      ],
    );
  }

  /// 信纸背面：性格、模型、声音三组。
  List<Widget> _letterBackGroups(AppLocalizations l10n, {required bool onPaper}) => [
        editAuroraGroup(
          onPaper: onPaper,
          title: l10n.personalityGroup,
          children: [
            EditField(onPaper: true, ctrl: _personalityCtrl,
                label: l10n.personality, hint: l10n.personalityHint, maxLines: 3),
            Divider(height: 1, indent: 46, color: Theme.of(context).colorScheme.outlineVariant),
            EditField(onPaper: true, ctrl: _styleCtrl,
                label: l10n.chatStyle, hint: l10n.chatStyleHint, maxLines: 3),
            Divider(height: 1, indent: 46, color: Theme.of(context).colorScheme.outlineVariant),
            TalkativenessSection(
                value: _talkativeness,
                onChanged: (v) => setState(() { _talkativeness = v; _talkativenessSet = true; }),
                locked: _talkativenessLocked,
                onLockedChanged: (v) => setState(() => _talkativenessLocked = v)),
          ],
        ),
        editAuroraGroup(
          onPaper: onPaper,
          title: l10n.model,
          children: [
            EditDropdown(
              onPaper: true,
              label: l10n.llmConfigName,
              value: _llmConfigId == null
                  ? 'default'
                  : (_llmConfigs.any((c) => c['id'] == _llmConfigId) ? '$_llmConfigId' : 'default'),
              helper: l10n.llmConfigHint,
              items: [
                DropdownMenuItem(value: 'default', child: Text(l10n.modelDefaultBind)),
                ..._llmConfigs.map((c) => DropdownMenuItem(
                      value: '${c['id']}',
                      child: Text('${c['name']}${c['is_shared'] == true ? '（${l10n.sharedBadge}）' : ''}'),
                    )),
              ],
              onChanged: (v) => setState(() {
                _llmConfigId = v == null || v == 'default' ? null : int.tryParse(v);
              }),
            ),
          ],
        ),
        editAuroraGroup(
          onPaper: onPaper,
          title: l10n.voiceGroup,
          children: [
            EditDropdown(
              onPaper: true,
              label: l10n.voiceLabel,
              value: _voice,
              helper: l10n.voiceHelper,
              items: _voiceItems(l10n),
              onChanged: (v) => setState(() => _voice = v ?? ''),
            ),
            Divider(height: 1, indent: 46, color: Theme.of(context).colorScheme.outlineVariant),
            VoiceRateSlider(value: _voiceRate, onChanged: (v) => setState(() => _voiceRate = v)),
            Divider(height: 1, indent: 46, color: Theme.of(context).colorScheme.outlineVariant),
            VoicePitchSlider(value: _voicePitch, onChanged: (v) => setState(() => _voicePitch = v)),
            Divider(height: 1, indent: 46, color: Theme.of(context).colorScheme.outlineVariant),
            InkWell(
              onTap: _previewing ? null : _previewVoice,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(children: [
                  _previewing
                      ? const SizedBox(width: 20, height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.play_circle_outline,
                          size: 22, color: AppColors.accent),
                  const SizedBox(width: 12),
                  Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_previewing ? l10n.previewing : l10n.previewVoice,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                      const SizedBox(height: 2),
                      Text(l10n.previewHint,
                          style: TextStyle(fontSize: 11, color: IosCardColors.subtitle)),
                    ],
                  )),
                  const Icon(Icons.chevron_right, size: 18, color: AppColors.separator),
                ]),
              ),
            ),
          ],
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fields = <Widget>[
      if (widget.onPaper) ...[
        _letterIdentity(l10n, scheme),
        const SizedBox(height: 12),
      ],
      if (!widget.onPaper) ...[
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Center(
            child: GestureDetector(
              onTap: _uploadingAvatar ? null : _pickAvatar,
              child: Stack(children: [
                CircleAvatar(
                  radius: 44,
                  backgroundColor: scheme.secondaryContainer,
                  child: _avatarUrl != null && _avatarUrl!.isNotEmpty
                      ? ClipOval(
                          child: Image.network(
                            ApiClient().resolveUrl(_avatarUrl!),
                            width: 88,
                            height: 88,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Text(
                              _nameCtrl.text.isNotEmpty ? _nameCtrl.text[0] : '?',
                              style: const TextStyle(fontSize: 34),
                            ),
                          ),
                        )
                      : Text(
                          _nameCtrl.text.isNotEmpty ? _nameCtrl.text[0] : '?',
                          style: const TextStyle(fontSize: 34),
                        ),
                ),
                if (_uploadingAvatar)
                  const Positioned.fill(
                    child: Center(child: CircularProgressIndicator()),
                  ),
                Positioned(
                  bottom: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
                    child: Icon(Icons.photo_camera, size: 16, color: scheme.onPrimary),
                  ),
                ),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: Text(l10n.tapToPickAvatar,
              style: const TextStyle(color: IosCardColors.subtitle, fontSize: 12)),
        ),
        const SizedBox(height: 12),
      ],
      editAuroraGroup(
        onPaper: widget.onPaper,
        title: l10n.basicInfo,
        children: [
          if (!widget.onPaper) ...[
            EditField(onPaper: false, ctrl: _nameCtrl,
                label: l10n.name,
                validator: (v) => (v == null || v.isEmpty) ? l10n.nameRequired : null),
            Divider(height: 1, indent: 46, color: scheme.outlineVariant),
          ],
          EditField(onPaper: widget.onPaper, ctrl: _appearanceCtrl,
              label: l10n.appearance, hint: l10n.appearanceHint, maxLines: 2),
          Divider(height: 1, indent: 46, color: scheme.outlineVariant),
          Row(
            children: [
              Expanded(
                child: EditField(onPaper: widget.onPaper, ctrl: _heightCtrl,
                    label: l10n.heightCm, hint: '175', keyboard: TextInputType.number, compact: true),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: EditField(onPaper: widget.onPaper, ctrl: _weightCtrl,
                    label: l10n.weightKg, hint: '65', keyboard: TextInputType.number, compact: true),
              ),
            ],
          ),
          Divider(height: 1, indent: 46, color: scheme.outlineVariant),
          EditField(onPaper: widget.onPaper, ctrl: _birthdayCtrl,
              label: l10n.birthday, hint: l10n.birthdayHint, keyboard: TextInputType.datetime),
          Divider(height: 1, indent: 46, color: scheme.outlineVariant),
          if (!widget.onPaper) ...[
            EditDropdown(
              onPaper: false,
              label: l10n.gender,
              value: _gender.isNotEmpty ? _gender : null,
              items: ['男', '女', '其他']
                  .map((g) => DropdownMenuItem(value: g, child: Text(_genderLabel(l10n, g))))
                  .toList(),
              onChanged: (v) => setState(() => _gender = v ?? ''),
            ),
            Divider(height: 1, indent: 46, color: scheme.outlineVariant),
          ],
          EditField(onPaper: widget.onPaper, ctrl: _bioCtrl,
              label: l10n.backgroundInfo,
              hint: l10n.backgroundInfoHint, maxLines: 4),
          Divider(height: 1, indent: 46, color: scheme.outlineVariant),
          if (!widget.onPaper) ...[
            Row(
              children: [
                const SizedBox(width: 16),
                Text(l10n.characterNationality),
                const Spacer(),
                _nationalityButton(l10n),
                const SizedBox(width: 16),
              ],
            ),
            if (_nationalityOpen)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _nationalityChoices(l10n),
              ),
          ],
        ],
      ),
      if (!widget.onPaper) ..._letterBackGroups(l10n, onPaper: false),
      if (!widget.onPaper)
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
            ),
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : Text(l10n.save),
          ),
        ),
      ),
      const SizedBox(height: 8),
      if (isEditing && !widget.onPaper) ...[
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.only(left: 16, right: 16, bottom: 16),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.delete_outline, color: Colors.red),
              label: Text(l10n.deleteFriend, style: const TextStyle(color: Colors.red)),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Colors.red),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: () async {
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: Text(l10n.confirmDelete),
                    content: Text(l10n.deleteFriendConfirm(widget.character!.name)),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        style: TextButton.styleFrom(foregroundColor: Colors.red),
                        child: Text(l10n.delete),
                      ),
                    ],
                  ),
                );
                if (confirm == true) {
                  final api = ApiClient();
                  try {
                    await api.deleteCharacter(widget.character!.id);
                    if (context.mounted) Navigator.pop(context, true);
                  } catch (e) {
                    if (context.mounted) {
                      // 拦截类错误（如「请先解绑渠道」）的文案由后端 detail 给出：
                      // Dio 把 ApiException 挂在 DioException.error 上，取出即用，否则回退通用提示。
                      final apiErr = e is ApiException
                          ? e
                          : (e is DioException ? e.error : null);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(apiErr is ApiException
                            ? apiErr.message
                            : l10n.deleteFail)),
                      );
                    }
                  }
                }
              },
            ),
          ),
        ),
      ],
      const SizedBox(height: 24),
    ];
    if (widget.onPaper) {
      final ink = ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xff795030),
          onSurface: const Color(0xff3a2819),
          onSurfaceVariant: const Color(0xff604530),
        ),
      );
      return Theme(
        data: ink,
        child: Material(
          type: MaterialType.transparency,
          child: Form(
            key: _formKey,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                SingleChildScrollView(
                  key: PageStorageKey(widget.letterBack ?? _letterBack),
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: (widget.letterBack ?? _letterBack)
                      ? _letterBackGroups(l10n, onPaper: true)
                      : fields),
                ),
                // 右上虚线折角：点一下在纸的正反面之间切换。
                Positioned(
                  top: -2,
                  right: -2,
                  child: Semantics(
                    button: true,
                    label: l10n.back,
                    child: GestureDetector(
                      onTap: widget.onTurnLetter ??
                          () => setState(() => _letterBack = !_letterBack),
                      child: SizedBox(
                        width: 46,
                        height: 46,
                        child: CustomPaint(painter: const _FoldCornerPainter()),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        // Aurora P5 玻璃顶栏（保存入口已迁移到列表底部，见下方 FilledButton）
        backgroundColor: isDark
            ? Colors.black.withValues(alpha: 0.30)
            : Colors.white.withValues(alpha: 0.55),
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: Border(
          bottom: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: AppGlass.borderAlpha)
                : Colors.black.withValues(alpha: AppGlass.borderAlpha),
            width: 0.5,
          ),
        ),
        title: Text(isEditing ? l10n.editFriend : l10n.createFriend),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: fields,
        ),
      ),
    );
  }
}
/// 彩虹旗：性别“其他”的图形选项，避免塞不下文字。
class _RainbowFlag extends StatelessWidget {
  const _RainbowFlag();

  @override
  Widget build(BuildContext context) {
    const colors = [
      Color(0xffe40303),
      Color(0xffff8c00),
      Color(0xffffed00),
      Color(0xff008026),
      Color(0xff004dff),
      Color(0xff750787),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final c in colors)
          Container(width: 21, height: 2.5, color: c),
      ],
    );
  }
}

/// 信纸右上角的虚线折痕与折起的小三角。
class _FoldCornerPainter extends CustomPainter {
  const _FoldCornerPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final dash = Paint()
      ..color = const Color(0xff8a6b4a)
      ..strokeWidth = 1.2;
    for (var x = 10.0; x < size.width - 8; x += 8) {
      canvas.drawLine(Offset(x, 5), Offset(x + 4, 5), dash);
    }
    for (var y = 10.0; y < size.height - 8; y += 8) {
      canvas.drawLine(Offset(size.width - 5, y), Offset(size.width - 5, y + 4), dash);
    }
    final fold = Path()
      ..moveTo(size.width - 22, 5)
      ..lineTo(size.width - 5, 22)
      ..lineTo(size.width - 22, 22)
      ..close();
    canvas.drawPath(fold, Paint()..color = const Color(0x55d8c3a2));
    canvas.drawPath(fold, Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0xff8a6b4a)
      ..strokeWidth = 1);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}