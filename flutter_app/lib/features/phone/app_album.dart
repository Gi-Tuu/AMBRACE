import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:image_picker/image_picker.dart';
import '../../services/api_client.dart';
import '../../widgets/display_size_image.dart';
import '../../widgets/empty_state.dart';
import '../../services/api/phone_desktop_api.dart';
import '../../widgets/scene_dialog.dart';

/// Account uploads and generated photos, also presented on the shelf album.
class AlbumScreen extends StatefulWidget {
  const AlbumScreen({super.key, this.characterId, this.onPaper = false});

  final int? characterId;
  final bool onPaper;
  @override
  State<AlbumScreen> createState() => _AlbumScreenState();
}

class _AlbumScreenState extends State<AlbumScreen> {
  List<String> _aiPhotos = [];
  List<String> _allPhotos = [];
  List<String> _userPhotos = [];
  bool _loading = true;
  bool _failed = false;
  bool _roleUnavailable = false;
  int _tab = 0;
  bool get _isAiTab => _tab != 1;
  int _loadVersion = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final version = ++_loadVersion;
    try {
      final data =
          await ApiClient().getPhonePhotos(characterId: widget.characterId);
      if (!mounted || version != _loadVersion) return;
      final rolePhotos = data['character_ai_photos'] as List?;
      setState(() {
        _allPhotos = (data['ai_photos'] as List? ?? []).cast<String>();
        _aiPhotos = widget.characterId == null
            ? _allPhotos
            : (rolePhotos ?? []).cast<String>();
        _userPhotos = (data['user_photos'] as List? ?? []).cast<String>();
        _roleUnavailable = widget.characterId != null && rolePhotos == null;
        _failed = _loading = false;
      });
    } catch (_) {
      if (!mounted || version != _loadVersion) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  Future<void> _upload() async {
    final picked = await ImagePicker()
        .pickImage(source: ImageSource.gallery, maxWidth: 1920);
    if (picked == null || !mounted) return;
    try {
      await ApiClient().uploadPhonePhoto(picked.path);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(AppLocalizations.of(context)!.uploadedToAlbum)));
        _load();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(AppLocalizations.of(context)!.uploadFail)));
      }
    }
  }

  String _fileName(String url) => url.split('/').last;

  Future<bool> _deletePhoto(String url, bool isAiTab) async {
    final source = isAiTab ? 'ai' : 'user';
    final confirmed = await showSceneDialog<bool>(
      context: context,
      builder: (ctx) => SceneDialog(
        title: Text(AppLocalizations.of(ctx)!.deletePhoto),
        content: Text(AppLocalizations.of(ctx)!.deletePhotoConfirm),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(AppLocalizations.of(ctx)!.cancel)),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(AppLocalizations.of(ctx)!.delete,
                style: const TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return false;
    try {
      await ApiClient().deletePhonePhoto(source, _fileName(url));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(AppLocalizations.of(context)!.deleted)));
        _load();
      }
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(AppLocalizations.of(context)!.deleteFail)));
      }
      return false;
    }
  }

  Future<void> _savePhoto(String url) async {
    try {
      await ApiClient().savePhonePhoto(_fileName(url));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(AppLocalizations.of(context)!.savedToAlbum)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(AppLocalizations.of(context)!.saveFail)));
      }
    }
  }

  void _openPreview(List<String> photos, int index) {
    final isAiTab = _isAiTab;
    showSceneSheet<void>(
      context: context,
      builder: (_) => _PhotoPreviewPage(
        photos: List.of(photos),
        initialIndex: index,
        isAiTab: isAiTab,
        onSave: _savePhoto,
        onDelete: (url) => _deletePhoto(url, isAiTab),
      ),
    ).then((_) {
      if (mounted) _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final photos =
        switch (_tab) { 1 => _userPhotos, 2 => _allPhotos, _ => _aiPhotos };
    final tabs = [
      Tab(text: l10n.aiGenerated),
      Tab(text: l10n.myUploads),
      if (widget.characterId != null) Tab(text: l10n.albumAllImages),
    ];
    final tabBar = TabBar(
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      labelPadding: const EdgeInsets.symmetric(horizontal: 9),
      onTap: (i) => setState(() => _tab = i),
      tabs: tabs,
    );
    final upload = IconButton(
      onPressed: _upload,
      icon: const Icon(Icons.add_photo_alternate_outlined),
      tooltip: l10n.upload,
    );
    final Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_failed || (_tab == 0 && _roleUnavailable)) {
      body = Center(
          child: TextButton(
        onPressed: () {
          setState(() => _loading = true);
          _load();
        },
        child: Text('${l10n.loadFailed} · ${l10n.retry}'),
      ));
    } else if (photos.isEmpty) {
      body = _EmptyAlbum(isAiTab: _isAiTab);
    } else {
      body = LayoutBuilder(builder: (context, constraints) {
        final columns = constraints.maxWidth < 230 ? 2 : 3;
        final cacheWidth = ((constraints.maxWidth - 20 - 8 * (columns - 1)) /
                columns *
                MediaQuery.devicePixelRatioOf(context))
            .round()
            .clamp(1, 4096);
        return GridView.builder(
          key: ValueKey(_tab),
          padding: const EdgeInsets.all(10),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
          ),
          itemCount: photos.length,
          itemBuilder: (_, i) => _TapedPhoto(
            url: ApiClient().resolveUrl(photos[i]),
            cacheWidth: cacheWidth,
            radius: widget.onPaper ? 3 : 12,
            onTap: () => _openPreview(photos, i),
          ),
        );
      });
    }
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: widget.onPaper
            ? null
            : AppBar(
                title: Text(l10n.albumTitle),
                actions: [upload],
                bottom: tabBar),
        body: widget.onPaper
            ? Column(children: [
                Row(children: [Expanded(child: tabBar), upload]),
                Expanded(child: body),
              ])
            : body,
      ),
    );
  }
}

/// 相册缩略图按实物照片处理：轻投影＋上沿胶带，胶带不吃点击。
class _TapedPhoto extends StatelessWidget {
  const _TapedPhoto({
    required this.url,
    required this.cacheWidth,
    required this.radius,
    required this.onTap,
  });

  final String url;
  final int cacheWidth;
  final double radius;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 3,
          right: 3,
          top: 5,
          bottom: 3,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x4a2d1c0c),
                      blurRadius: 7,
                      offset: Offset(0, 3),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(radius),
                  child: Image(
                    image: DisplaySizeImage(
                      NetworkImage(url),
                      width: cacheWidth,
                      height: cacheWidth,
                    ),
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) =>
                        const Icon(Icons.broken_image_outlined),
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Center(
              child: Transform.rotate(
                angle: -0.06,
                child: Container(
                  width: 38,
                  height: 13,
                  decoration: BoxDecoration(
                    color: const Color(0xb9d9cdb0),
                    borderRadius: BorderRadius.circular(2),
                    border: Border.all(
                      color: const Color(0x2f8b7550),
                      width: 0.5,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _EmptyAlbum extends StatelessWidget {
  final bool isAiTab;
  const _EmptyAlbum({required this.isAiTab});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    // Aurora P3：EmptyState 统一渲染
    return EmptyState(
      icon: Icons.photo_library_outlined,
      title: isAiTab ? l10n.noAiImages : l10n.noUploadsHint,
    );
  }
}

/// 相纸预览保留左右滑动、缩放、保存和删除。
class _PhotoPreviewPage extends StatefulWidget {
  final List<String> photos;
  final int initialIndex;
  final bool isAiTab;
  final Future<void> Function(String url) onSave;
  final Future<bool> Function(String url) onDelete;

  const _PhotoPreviewPage({
    required this.photos,
    required this.initialIndex,
    required this.isAiTab,
    required this.onSave,
    required this.onDelete,
  });

  @override
  State<_PhotoPreviewPage> createState() => _PhotoPreviewPageState();
}

class _PhotoPreviewPageState extends State<_PhotoPreviewPage> {
  late final PageController _pageCtrl =
      PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;

  Future<void> _delete() async {
    final url = widget.photos[_index];
    if (!await widget.onDelete(url) || !mounted) return;
    if (widget.photos.length <= 1) {
      Navigator.of(context).pop();
      return;
    }
    widget.photos.remove(url);
    setState(() {
      if (_index >= widget.photos.length) _index = widget.photos.length - 1;
    });
    if (_pageCtrl.hasClients) _pageCtrl.jumpToPage(_index);
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final count = widget.photos.length;
    final theme = Theme.of(context);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .62,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                IconButton(
                  tooltip: l10n.close,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
                const Spacer(),
                Text('${_index + 1} / $count',
                    style: theme.textTheme.labelMedium),
                const SizedBox(width: 8),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: PageView.builder(
                controller: _pageCtrl,
                itemCount: count,
                onPageChanged: (v) => setState(() => _index = v),
                itemBuilder: (_, i) => InteractiveViewer(
                  minScale: 1,
                  maxScale: 4,
                  child: Center(
                    child: displayNetworkImage(
                      ApiClient().resolveUrl(widget.photos[i]),
                      context: context,
                      // 一次只显示一张，保留两屏解码余量，同时给横竖图设共同上限。
                      displayWidth: MediaQuery.sizeOf(context).width * 2,
                      displayHeight: MediaQuery.sizeOf(context).height * 2,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => Icon(Icons.broken_image,
                          color: theme.colorScheme.outline, size: 56),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: Wrap(
              spacing: 12,
              alignment: WrapAlignment.center,
              children: [
                if (widget.isAiTab)
                  TextButton.icon(
                    icon: const Icon(Icons.download_outlined),
                    label: Text(l10n.save),
                    onPressed: () => widget.onSave(widget.photos[_index]),
                  ),
                TextButton.icon(
                  icon: const Icon(Icons.delete_outline),
                  label: Text(l10n.delete),
                  onPressed: _delete,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── 应用市场：误删的应用可恢复 ──
