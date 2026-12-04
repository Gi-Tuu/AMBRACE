// F7-c-4a（2026-08-31）自 features/phone/phone_app_screens.dart 拆分迁入；逻辑逐字节保持。
import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:image_picker/image_picker.dart';
import '../../services/api_client.dart';
import '../../widgets/empty_state.dart';
import '../../services/api/phone_desktop_api.dart';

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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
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
    Navigator.of(context, rootNavigator: true)
        .push(
      MaterialPageRoute(
        builder: (_) => _PhotoPreviewPage(
          photos: List.of(photos),
          initialIndex: index,
          isAiTab: isAiTab,
          onSave: _savePhoto,
          onDelete: (url) => _deletePhoto(url, isAiTab),
        ),
      ),
    )
        .then((_) {
      if (mounted) _load(); // 返回时刷新（可能已删除/保存）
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
                  child: Image.network(
                    url,
                    fit: BoxFit.cover,
                    cacheWidth: cacheWidth,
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

/// 全屏预览：黑底左右滑动 + 缩放，底部 保存/删除 操作栏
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
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          PageView.builder(
            controller: _pageCtrl,
            itemCount: count,
            onPageChanged: (v) => setState(() => _index = v),
            itemBuilder: (_, i) => InteractiveViewer(
              minScale: 1,
              maxScale: 4,
              child: Center(
                child: Image.network(
                  ApiClient().resolveUrl(widget.photos[i]),
                  fit: BoxFit.contain,
                  // 一次只显示一张，给「两屏宽」解码余量（放大 2 倍不糊），
                  // 仍远小于原图整张进纹理的开销
                  cacheWidth: (MediaQuery.sizeOf(context).width *
                          MediaQuery.devicePixelRatioOf(context) *
                          2)
                      .round(),
                  errorBuilder: (_, __, ___) => const Icon(Icons.broken_image,
                      color: Colors.white54, size: 56),
                ),
              ),
            ),
          ),
          // 顶部：关闭 + 页码
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Container(
              padding: EdgeInsets.only(
                  top: MediaQuery.of(context).padding.top + 8, bottom: 12),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black54, Colors.transparent],
                ),
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon:
                        const Icon(Icons.close, color: Colors.white, size: 26),
                  ),
                  const Spacer(),
                  Text(
                    '${_index + 1} / $count',
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                  ),
                  const SizedBox(width: 16),
                ],
              ),
            ),
          ),
          // 底部操作栏：保存（仅 AI 生成）/ 删除
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 32, 16, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (widget.isAiTab) ...[
                      _PreviewAction(
                        icon: Icons.download_rounded,
                        label: l10n.save,
                        onTap: () => widget.onSave(widget.photos[_index]),
                      ),
                      const SizedBox(width: 40),
                    ],
                    _PreviewAction(
                      icon: Icons.delete_outline_rounded,
                      label: l10n.delete,
                      onTap: _delete,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _PreviewAction(
      {required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(22),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 18),
            const SizedBox(width: 6),
            Text(label,
                style: const TextStyle(color: Colors.white, fontSize: 13)),
          ],
        ),
      ),
    );
  }
}

// ── 应用市场：误删的应用可恢复 ──
