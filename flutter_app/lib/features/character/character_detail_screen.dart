import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:image_picker/image_picker.dart';

import '../../models/character.dart';
import '../../services/api_client.dart';
import '../../widgets/paper_stickers.dart';
import '../../widgets/avatar_crop_screen.dart';
import '../../features/chat/archive_screen.dart';
import '../chat/chat_letter_parts.dart';
import 'agent_mind_screen.dart';
import 'character_settings_screen.dart';
import '../diary/diary_screen.dart';
import '../home/letter_cassette_controls.dart';
import '../home/room_object_route.dart';
import '../home/shelf_workbook.dart';
import '../../widgets/book_paper.dart';
import 'friend_letter_actions.dart';
import '../memory/memory_book_screen.dart';
import '../../features/life/life_home_screen.dart';
import '../memory/timeline_screen.dart';
import '../state/visual_state_screen.dart';
import '../../features/weave/weave_library_screen.dart';
import 'package:ai_companion/widgets/display_size_image.dart';

/// The same profile sheet opens from a letter and from the chat avatar.
class CharacterDetailScreen extends StatefulWidget {
  final AICharacter character;
  final int sessionId;
  final VoidCallback? onTurnLetterFront;

  /// 信纸上纸签对应的角色资料入口。
  final void Function(String key)? onMemoryEntry;
  final VoidCallback? onOpenMemoryBook;
  final VoidCallback? onLetterDeleted;
  final LetterCassetteScene? editCassetteScene;

  /// 编辑好友 3D 纸的场景桥接与纸面矩形，来自房间（无场景时为 null 走降级）。
  final EditPaperScene? editPaperScene;
  final ValueListenable<Rect?>? editPaperRect;
  final Future<String?> Function(Offset)? letterToolAt;
  final bool useSceneLetterProps;
  final ValueChanged<AICharacter>? onProfileChanged;

  const CharacterDetailScreen({
    super.key,
    required this.character,
    required this.sessionId,
    this.onTurnLetterFront,
    this.onMemoryEntry,
    this.onOpenMemoryBook,
    this.onLetterDeleted,
    this.editCassetteScene,
    this.editPaperScene,
    this.editPaperRect,
    this.letterToolAt,
    this.useSceneLetterProps = false,
    this.onProfileChanged,
  });

  @override
  State<CharacterDetailScreen> createState() => _CharacterDetailScreenState();
}

class _CharacterDetailScreenState extends State<CharacterDetailScreen> {
  final _api = ApiClient();
  AICharacter? _updatedProfile;
  AICharacter get _profile => _updatedProfile ?? widget.character;
  bool get _insideLetter => widget.onTurnLetterFront != null;
  bool _uploadingAvatar = false;
  late final _appearance =
      TextEditingController(text: widget.character.appearance);
  bool _savingAppearance = false;
  bool _appearanceChanged = false;
  late String _savedAppearance = widget.character.appearance?.trim() ?? '';

  @override
  void dispose() {
    _appearance.dispose();
    super.dispose();
  }

  Future<void> _changeAvatar() async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1920,
        imageQuality: 90,
      );
      if (picked == null || !mounted) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      final cropped = await showRoomObject(
        context,
        paper: true,
        builder: (_) => AvatarCropScreen(imageBytes: bytes),
      );
      if (cropped is! Uint8List || !mounted) return;
      setState(() => _uploadingAvatar = true);
      final upload = await _api.uploadAvatar(cropped, 'avatar.png');
      final url = upload['url'] as String? ?? '';
      if (url.isEmpty) throw StateError('Avatar upload did not return a URL.');
      final updated =
          await _api.updateCharacter(_profile.id, {'avatar_url': url});
      widget.onProfileChanged?.call(updated);
      if (!mounted) return;
      setState(() => _updatedProfile = updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.avatarUpdated)),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.avatarUpdateFailed)),
        );
      }
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  void _showSheet(Widget page) {
    showRoomObject(context, paper: true, handset: true, builder: (_) => page);
  }

  void _openProfileNotes() {
    final l10n = AppLocalizations.of(context)!;
    final character = _profile;
    final facts = [
      (l10n.gender, _gender(l10n, character.gender)),
      (l10n.birthday, character.birthday),
      (l10n.height, character.height == null ? null : '${character.height} cm'),
      (l10n.weight, character.weight == null ? null : '${character.weight} kg'),
    ];
    final tags = (character.personality ?? '')
        .split(RegExp(r'[、，,;/；\s]+'))
        .where((tag) => tag.isNotEmpty)
        .take(6);
    Widget section(String title, String empty, List<(String, String?)> fields) {
      final lines = [
        for (final (label, value) in fields)
          if (value != null && value.isNotEmpty)
            label.isEmpty ? value : '$label${l10n.sepColon}$value',
      ];
      return BookPaperSection(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(lines.isEmpty ? empty : lines.join('\n')),
          ],
        ),
      );
    }

    _showSheet(ShelfWorkbook(
      title: character.name,
      showBack: false,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
        children: [
          section(
              l10n.personality, l10n.noTags, [('', tags.join(l10n.sepList))]),
          section(l10n.basic, l10n.noBasicInfo, facts),
          section(l10n.portraitGroup, l10n.noAppearanceDesc, [
            (l10n.personality, character.personality),
            (l10n.appearance, character.appearance),
            (l10n.chatStyle, character.chatStyle),
          ]),
          section(l10n.selfStatement, l10n.noSelfStatement, [
            (l10n.backgroundInfo, character.bio),
            (l10n.selfStatement, character.selfStatement),
          ]),
        ],
      ),
    ));
  }

  String? _gender(AppLocalizations l10n, String? value) => switch (value) {
        '男' || 'male' => l10n.genderMale,
        '女' || 'female' => l10n.genderFemale,
        '其他' || 'other' => l10n.genderOther,
        _ => value,
      };

  void _openSettings() {
    if (_insideLetter) {
      widget.onMemoryEntry?.call('settings');
      return;
    }
    _showSheet(CharacterSettingsScreen(
      characterId: _profile.id,
      characterName: _profile.name,
      inHandset: true,
    ));
  }

  void _showMemoryBook() {
    if (_insideLetter) {
      widget.onOpenMemoryBook?.call();
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    _showSheet(ShelfWorkbook(
      title: l10n.memoryBook,
      showBack: false,
      ruledGroups: true,
      body: MemoryBookScreen(
          characterId: _profile.id,
          characterName: _profile.name,
          inHandset: true),
    ));
  }

  List<Widget> _profileEntries(AppLocalizations l10n) {
    final character = _profile;
    final entries = [
      (
        Icons.book_outlined,
        l10n.diary,
        ShelfWorkbook(
          title: l10n.diaryTitle(character.name),
          showBack: false,
          ruledGroups: true,
          body: DiaryScreen(
              characterId: character.id,
              characterName: character.name,
              onPaper: true),
        )
      ),
      (
        Icons.donut_large,
        l10n.status,
        VisualStateScreen(
            characterId: character.id,
            characterName: character.name,
            inHandset: true)
      ),
      (
        Icons.psychology_outlined,
        l10n.agentMind,
        AgentMindScreen(
            characterId: character.id,
            characterName: character.name,
            inHandset: true)
      ),
      (
        Icons.emoji_nature_outlined,
        l10n.aiLife,
        LifeHomeScreen(
            characterId: character.id,
            characterName: character.name,
            inHandset: true)
      ),
      (
        Icons.hub_outlined,
        l10n.weaveLibraryTitle,
        WeaveLibraryScreen(initialCharacterId: character.id, inHandset: true)
      ),
      (
        Icons.timeline_outlined,
        l10n.timeline,
        ShelfWorkbook(
          title: l10n.timeline,
          showBack: false,
          ruledGroups: true,
          body: TimelineScreen(
              characterId: character.id,
              characterName: character.name,
              inHandset: true),
        )
      ),
      (
        Icons.inventory_2_outlined,
        l10n.chatArchive,
        ArchiveScreen(
            characterName: character.name,
            sessionId: widget.sessionId,
            inHandset: true)
      ),
    ];
    return [
      for (final (icon, label, page) in entries)
        BookPaperSection(
          padding: EdgeInsets.zero,
          child: ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 3),
            leading: Icon(icon),
            title: Text(label),
            subtitle: label == l10n.status &&
                    (character.currentStatus?.isNotEmpty ?? false)
                ? Text(character.currentStatus!)
                : null,
            onTap: () => _showSheet(page),
          ),
        ),
    ];
  }

  // ── 头像 Widget ──

  Widget _buildAvatarImage(double size) {
    final char = _profile;
    final avatar = char.avatarUrl;
    if (avatar != null && avatar.isNotEmpty) {
      return displayNetworkImage(
        _api.resolveUrl(avatar),
        context: context, displaySize: size,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Container(
          color: Theme.of(context).colorScheme.secondaryContainer,
          child: Center(
            child: Text(
              char.name.isNotEmpty ? char.name[0] : '?',
              style: TextStyle(fontSize: size * 0.4),
            ),
          ),
        ),
      );
    }
    return Container(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Center(
        child: Text(
          char.name.isNotEmpty ? char.name[0] : '?',
          style: TextStyle(fontSize: size * 0.4),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final paper = _letterPaper(l10n);
    return Opacity(
      opacity: _editingPaper ? 0 : 1,
      child: _insideLetter
          ? paper
          : DecoratedBox(
              decoration: const BoxDecoration(
                color: ShelfWorkbook.paperColor,
                boxShadow: [
                  BoxShadow(color: Color(0x55392113), blurRadius: 12)
                ],
              ),
              child: paper,
            ),
    );
  }

  Future<void> _saveAppearance() async {
    final l10n = AppLocalizations.of(context)!;
    final text = _appearance.text.trim();
    setState(() => _savingAppearance = true);
    try {
      final updated = await _api.updateCharacter(widget.character.id, {
        'appearance': text,
      });
      widget.onProfileChanged?.call(updated);
      if (!mounted) return;
      _appearance.text = updated.appearance ?? '';
      _savedAppearance = _appearance.text.trim();
      setState(() {
        _updatedProfile = updated;
        _appearanceChanged = false;
      });
      FocusScope.of(context).unfocus();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.saveFailed)));
      }
    } finally {
      if (mounted) setState(() => _savingAppearance = false);
    }
  }

  bool _editingPaper = false;

  Future<void> _editLetter() async {
    setState(() => _editingPaper = true);
    AICharacter? profile;
    try {
      profile = await openFriendPaperEdit(
        context,
        _profile,
        cassetteScene: widget.editCassetteScene,
        paperScene: widget.editPaperScene,
        paperRect: widget.editPaperRect,
      );
    } finally {
      if (mounted) setState(() => _editingPaper = false);
    }
    if (!mounted || profile == null) return;
    final saved = profile;
    _appearance.text = saved.appearance ?? '';
    _savedAppearance = _appearance.text.trim();
    setState(() {
      _updatedProfile = saved;
      _appearanceChanged = false;
    });
    widget.onProfileChanged?.call(saved);
  }

  Future<void> _cutLetter() async {
    final character = widget.character;
    final deleted = await openFriendPaperCut(
      context,
      name: character.name,
      onDelete: () => _api.deleteCharacter(character.id),
    );
    if (mounted && deleted) widget.onLetterDeleted?.call();
  }

  Widget _letterPaper(AppLocalizations l10n) {
    const ink = Color(0xff402b1d);
    const fadedInk = Color(0xff604837);
    const handwriting = TextStyle(
      color: ink,
      fontFamily: 'Georgia',
      fontFamilyFallback: ['serif'],
      fontSize: 16,
      height: 1.75,
    );

    // 2026-12-08 用户改口：贴纸上不要文字，只留图形贴纸（书本／齿轮），
    // 功能名放长按提示里，视觉上像从手账上剪下来贴的。
    Widget sticker(
      PaperStickerShape shape,
      String label,
      VoidCallback? action,
      Color paper,
    ) {
      return Tooltip(
        message: label,
        child: PaperSticker(
          shape: shape,
          size: 42,
          angle: -0.06,
          tint: paper,
          onTap: action,
          semanticLabel: label,
        ),
      );
    }

    final char = _profile;
    final gender = _gender(l10n, char.gender);
    final details = [
      if (gender != null && gender.isNotEmpty) gender,
      if (char.birthday case final birthday? when birthday.trim().isNotEmpty)
        birthday,
      if (char.height case final height?) '$height cm',
      if (char.weight case final weight?) '$weight kg',
    ];

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: LayoutBuilder(
        builder: (context, bounds) {
          final propWidth = math.min(108.0, bounds.maxWidth * .42);
          final propHeight = math.min(94.0, bounds.maxWidth * .37);
          return Stack(
            children: [
              Positioned.fill(
                child: SafeArea(
                  minimum: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                  child: ListView(
                    clipBehavior: Clip.none,
                    padding: EdgeInsets.only(bottom: propHeight + 10),
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          LetterPortrait(
                            photo: SizedBox.square(
                              dimension: 61,
                              child: _buildAvatarImage(61),
                            ),
                            idSticker: '#${char.id}',
                            onTap: _uploadingAvatar ? null : _changeAvatar,
                            onLongPress: _openProfileNotes,
                          ),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(
                                top: 14,
                                right: 25,
                              ),
                              child: Wrap(
                                spacing: 9,
                                runSpacing: 2,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    char.name,
                                    style: handwriting.copyWith(
                                      fontSize: 24,
                                      height: 1.1,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  for (final item in details)
                                    Text(
                                      item,
                                      style: handwriting.copyWith(
                                        fontSize: 16,
                                        height: 1.15,
                                        color: fadedInk,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Divider(height: 1, color: Color(0x66795135)),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (!_insideLetter || widget.onOpenMemoryBook != null)
                            sticker(
                              PaperStickerShape.book,
                              l10n.memoryBook,
                              _showMemoryBook,
                              const Color(0xffcbd5ba),
                            ),
                          if (!_insideLetter || widget.onMemoryEntry != null)
                            sticker(
                              PaperStickerShape.gear,
                              l10n.charSettings,
                              _openSettings,
                              const Color(0xffead8b4),
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        l10n.appearance,
                        style: handwriting.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      CustomPaint(
                        painter: const _LetterRules(),
                        child: TextField(
                          controller: _appearance,
                          readOnly: _savingAppearance,
                          minLines: 3,
                          maxLines: 6,
                          style: handwriting,
                          cursorColor: fadedInk,
                          onChanged: (_) {
                            final changed =
                                _appearance.text.trim() != _savedAppearance;
                            if (_appearanceChanged != changed) {
                              setState(() => _appearanceChanged = changed);
                            }
                          },
                          decoration: InputDecoration(
                            hintText: l10n.appearanceHint,
                            hintStyle: handwriting.copyWith(
                              color: fadedInk,
                              fontSize: 14,
                            ),
                            border: InputBorder.none,
                            filled: false,
                            contentPadding: EdgeInsets.zero,
                            isDense: true,
                          ),
                        ),
                      ),
                      if (_appearanceChanged || _savingAppearance)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed:
                                _savingAppearance ? null : _saveAppearance,
                            child: _savingAppearance
                                ? const SizedBox.square(
                                    dimension: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text(l10n.save),
                          ),
                        ),
                      if (!_insideLetter) ...[
                        const SizedBox(height: 12),
                        ..._profileEntries(l10n),
                      ],
                    ],
                  ),
                ),
              ),
              if (widget.onLetterDeleted != null)
                Positioned(
                  left: 16,
                  bottom: 4,
                  width: propWidth,
                  height: propHeight,
                  child: FriendPaperProp(
                    label: l10n.deleteFriend,
                    onTap: _cutLetter,
                    modelAt: widget.useSceneLetterProps ? widget.letterToolAt : null,
                    crane: false,
                    drawFallback: !widget.useSceneLetterProps,
                  ),
                ),
              Positioned(
                right: 16,
                bottom: 4,
                width: propWidth,
                height: propHeight,
                child: FriendPaperProp(
                  label: l10n.editFriend,
                  onTap: _editLetter,
                  modelAt: widget.useSceneLetterProps ? widget.letterToolAt : null,
                  crane: true,
                  drawFallback: !widget.useSceneLetterProps,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _LetterRules extends CustomPainter {
  const _LetterRules();

  @override
  void paint(Canvas canvas, Size size) {
    final rule = Paint()
      ..color = const Color(0x52795135)
      ..strokeWidth = .8;
    for (double y = 26; y < size.height; y += 28) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), rule);
    }
  }

  @override
  bool shouldRepaint(_LetterRules oldDelegate) => false;
}
