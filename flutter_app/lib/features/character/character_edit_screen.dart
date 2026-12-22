import '../../l10n/catalog_strings.dart';
import 'dart:math';
import 'dart:math' as math;
import 'package:audioplayers/audioplayers.dart';
import 'package:dio/dio.dart';
import 'package:country_flags/country_flags.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../models/character.dart';
import '../../services/api_client.dart';
import '../../widgets/ios_card_group.dart';
import '../../features/character/edit_form_widgets.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import "package:ai_companion/theme/tokens.dart";

import '../chat/chat_letter_parts.dart' show LetterCorner;
import 'nationalities.dart';
import '../../widgets/scene_dialog.dart';
import 'package:ai_companion/widgets/display_size_image.dart';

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
  final bool? letterBack;
  final VoidCallback? onTurnLetter;
  final Widget Function(Widget paper, List<Widget> voiceControls)?
      layoutWithTape;

  /// 仅编辑好友的 3D 纸使用：把翻面弧度逐帧交给场景，让纸和文字一起翻。
  final void Function(double turn, bool toBack)? onPaperTurn;

  /// 编辑好友用：3D 场景按 rotation.y 翻面，文字改用 scaleX=|cos| 与之对齐；
  /// 交友页不传，保持原来的 rotateY 翻牌。
  final bool sceneFaceWidth;
  const CharacterEditScreen.letter({
    super.key,
    this.character,
    this.letterBack,
    this.onTurnLetter,
    this.layoutWithTape,
    this.onPaperTurn,
    this.sceneFaceWidth = false,
  });

  @override
  CharacterEditScreenState createState() => CharacterEditScreenState();
}

class CharacterEditScreenState extends State<CharacterEditScreen>
    with SingleTickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final _letterNameKey = GlobalKey();
  bool _packedLetter = false;
  bool _letterBack = false;
  late final AnimationController _paperFlip;
  bool _flipFromBack = false;
  bool _flipToBack = false;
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
    _paperFlip = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 450));
    final c = widget.character;
    _nameCtrl = TextEditingController(text: c?.name ?? '');
    _personalityCtrl = TextEditingController(text: c?.personality ?? '');
    _styleCtrl = TextEditingController(text: c?.chatStyle ?? '');
    _appearanceCtrl = TextEditingController(text: c?.appearance ?? '');
    _heightCtrl = TextEditingController(text: c?.height?.toString() ?? '');
    _weightCtrl = TextEditingController(text: c?.weight?.toString() ?? '');
    _birthdayCtrl = TextEditingController(text: c?.birthday ?? '');
    _bioCtrl = TextEditingController(text: c?.bio ?? '');
    _gender = switch (c?.gender) {
      'male' => '男',
      'female' => '女',
      'other' => '其他',
      final value => value ?? '',
    };
    _voice = c?.voice ?? '';
    _voiceRate = c?.voiceRate ?? 1.0;
    _voicePitch = c?.voicePitch ?? 0.0;
    final nationality = c?.nationality;
    _nationality =
        const {'TW', 'HK', 'MO'}.contains(nationality) ? 'CN' : nationality;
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
    _paperFlip.dispose();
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
      final up = await ApiClient()
          .uploadAvatar(await picked.readAsBytes(), picked.name);
      final url = up["url"] as String? ?? "";
      if (url.isEmpty) throw Exception("empty url");
      if (mounted) setState(() => _avatarUrl = url);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.avatarUploadFail)));
      }
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  bool packLetter() {
    if (isEditing || _saving || _uploadingAvatar) return false;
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
    if (!_packedLetter || _saving) {
      return LetterSubmission.retry;
    }
    final random = Random.secure();
    _letterRequestId ??= List.generate(5, (_) => random.nextInt(1 << 30))
        .map((part) => part.toRadixString(16).padLeft(8, '0'))
        .join();
    return _save();
  }

  Future<AICharacter?> saveLetterEdit() async {
    if (!isEditing || _saving || _uploadingAvatar) {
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
    if (_saving) {
      return LetterSubmission.rejected;
    }
    setState(() => _saving = true);

    final api = ApiClient();
    final data = {
      'name': _nameCtrl.text.trim(),
      'avatar_url': _avatarUrl,
      'personality': _personalityCtrl.text,
      'chat_style': _styleCtrl.text,
      'appearance': _appearanceCtrl.text,
      'height':
          _heightCtrl.text.isNotEmpty ? int.tryParse(_heightCtrl.text) : null,
      'weight':
          _weightCtrl.text.isNotEmpty ? int.tryParse(_weightCtrl.text) : null,
      'gender': _gender.isNotEmpty ? _gender : null,
      'birthday': _birthdayCtrl.text.trim().isNotEmpty
          ? _birthdayCtrl.text.trim()
          : null,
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
        _updatedCharacter =
            await api.updateCharacter(widget.character!.id, data);
      } else {
        created =
            await api.createCharacter(data, idempotencyKey: _letterRequestId);
      }
      if (mounted) {
        // 创建角色成功后：一次性询问「是否生成问候语？」（编辑已有角色不弹，保留字段）
        if (!isEditing && created != null) {
          await _maybeGenerateGreeting(created);
        }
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
    final want = await showSceneDialog<bool>(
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
      case 'xiaoxiao':
        return l10n.voiceXiaoxiao;
      case 'xiaoyi':
        return l10n.voiceXiaoyi;
      case 'xiaobei':
        return l10n.voiceXiaobei;
      case 'xiaoni':
        return l10n.voiceXiaoni;
      case 'hiugaai':
        return l10n.voiceXiaojia;
      case 'hiumaan':
        return l10n.voiceXiaoman;
      case 'hsiaochen':
        return l10n.voiceXiaozhen;
      case 'yunxi':
        return l10n.voiceYunxi;
      case 'yunjian':
        return l10n.voiceYunjian;
      case 'yunyang':
        return l10n.voiceYunyang;
      case 'yunfeng':
        return l10n.voiceYunfeng;
      case 'wanlung':
        return l10n.voiceYunlong;
      default:
        return key;
    }
  }

  /// 音色候选（S3）：默认（跟随角色性别）+ 本地预设 + 服务端云端音色清单
  List<DropdownMenuItem<String>> _voiceItems(AppLocalizations l10n) {
    final items = <DropdownMenuItem<String>>[
      DropdownMenuItem(value: '', child: Text(l10n.voiceDefault)),
      ...kVoicePresets.map(
        (v) => DropdownMenuItem(
            value: v.key, child: Text(_voiceLabel(l10n, v.key))),
      ),
      ..._cloudVoices.map((v) => DropdownMenuItem(
            value: v['id'],
            child: Text(l10n.voiceCloudItem(
                (v['label']?.isEmpty ?? true) ? v['id']! : v['label']!)),
          )),
    ];
    // 已存值可能不在当前候选里（清单被服务端收窄 / 首次帧尚未拉到），补一项否则 Dropdown 抛断言
    if (_voice.isNotEmpty && items.every((i) => i.value != _voice)) {
      items.add(DropdownMenuItem(
          value: _voice, child: Text(_voiceLabel(l10n, _voice))));
    }
    return items;
  }

  String _nationalityName(BuildContext context, String code) {
    final names = characterNationalities[code]!;
    final l = AppLocalizations.of(context)!;
    if (l is CatalogStrings) {
      final translated = l.messages['country.$code'];
      if (translated is String) return translated;
    }
    return l.localeName.startsWith('zh')
        ? names.zh
        : names.en;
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
          onChanged: (value) =>
              setState(() => _nationalityQuery = value.trim()),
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

  void _startPaperFlip() {
    if (_paperFlip.isAnimating) return;
    _flipFromBack = _letterBack;
    _flipToBack = !_letterBack;
    _paperFlip.forward(from: 0).then((_) {
      if (!mounted) return;
      setState(() => _letterBack = _flipToBack);
    });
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
              color: selected
                  ? scheme.primary.withValues(alpha: 0.18)
                  : Colors.transparent,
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
                          child: displayNetworkImage(
                            ApiClient().resolveUrl(_avatarUrl!),
                            context: context, displaySize: 52,
                            width: 52,
                            height: 52,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Text(
                                _nameCtrl.text.isNotEmpty
                                    ? _nameCtrl.text[0]
                                    : '?'),
                          ),
                        )
                      : Text(
                          _nameCtrl.text.isNotEmpty ? _nameCtrl.text[0] : '?'),
                ),
                Positioned(
                  bottom: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                        color: scheme.primary, shape: BoxShape.circle),
                    child: Icon(Icons.photo_camera,
                        size: 13, color: scheme.onPrimary),
                  ),
                ),
              ]),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: EditField(
                ctrl: _nameCtrl,
                key: _letterNameKey,
                label: l10n.name,
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? l10n.nameRequired : null,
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
                    style:
                        TextStyle(fontSize: 12, color: IosCardColors.subtitle)),
              ),
            ),
            genderChoice(
                '男', const Icon(Icons.male, size: 19), l10n.genderMale),
            genderChoice(
                '女', const Icon(Icons.female, size: 19), l10n.genderFemale),
            genderChoice(
                '其他', const _RainbowFlag(), l10n.characterGenderDiverse),
            const SizedBox(width: 6),
            _nationalityButton(l10n),
          ],
        ),
        if (_nationalityOpen) _nationalityChoices(l10n),
      ],
    );
  }

  /// 信纸背面保留性格与模型。独立编辑时也提供声音设置。
  List<Widget> _letterBackGroups(AppLocalizations l10n) => [
        editPaperGroup(
          title: l10n.personalityGroup,
          children: [
            EditField(
                ctrl: _personalityCtrl,
                label: l10n.personality,
                hint: l10n.personalityHint,
                maxLines: 3),
            EditField(
                ctrl: _styleCtrl,
                label: l10n.chatStyle,
                hint: l10n.chatStyleHint,
                maxLines: 3),
            TalkativenessSection(
                value: _talkativeness,
                onChanged: (v) => setState(() {
                      _talkativeness = v;
                      _talkativenessSet = true;
                    }),
                locked: _talkativenessLocked,
                onLockedChanged: (v) =>
                    setState(() => _talkativenessLocked = v)),
          ],
        ),
        editPaperGroup(
          title: l10n.model,
          children: [
            EditDropdown(
              label: l10n.llmConfigName,
              value: _llmConfigId == null
                  ? 'default'
                  : (_llmConfigs.any((c) => c['id'] == _llmConfigId)
                      ? '$_llmConfigId'
                      : 'default'),
              helper: l10n.llmConfigHint,
              items: [
                DropdownMenuItem(
                    value: 'default', child: Text(l10n.modelDefaultBind)),
                ..._llmConfigs.map((c) => DropdownMenuItem(
                      value: '${c['id']}',
                      child: Text(
                          '${c['name']}${c['is_shared'] == true ? '（${l10n.sharedBadge}）' : ''}'),
                    )),
              ],
              onChanged: (v) => setState(() {
                _llmConfigId =
                    v == null || v == 'default' ? null : int.tryParse(v);
              }),
            ),
          ],
        ),
        if (widget.layoutWithTape == null)
          editPaperGroup(
            title: l10n.voiceGroup,
            children: _voiceControls(l10n),
          ),
      ];

  List<Widget> _voiceControls(AppLocalizations l10n) => [
        EditDropdown(
          label: l10n.voiceLabel,
          value: _voice,
          helper: l10n.voiceHelper,
          items: _voiceItems(l10n),
          onChanged: (v) => setState(() => _voice = v ?? ''),
        ),
        VoiceRateSlider(
            value: _voiceRate,
            onChanged: (v) => setState(() => _voiceRate = v)),
        Divider(
            height: 1,
            indent: 46,
            color: Theme.of(context).colorScheme.outlineVariant),
        VoicePitchSlider(
            value: _voicePitch,
            onChanged: (v) => setState(() => _voicePitch = v)),
        Divider(
            height: 1,
            indent: 46,
            color: Theme.of(context).colorScheme.outlineVariant),
        InkWell(
          onTap: _previewing ? null : _previewVoice,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(children: [
              _previewing
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.play_circle_outline,
                      size: 22, color: AppColors.accent),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_previewing ? l10n.previewing : l10n.previewVoice,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w500)),
                  const SizedBox(height: 2),
                  Text(l10n.previewHint,
                      style: TextStyle(
                          fontSize: 11, color: IosCardColors.subtitle)),
                ],
              )),
              const Icon(Icons.chevron_right,
                  size: 18, color: AppColors.separator),
            ]),
          ),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final fields = [
      _letterIdentity(l10n, scheme),
      const SizedBox(height: 12),
      editPaperGroup(
        title: l10n.basicInfo,
        children: [
          EditField(
              ctrl: _appearanceCtrl,
              label: l10n.appearance,
              hint: l10n.appearanceHint,
              maxLines: 2),
          Row(
            children: [
              Expanded(
                child: EditField(
                    ctrl: _heightCtrl,
                    label: l10n.heightCm,
                    hint: '175',
                    keyboard: TextInputType.number),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: EditField(
                    ctrl: _weightCtrl,
                    label: l10n.weightKg,
                    hint: '65',
                    keyboard: TextInputType.number),
              ),
            ],
          ),
          EditField(
              ctrl: _birthdayCtrl,
              label: l10n.birthday,
              hint: l10n.birthdayHint,
              keyboard: TextInputType.datetime),
          EditField(
              ctrl: _bioCtrl,
              label: l10n.backgroundInfo,
              hint: l10n.backgroundInfoHint,
              maxLines: 4),
        ],
      ),
      const SizedBox(height: 24),
    ];
    final ink = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff795030),
        onSurface: const Color(0xff3a2819),
        onSurfaceVariant: const Color(0xff604530),
      ),
    );
    Widget scrollFor(bool back) => SingleChildScrollView(
          key: PageStorageKey(back),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: back ? _letterBackGroups(l10n) : fields),
        );
    final paper = Stack(
      clipBehavior: Clip.none,
      children: [
        AnimatedBuilder(
          animation: _paperFlip,
          builder: (context, _) {
            final turning = _paperFlip.isAnimating;
            final back = turning
                ? (_paperFlip.value < .5 ? _flipFromBack : _flipToBack)
                : (widget.letterBack ?? _letterBack);
            final angle = turning
                ? (math.pi *
                    (_paperFlip.value < .5
                        ? _paperFlip.value
                        : _paperFlip.value - 1))
                : 0.0;
            // 纸与文字共用同一翻面进度：文字做 π/2 翻牌，纸做 0→π 真翻面；
            // 交友页不传此回调，行为不变。
            widget.onPaperTurn?.call(
                turning
                    ? (math.pi *
                        (_flipFromBack
                            ? 1 - _paperFlip.value
                            : _paperFlip.value))
                    : ((widget.letterBack ?? _letterBack) ? math.pi : 0.0),
                // 目标背面态：动画结束 turning 变 false 而 _letterBack 尚未
                // setState 的那一帧，仍用目标态，避免 back 一帧内 π→0→π 闪烁。
                turning ? _flipToBack : (widget.letterBack ?? _letterBack));
            // 交友页：rotateY 翻牌（原样）。编辑好友：3D 场景按 rotation.y
            // 翻面，文字用 scaleX=|cos(flip)| 压缩，与 3D 的 faceWidth 同一数字。
            final flip = turning
                ? (math.pi *
                    (_flipFromBack ? 1 - _paperFlip.value : _paperFlip.value))
                : ((widget.letterBack ?? _letterBack) ? math.pi : 0.0);
            final tx = widget.sceneFaceWidth
                ? (Matrix4.identity()
                  ..scaleByDouble(
                      math.cos(flip).abs().clamp(0.0, 1.0), 1, 1, 1))
                : (Matrix4.identity()
                  ..setEntry(3, 2, 0.001)
                  ..rotateY(angle));
            return Transform(
              alignment: Alignment.center,
              transform: tx,
              child: scrollFor(back),
            );
          },
        ),
        // 右上虚线折角：点一下在纸的正反面之间切换。
        Positioned(
          top: -2,
          right: -2,
          child: LetterCorner(
            label: l10n.back,
            onTap: widget.onTurnLetter ?? _startPaperFlip,
          ),
        ),
      ],
    );
    final layout = widget.layoutWithTape;
    return Theme(
      data: ink,
      child: Material(
        type: MaterialType.transparency,
        child: Form(
          key: _formKey,
          child: layout == null ? paper : layout(paper, _voiceControls(l10n)),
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
        for (final c in colors) Container(width: 21, height: 2.5, color: c),
      ],
    );
  }
}
