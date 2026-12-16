import 'package:ai_companion/features/home/book_page_overlay.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:ai_companion/services/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_api_adapter.dart';

void main() {
  late FakeApiAdapter api;

  setUp(() {
    api = FakeApiAdapter();
    ApiClient().dio.httpClientAdapter = api;
    ApiClient().configure(baseUrl: 'http://127.0.0.1:9', token: 'test-token');
  });

  Widget book(String section, {VoidCallback? onClose}) => MaterialApp(
        locale: const Locale('zh'),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              height: 600,
              child: BookPageOverlay(
                layout: BookPageLayout(
                  section: section,
                  friend: 1,
                  page: const Rect.fromLTWH(0.08, 0.1, 0.84, 0.82),
                  bookmarks: const Rect.fromLTWH(0.08, 0.05, 0.84, 0.05),
                ),
                friends: const [(id: 1, name: 'Alpha')],
                onSelect: (_) {},
                onClose: onClose ?? () {},
              ),
            ),
          ),
        ),
      );

  testWidgets('the physical book opens world settings and returns to its own index',
      (tester) async {
    expect(BookPageLayout.sections, contains('world'));
    api.json('GET', '/api/v1/characters/1/world-facts', {
      'items': [
        {'id': 1, 'object_value': 'home by the sea', 'author': 'user', 'source': 'user_setting'},
      ],
      'lorebook': [
        {'id': 1, 'title': 'Seasons', 'content': 'winter snow',
         'active': true, 'keywords': ['winter'], 'revision': 'v1'},
      ],
    });
    var closed = 0;
    await tester.pumpWidget(book('world', onClose: () => closed++));
    await tester.pumpAndSettle();
    expect(find.text('home by the sea'), findsOneWidget);
    await tester.ensureVisible(find.text('Seasons'));
    expect(find.text('winter snow'), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
    expect(find.widgetWithText(TextButton, 'Alpha'), findsOneWidget);
    await tester.tapAt(tester.getTopLeft(find.byType(BookPageOverlay)) + const Offset(12, 20));
    await tester.pumpAndSettle();
    expect(closed, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('paper memory tags filter the existing records on a narrow leaf',
      (tester) async {
    api.json('GET', '/api/v1/memories', {
      'total': 3,
      'memories': [
        {'id': 1, 'memory_type': 'event', 'content': 'shared walk'},
        {'id': 2, 'memory_type': 'preference', 'content': 'likes oolong'},
        {
          'id': 3,
          'memory_type': 'user_info',
          'content': 'pinned impression',
          'is_pinned': true
        },
      ],
    });
    var closed = 0;
    await tester.pumpWidget(book('memories', onClose: () => closed++));
    await tester.pumpAndSettle();
    expect(find.text('shared walk'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '偏好'));
    await tester.pumpAndSettle();
    expect(find.text('shared walk'), findsNothing);
    expect(find.text('likes oolong'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '印象'));
    await tester.pumpAndSettle();
    expect(find.text('pinned impression'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_left), findsNothing);
    expect(tester.getRect(find.widgetWithText(TextButton, 'Alpha')).bottom,
        lessThan(tester.getTopLeft(find.text('pinned impression')).dy));
    await tester.tapAt(tester.getTopLeft(find.byType(BookPageOverlay)) + const Offset(28, 37));
    await tester.pumpAndSettle();
    expect(closed, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('paper calendar opens the selected date inline', (tester) async {
    final month = DateUtils.dateOnly(DateTime.now());
    final day = '${month.year}-${month.month.toString().padLeft(2, '0')}-01';
    api.json(
        'GET', '/api/v1/privacy/1/status', {'enabled': false, 'locked': false});
    api.json('GET', '/api/v1/diary/1', {
      'entries': [
        {
          'id': 1,
          'character_id': 1,
          'diary_date': day,
          'content': 'by the window'
        },
      ],
    });
    await tester.pumpWidget(book('diary'));
    await tester.pumpAndSettle();
    final semantics = tester.ensureSemantics();
    await tester.tap(find.bySemanticsLabel(RegExp('^$day')));
    await tester.pumpAndSettle();
    expect(
        find.byWidgetPredicate((widget) =>
            widget is SelectableText && widget.data == 'by the window'),
        findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('locked paper diary withholds records and calendar',
      (tester) async {
    api.json('GET', '/api/v1/privacy/1/status', {
      'enabled': true,
      'locked': true,
      'cooldown_remaining': 0,
    });
    await tester.pumpWidget(book('diary'));
    await tester.pumpAndSettle();
    expect(api.requests.where((r) => r.path == '/api/v1/diary/1'), isEmpty);
    expect(find.textContaining('申请查看'), findsWidgets);
  });
}
