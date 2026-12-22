import 'package:ai_companion/features/chat/archive_screen.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:ai_companion/services/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_api_adapter.dart';

void main() {
  late FakeApiAdapter api;

  setUp(() {
    api = FakeApiAdapter();
    ApiClient().dio.httpClientAdapter = api;
    ApiClient().configure(baseUrl: 'http://127.0.0.1:9', token: 'archive-token');
  });

  Widget app() => const MaterialApp(
        locale: Locale('zh'),
        localizationsDelegates: [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          ...AppLocalizations.localizationsDelegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: ArchiveScreen(characterName: 'Sample', sessionId: 41),
      );

  testWidgets('archive initially requests day counts and fetches messages on expansion',
      (tester) async {
    final now = DateTime.now();
    final date =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final datePath = '/api/v1/chat/sessions/41/archive/$date';
    api.json('GET', '/api/v1/chat/sessions/41/archive', {
      'session_id': 41,
      'total_days': 1,
      'days': [
        {'date': date, 'count': 2},
      ],
    });
    api.json('GET', datePath, {
      'session_id': 41,
      'date': date,
      'messages': [
        {
          'id': 1,
          'sender_type': 'user',
          'content': 'first archive message',
          'image_url': null,
          'created_at': '${date}T01:02:03',
        },
        {
          'id': 2,
          'sender_type': 'ai',
          'content': 'second archive message',
          'image_url': '/uploads/sample.webp',
          'created_at': '${date}T01:02:04',
        },
      ],
    });

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(api.requests.map((r) => r.path), ['/api/v1/chat/sessions/41/archive']);
    final l10n = AppLocalizations.of(tester.element(find.byType(ArchiveScreen)))!;
    final month = now.month.toString().padLeft(2, '0');
    final day = now.day.toString().padLeft(2, '0');
    final dayLabel = l10n.dateMonthDay(month, day);
    expect(find.text(dayLabel), findsOneWidget);

    await tester.tap(find.text(dayLabel));
    await tester.pumpAndSettle();
    expect(find.text('first archive message'), findsOneWidget);
    expect(find.text('second archive message'), findsOneWidget);
    expect(api.requests.map((r) => r.path), [
      '/api/v1/chat/sessions/41/archive',
      datePath,
    ]);

    await tester.tap(find.text(dayLabel));
    await tester.pumpAndSettle();
    await tester.tap(find.text(dayLabel));
    await tester.pumpAndSettle();
    expect(api.requests.where((r) => r.path == datePath), hasLength(1));
  });

  testWidgets('failed day fetch can be retried', (tester) async {
    final now = DateTime.now();
    final date =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final datePath = '/api/v1/chat/sessions/41/archive/$date';
    api.json('GET', '/api/v1/chat/sessions/41/archive', {
      'session_id': 41,
      'total_days': 1,
      'days': [
        {'date': date, 'count': 1},
      ],
    });
    var attempts = 0;
    api.handle('GET', datePath, (_) {
      attempts++;
      return FakeApiAdapter.body({
        'session_id': 41,
        'date': date,
        'messages': [
          {
            'id': 1,
            'sender_type': 'ai',
            'content': 'loaded after retry',
            'image_url': null,
            'created_at': '${date}T01:02:03',
          },
        ],
      }, attempts == 1 ? 500 : 200);
    });

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(tester.element(find.byType(ArchiveScreen)))!;
    final dayLabel = l10n.dateMonthDay(
      now.month.toString().padLeft(2, '0'),
      now.day.toString().padLeft(2, '0'),
    );
    await tester.tap(find.text(dayLabel));
    await tester.pumpAndSettle();
    expect(find.text(l10n.loadFailed), findsOneWidget);

    await tester.tap(find.text(l10n.loadFailed));
    await tester.pumpAndSettle();
    expect(find.text('loaded after retry'), findsOneWidget);
    expect(attempts, 2);
  });
}
