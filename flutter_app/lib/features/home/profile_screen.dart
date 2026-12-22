import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../models/user_profile.dart';
import '../../providers/settings_provider.dart';
import '../../services/api_client.dart';
import '../../services/notification_service.dart';
import '../../widgets/empty_state.dart';
import '../diary/my_diary_screen.dart';
import '../diary/my_memos_screen.dart';
import 'identity_card_screen.dart';
import 'room_object_route.dart';
import 'shelf_workbook.dart';
import 'package:ai_companion/widgets/display_size_image.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, this.inRoom = false});

  final bool inRoom;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  UserProfile? _profile;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    if (!widget.inRoom) {
      NotificationService().setActiveScreen(ActiveScreen.other);
    }
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    final settings = context.read<SettingsProvider>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await ApiClient().dio.get('/api/v1/auth/profile');
      final profile =
          UserProfile.fromJson(response.data as Map<String, dynamic>);
      if (!mounted) return;
      final avatar = profile.avatarUrl ?? '';
      if (settings.avatarUrl != avatar) await settings.setAvatarUrl(avatar);
      if (mounted) setState(() => _profile = profile);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openEditor(Widget editor) async {
    final saved =
        await showRoomObject(context, paper: true, builder: (_) => editor);
    if (saved == true && mounted) await _loadProfile();
  }

  Future<void> _openPage(Widget page) => Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => page),
      );

  Future<void> _changeAvatar() async {
    if (await changeAvatarFromGallery(context) && mounted) await _loadProfile();
  }

  Future<void> _deleteAvatar() async {
    final l10n = AppLocalizations.of(context)!;
    final settings = context.read<SettingsProvider>();
    try {
      await ApiClient().updateProfile({'avatar_url': ''});
      await settings.setAvatarUrl('');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.avatarUpdated)),
      );
      await _loadProfile();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.avatarUpdateFailed)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final profile = _profile;
    return ShelfWorkbook(
      title: l10n.mine,
      showBack: !widget.inRoom || ModalRoute.of(context)?.canPop == true,
      ruledGroups: true,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : profile == null || _error != null
              ? Center(
                  child: EmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: l10n.loadFailed,
                    subtitle: l10n.profileLoadFail(_error.toString()),
                    action: OutlinedButton(
                      onPressed: _loadProfile,
                      child: Text(l10n.retry),
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _loadProfile,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 20),
                    children: [
                      _ProfilePhoto(
                        profile: profile,
                        onChange: _changeAvatar,
                        onDelete: _deleteAvatar,
                      ),
                      ListTile(
                        leading: const Icon(Icons.badge_outlined),
                        title: Text(l10n.profileEditInfo),
                        onTap: () => _openEditor(const IdentityCardScreen()),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.push_pin_outlined),
                        title: Text(l10n.profileBio),
                        subtitle: (profile.bio ?? '').isEmpty
                            ? null
                            : Text(profile.bio!,
                                maxLines: 2, overflow: TextOverflow.ellipsis),
                        onTap: () => _openEditor(const PersonalBioScreen()),
                      ),
                      const Divider(height: 24),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                        child: Text(
                          l10n.profileMySpace,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      ListTile(
                        leading: const Icon(Icons.menu_book_outlined),
                        title: Text(l10n.myDiary),
                        onTap: () => _openPage(const MyDiaryScreen()),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.sticky_note_2_outlined),
                        title: Text(l10n.profileMyMemos),
                        onTap: () => _openPage(const MyMemosScreen()),
                      ),
                    ],
                  ),
                ),
    );
  }
}

class _ProfilePhoto extends StatelessWidget {
  const _ProfilePhoto({
    required this.profile,
    required this.onChange,
    required this.onDelete,
  });

  final UserProfile profile;
  final VoidCallback onChange;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final url = profile.avatarUrl ?? '';
    final initial = Text(
        profile.nickname.isEmpty ? '?' : profile.nickname.characters.first);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 16),
      child: Row(
        children: [
          Transform.rotate(
            angle: -0.055,
            child: Container(
              width: 68,
              height: 76,
              padding: const EdgeInsets.fromLTRB(5, 5, 5, 12),
              decoration: const BoxDecoration(
                color: Color(0xfffbf0d7),
                boxShadow: [
                  BoxShadow(
                      color: Color(0x55452b17),
                      blurRadius: 3,
                      offset: Offset(1, 2)),
                ],
              ),
              child: ColoredBox(
                color: const Color(0xffe1c39b),
                child: url.isEmpty
                    ? Center(child: initial)
                    : displayNetworkImage(
                      ApiClient().resolveUrl(url),
                      context: context, displaySize: 58,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Center(child: initial),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(profile.nickname,
                    style: const TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w600)),
                Text(profile.username, style: const TextStyle(fontSize: 13)),
              ],
            ),
          ),
          IconButton(
            tooltip: l10n.avatarTitle,
            icon: const Icon(Icons.photo_camera_outlined),
            onPressed: () async {
              final change = await showPaperIndex<bool>(
                context,
                title: l10n.avatarTitle,
                entries: [
                  (value: true, label: l10n.avatarChange),
                  if (url.isNotEmpty)
                    (value: false, label: l10n.avatarDelete),
                ],
              );
              if (!context.mounted || change == null) return;
              if (change) {
                onChange();
              } else {
                onDelete();
              }
            },
          ),
        ],
      ),
    );
  }
}

Future<bool> changeAvatarFromGallery(BuildContext context) async {
  final l10n = AppLocalizations.of(context)!;
  final settings = context.read<SettingsProvider>();
  try {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1024,
      maxHeight: 1024,
      imageQuality: 85,
    );
    if (picked == null || !context.mounted) return false;
    final uploaded =
        await ApiClient().uploadAvatar(await picked.readAsBytes(), picked.name);
    final url = uploaded['url'] as String? ?? '';
    if (url.isEmpty) throw StateError('Avatar upload did not return a URL.');
    await ApiClient().updateProfile({'avatar_url': url});
    await settings.setAvatarUrl(url);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.avatarUpdated)));
    }
    return true;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.avatarUpdateFailed)));
    }
    return false;
  }
}
