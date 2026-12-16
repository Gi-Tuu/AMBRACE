import 'package:ai_companion/features/memory/memory_detail_screen.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:ai_companion/models/memory.dart';
import 'package:ai_companion/providers/settings_provider.dart';
import 'package:ai_companion/services/api_client.dart';
import 'package:ai_companion/utils/memory_decay.dart';
import 'package:ai_companion/widgets/book_paper.dart';
import 'package:ai_companion/widgets/memory_decay_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_api_adapter.dart';

void main() {
  test('a snapshot starts at its settled score, without subtracting age twice',
      () {
    final points = memoryDecayCurve(
      strengthDays: 60,
      elapsedDays: 30,
      horizonDays: 30,
      initialPct: 72.8,
      isLocked: false,
    );
    expect(points.first.pct, 72.8);
    expect(points.last.pct, closeTo(44.16, .01));
    final paused = memoryDecayCurve(
      strengthDays: 7,
      elapsedDays: 20,
      horizonDays: 30,
      initialPct: 112,
      isLocked: true,
    );
    expect(paused.every((p) => p.pct == 112), isTrue);
  });

  for (final sample in [
    (field: 'active', score: 72.8, days: 60.0, frozen: false),
    (field: 'is_pinned', score: 110.5, days: 60.0, frozen: true),
    (field: 'is_locked', score: 51.5, days: 60.0, frozen: true),
    (field: 'decay_frozen', score: 18.9, days: 60.0, frozen: true),
    (field: 'legacy', score: 14.1, days: 14.0, frozen: false),
  ]) {
    testWidgets(
        'detail refresh and chart share the same score: ${sample.field}',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = FakeApiAdapter();
      ApiClient().dio.httpClientAdapter = api;
      ApiClient().configure(baseUrl: 'http://127.0.0.1:9', token: 'tester');
      final row = <String, dynamic>{
        'id': 11,
        'memory_type': 'user_info',
        'content': 'Fixed fact',
        'importance': 4,
        'importance_pct': sample.score,
        'created_at': '2001-01-01T00:00:00Z',
        'strength_days': 14,
        if (sample.field != 'legacy') 'effective_strength_days': sample.days,
        if (sample.frozen) sample.field: true,
      };
      api.json('GET', '/api/v1/memories/11', row);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(340, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => SettingsProvider(),
        child: BookPaper(
          frame: (child) => child,
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MemoryDetailScreen(
              memory: Memory.fromJson({...row, 'importance_pct': 40}),
              inHandset: true,
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final finder = find.byType(MemoryDecayChart);
      await tester.scrollUntilVisible(finder, 180,
          scrollable: find
              .descendant(
                  of: find.byType(ListView), matching: find.byType(Scrollable))
              .first);
      await tester.pumpAndSettle();
      final chart = tester.widget<MemoryDecayChart>(finder);
      expect(chart.initialPct, sample.score);
      expect(chart.strengthDays, sample.days);
      expect(chart.isLocked, sample.frozen);
      final l10n = AppLocalizations.of(tester.element(finder))!;
      expect(find.text(l10n.memoryStrength(sample.score.toStringAsFixed(1))),
          findsOneWidget);
    });
  }
}
