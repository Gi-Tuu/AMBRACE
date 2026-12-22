import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ai_companion/features/life/life_room_3d_view.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ai_companion/features/life/home_visual_screen.dart';
import 'package:ai_companion/services/api_client.dart';

import 'fake_api_adapter.dart';

Widget _wrap() => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        ...AppLocalizations.localizationsDelegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: const HomeVisualScreen(),
    );

/// 离线文档以 data URL 交给 WebView，Chromium 上限 2 MiB。留 512 KiB 余量，
/// 免得下一次加内联贴图时悄悄贴到上限；实测读数见 dev-changelog 2026-12-12。
const _dataUrlBudget = 1536 * 1024;

void main() {
  testWidgets('3D materials fit inside the offline WebView document', (tester) async {
    final doc = (await tester.runAsync(buildLifeRoomDocument))!;
    final uri = Uri.dataFromString(doc, encoding: utf8, base64: true, mimeType: 'text/html');
    expect(uri.toString().length, lessThan(_dataUrlBudget));
    final commands = (await tester.runAsync(buildLifeTextureCommands))!;
    expect(commands.length, greaterThan(1));
    expect(commands.every((c) => c.length < 200 * 1024), isTrue);
    expect('data:image/webp;base64,'.allMatches(commands.join()).length, 13);
    expect(doc, isNot(contains('window.lifeRoomTextures=')));
    expect(doc, isNot(contains('<script src=')));
  });

  testWidgets('life room sends only the selected room window texture', (tester) async {
    for (final room in ['living', 'bedroom', 'kitchen', 'bathroom']) {
      final commands = (await tester.runAsync(
        () => buildLifeWindowTextureCommands(room),
      ))!;
      expect(commands, hasLength(1));
      expect(commands.single, contains('window-$room.webp'));
      expect('data:image/webp;base64,'.allMatches(commands.join()).length, 1);
      for (final otherRoom in ['living', 'bedroom', 'kitchen', 'bathroom']) {
        if (otherRoom != room) {
          expect(commands.single, isNot(contains('window-$otherRoom.webp')));
        }
      }
    }
  });

  testWidgets('pet loader decodes model chunks before retaining them', (tester) async {
    final doc = (await tester.runAsync(buildLifeRoomDocument))!;
    expect(doc, contains('const raw = atob(chunk);'));
    expect(doc, contains('const bytes = new Uint8Array(size);'));
    expect(doc, isNot(contains("atob(chunks.join(''))")));
  });

  testWidgets('all ten living-room pets have bundled bodies and habitats',
      (tester) async {
    final manifest = (await tester.runAsync(
      () => AssetManifest.loadFromAssetBundle(rootBundle),
    ))!;
    final models = manifest.listAssets().where(
      (path) => path.startsWith('assets/life_room3d/pet-') && path.endsWith('.glb'),
    ).map((path) => path.split('/').last);
    expect(models, unorderedEquals([
      for (final name in [
        'cat', 'dog', 'rabbit', 'hamster', 'chinchilla',
        'parrot', 'snake', 'gecko', 'turtle', 'hedgehog',
      ]) ...['pet-$name.glb', 'pet-$name-body.glb'],
    ]));
  });

  testWidgets('fixed rooms use the 3D view across room changes and keep furniture actions', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = FakeApiAdapter();
    ApiClient().dio.httpClientAdapter = api;
    api.json('GET', '/api/v1/life-home/state', {
      'character_id': 7,
      'current_room': 'living',
      'rooms': [
        {'id': 'living', 'name': '客厅', 'furniture': []},
        {'id': 'kitchen', 'name': '厨房', 'furniture': [
          {'key':'stove','name':'灶台','action':'cook','gx':3,'rotation':7},
        ]},
      ],
      'pets': [{'id': 99, 'species': 'rabbit', 'name': 'Visitor'}],
      'world': {'room_origins': {}},
    });
    api.json('GET', '/api/v1/pets', {
      'pets': [{'id': 2, 'species': 'cat', 'name': 'Resident'}],
    });
    api.handle('POST', '/api/v1/life-home/event', (req) {
      expect(req.data, {'character_id': 7, 'action':'cook'});
      return FakeApiAdapter.body({'player': {'stamina': 72}});
    });
    await tester.pumpWidget(_wrap());
    await tester.pumpAndSettle();
    final finder = find.byType(LifeRoom3DView);
    final element = tester.element(finder);
    final first = tester.widget<LifeRoom3DView>(finder);
    expect(first.roomId, 'living');
    expect(first.pets.single['id'], 2);
    first.onRoomPick!('kitchen');
    await tester.pumpAndSettle();
    final kitchen = tester.widget<LifeRoom3DView>(finder);
    expect(tester.element(finder), same(element));
    expect(kitchen.roomId, 'kitchen');
    expect(kitchen.furniture.single.key, 'stove');
    final result = await tester.runAsync(() => kitchen.onAction(kitchen.furniture.single.action!));
    expect(result, contains('72'));
    expect(kitchen.hasPreviousRoom, isTrue);
    kitchen.onBack();
    await tester.pumpAndSettle();
    final restored = tester.widget<LifeRoom3DView>(finder);
    expect(restored.roomId, 'living');
    expect(restored.restoreKeys, isTrue);
    expect(restored.hasPreviousRoom, isFalse);
    expect(api.requests.where((r) => r.method == 'PUT'), isEmpty);
    // No WebView in widget tests: retry the scene instead of opening a second UI.
    expect(find.text('重试'), findsOneWidget);
    expect(find.byType(ListTile), findsNothing);
  });
}
