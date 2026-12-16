import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

import '../../widgets/book_paper.dart';
import '../character/world_settings_screen.dart';
import '../diary/diary_screen.dart';
import '../memory/emotion_memory_screen.dart';
import '../memory/memory_book_screen.dart';
import '../memory/timeline_screen.dart';
import '../phone/app_album.dart';

class BookPageLayout {
  // Both the 3D index and the page callback use this list.
  static const sections = {'diary', 'memories', 'timeline', 'world', 'emotion'};

  const BookPageLayout({
    required this.section,
    required this.friend,
    required this.page,
    required this.bookmarks,
  });

  factory BookPageLayout.fromJson(Map<String, dynamic> data) {
    Rect rect(String key) {
      final [left, top, width, height] = (data[key] as List).cast<num>();
      return Rect.fromLTWH(
          left.toDouble(), top.toDouble(), width.toDouble(), height.toDouble());
    }

    return BookPageLayout(
      section: data['section'] as String,
      friend: data['friend'] as int,
      page: rect('page'),
      bookmarks: rect('bookmarks'),
    );
  }

  final String section;
  final int friend;
  final Rect page, bookmarks;
}

class BookPageOverlay extends StatefulWidget {
  const BookPageOverlay({
    super.key,
    required this.layout,
    required this.friends,
    required this.onSelect,
    required this.onClose,
  });

  final BookPageLayout layout;
  final List<({int id, String name})> friends;
  final ValueChanged<int> onSelect;
  final VoidCallback onClose;

  @override
  BookPageOverlayState createState() => BookPageOverlayState();
}

class BookPageOverlayState extends State<BookPageOverlay> {
  var _navigator = GlobalKey<NavigatorState>();

  @override
  void didUpdateWidget(BookPageOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.layout.friend != widget.layout.friend ||
        oldWidget.layout.section != widget.layout.section) {
      _navigator = GlobalKey<NavigatorState>();
    }
  }

  Future<void> back() async {
    final navigator = _navigator.currentState;
    if (navigator != null && await navigator.maybePop()) return;
    if (mounted && _navigator.currentState == navigator) widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final layout = widget.layout;
    final id = layout.friend;
    final friend = widget.friends.where((item) => item.id == id).firstOrNull;
    if (friend == null) return const SizedBox.shrink();
    final (title, content) = switch (layout.section) {
      'album' => (l10n.albumTitle, AlbumScreen(characterId: id, onPaper: true)),
      'memories' => (
          l10n.memoryBook,
          MemoryBookScreen(
              characterId: id, characterName: friend.name, inHandset: true)
        ),
      'diary' => (
          l10n.diary,
          DiaryScreen(
              onPaper: true,
              characterId: id,
              characterName: friend.name,
              inHandset: true)
        ),
      'timeline' => (
          l10n.timeline,
          TimelineScreen(
              characterId: id, characterName: friend.name, inHandset: true)
        ),
      'world' => (
          l10n.worldFactsTitle,
          WorldSettingsScreen(characterId: id, inHandset: true)
        ),
      'emotion' => (
          l10n.stateEmotionMemory,
          EmotionMemoryScreen(
              characterId: id, characterName: friend.name, inHandset: true)
        ),
      _ => (l10n.memoryBook, const SizedBox.shrink()),
    };
    const ink = Color(0xff432e20);
    const rule = Color(0x41785336);
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xff854b37),
      primary: const Color(0xff803d30),
      onSurface: ink,
      onSurfaceVariant: const Color(0xff654733),
      surface: const Color(0xfff5e7cc),
    );
    final theme = ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: Colors.transparent,
      dividerColor: rule,
      fontFamily: 'Georgia',
      fontFamilyFallback: const ['serif'],
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      inputDecorationTheme: const InputDecorationTheme(
        filled: false,
        border: UnderlineInputBorder(),
      ),
    );

    return LayoutBuilder(builder: (context, constraints) {
      Rect place(Rect r) => Rect.fromLTWH(
            r.left * constraints.maxWidth,
            r.top * constraints.maxHeight,
            r.width * constraints.maxWidth,
            r.height * constraints.maxHeight,
          );
      final page = place(layout.page);
      final bookmarks = place(layout.bookmarks);

      final bookmarksWidget = Align(
        alignment: Alignment.centerRight,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in widget.friends)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Semantics(
                    selected: item.id == id,
                    child: TextButton(
                      onPressed: () => widget.onSelect(item.id),
                      style: TextButton.styleFrom(
                        minimumSize: Size(0, bookmarks.height),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        foregroundColor:
                            item.id == id ? const Color(0xfffff2d7) : ink,
                        backgroundColor: item.id == id
                            ? const Color(0xff824b3a)
                            : const Color(0xffe6d0a9),
                        shape: const RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.vertical(top: Radius.circular(4)),
                          side: BorderSide(color: rule),
                        ),
                      ),
                      child: ConstrainedBox(
                        constraints:
                            BoxConstraints(maxWidth: bookmarks.width * .75),
                        child: Text(item.name,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
      Widget frame(Widget body) =>
          Semantics(container: true, label: title, child: body);

      return Theme(
          data: theme,
          child: Material(
            type: MaterialType.transparency,
            child: Stack(children: [
              Positioned.fill(
                  child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: back,
              )),
              Positioned.fromRect(
                rect: page,
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  child: ClipRect(
                    child: MediaQuery.removePadding(
                      context: context,
                      removeTop: true,
                      removeBottom: true,
                      child: BookPaper(
                        frame: frame,
                        child: Navigator(
                          key: _navigator,
                          onGenerateRoute: (_) => PageRouteBuilder<void>(
                            pageBuilder: (routeContext, _, __) =>
                                BookPaper.of(routeContext)!.frame(content),
                            transitionDuration: Duration.zero,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned.fromRect(
                rect: bookmarks,
                child: bookmarksWidget,
              ),
            ]),
          ));
    });
  }
}
