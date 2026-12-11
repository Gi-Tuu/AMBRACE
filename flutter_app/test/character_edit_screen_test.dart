import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ai_companion/models/character.dart';
import 'package:ai_companion/features/home/letter_draft_overlay.dart';
import 'package:ai_companion/features/character/character_edit_screen.dart';
import 'package:ai_companion/features/character/friend_letter_actions.dart';
import 'package:ai_companion/features/home/letter_cassette_controls.dart';
import 'package:ai_companion/services/api_client.dart';
import 'package:ai_companion/providers/settings_provider.dart';
import 'package:provider/provider.dart';

import 'fake_api_adapter.dart';

void main() {
  late FakeApiAdapter api;
  late _CapturingAdapter capture;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 捕获型适配器（继承 FakeApiAdapter，mock 直接注册在它自身上）
    capture = _CapturingAdapter();
    api = capture;
    ApiClient().dio.httpClientAdapter = capture;
    ApiClient().configure(baseUrl: 'http://127.0.0.1:9', token: 'test-token');
    api.json('GET', '/api/v1/llm-configs', {'items': []});
    api.json('POST', '/api/v1/characters', {
      'id': 99,
      'name': 'Nova',
      'character_name': 'Nova',
      'sender_type': 'ai',
    });
  });

  Widget app({required Widget home}) => ChangeNotifierProvider(
      create: (_) => SettingsProvider(),
      child: MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          ...AppLocalizations.localizationsDelegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ));

  AppLocalizations l10nOf(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(CharacterEditScreen)))!;

  testWidgets('roomless creation uses the same envelope and requires a stamp',
      (tester) async {
    bool? created;
    await tester.pumpWidget(app(
        home: Scaffold(
            body: Builder(
      builder: (context) => TextButton(
        onPressed: () async => created = await showLetterDraft(context),
        child: const Text('Draft'),
      ),
    ))));
    await tester.tap(find.text('Draft'));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);

    expect(find.text(l10n.name), findsOneWidget);
    expect(find.text(l10n.letterDraftPack), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'Nova');
    await tester.tap(find.text(l10n.letterDraftPack));
    await tester.pumpAndSettle();
    expect(capture.bodies['POST /api/v1/characters'], isNull);

    await tester.tap(find.text(l10n.letterDraftExtract));
    await tester.pumpAndSettle();
    expect(find.text('Nova'), findsOneWidget);
    await tester.tap(find.text(l10n.letterDraftPack));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.letterDraftStamp));
    await tester.pumpAndSettle();
    expect(capture.bodies['POST /api/v1/characters'], contains('Nova'));
    expect(find.text(l10n.generateGreetingAsk), findsOneWidget);
    await tester.tap(find.text(l10n.generateGreetingSkip));
    await tester.pumpAndSettle();
    expect(created, isTrue);
    expect(find.byType(LetterDraftOverlay), findsNothing);
  });

  testWidgets('letter: pack, extract and abandon make no creation request',
      (tester) async {
    final phase = ValueNotifier('writing');
    bool? created;
    final actions = <String>[];
    await tester.pumpWidget(app(
        home: Scaffold(
      body: ValueListenableBuilder<String>(
        valueListenable: phase,
        builder: (_, value, __) => LetterDraftOverlay(
          layout: draftLayout(value),
          onSceneAction: actions.add,
          onClose: (result) => created = result,
        ),
      ),
    )));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    await tester.tap(find.text(l10n.letterDraftPack));
    await tester.pumpAndSettle();
    expect(find.text(l10n.nameRequired), findsOneWidget);
    expect(actions, isEmpty);
    await tester.enterText(find.byType(TextFormField).first, 'Draft');
    await tester.tap(find.text(l10n.letterDraftPack));
    await tester.pump();
    expect(actions, ['pack']);

    phase.value = 'review';
    await tester.pump();
    await tester.tap(find.text(l10n.letterDraftExtract));
    expect(actions, ['pack', 'extract']);
    phase.value = 'writing';
    await tester.pumpAndSettle();
    expect(find.text('Draft'), findsOneWidget);
    await tester.tapAt(const Offset(15, 15));
    expect(created, isFalse);
    expect(capture.bodies['POST /api/v1/characters'], isNull);
  });

  testWidgets(
      'letter turns the scene and keeps nationality choices on the paper',
      (tester) async {
    final layout = ValueNotifier(draftLayout('writing'));
    addTearDown(layout.dispose);
    final actions = <String>[];
    await tester.pumpWidget(app(
        home: Scaffold(
      body: ValueListenableBuilder<LetterDraftLayout>(
        valueListenable: layout,
        builder: (_, value, __) => LetterDraftOverlay(
          layout: value,
          onSceneAction: actions.add,
          onClose: (_) {},
        ),
      ),
    )));
    final l10n = l10nOf(tester);
    expect(find.text(l10n.name), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'Draft');
    final front = find.bySemanticsLabel(l10n.back);
    await tester.tap(front);
    await tester.pump();
    expect(actions, ['flip']);
    expect(find.text(l10n.letterDraftPack), findsNothing);

    layout.value = draftLayout('writing', turning: true, faceWidth: .2);
    await tester.pump();
    expect(find.text('Draft'), findsOneWidget);
    layout.value = draftLayout('writing', back: true);
    await tester.pumpAndSettle();
    expect(find.text(l10n.name), findsNothing);
    expect(find.text(l10n.letterDraftPack), findsOneWidget);

    await tester.tap(find.bySemanticsLabel(l10n.back));
    layout.value = draftLayout('writing');
    await tester.pumpAndSettle();
    expect(find.text('Draft'), findsOneWidget);
    final flag = find.byKey(const ValueKey('nationality-flag'));
    expect(find.text(l10n.timezone), findsNothing);
    expect(find.text('中国'), findsNothing);
    expect(tester.getCenter(flag).dx,
        greaterThan(tester.getCenter(find.byIcon(Icons.female)).dx));
    await tester.tap(flag);
    await tester.pumpAndSettle();
    final search = find.byWidgetPredicate((widget) =>
        widget is TextField &&
        widget.decoration?.hintText == l10n.searchPlaceholder);
    await tester.enterText(search, '中国');
    await tester.pumpAndSettle();
    final choice = find
        .byWidgetPredicate((widget) => widget is Text && widget.data == '中国');
    expect(
        find.descendant(of: find.byType(CharacterEditScreen), matching: choice),
        findsOneWidget);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(find.text('中国'), findsNothing);
    expect(find.byIcon(Icons.outlined_flag), findsNothing);
  });

  testWidgets('letter cassette holds voice choices in the same draft',
      (tester) async {
    final layout = ValueNotifier(draftLayout('writing', back: true));
    addTearDown(layout.dispose);
    final actions = <String>[];
    await tester.pumpWidget(app(
        home: Scaffold(
      body: ValueListenableBuilder<LetterDraftLayout>(
        valueListenable: layout,
        builder: (_, value, __) => LetterDraftOverlay(
          layout: value,
          onSceneAction: actions.add,
          onClose: (_) =>
              fail('Closing the cassette must not discard the letter'),
        ),
      ),
    )));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    expect(find.text(l10n.voiceRate), findsNothing);
    await tester.tap(find.byKey(ValueKey(l10n.voiceGroup)));
    await tester.pump();
    expect(actions, ['tape-open']);
    expect(find.text(l10n.letterDraftPack), findsNothing);

    layout.value = draftLayout('writing', back: true, tapeOpen: true);
    await tester.pumpAndSettle();
    final panel = find.byKey(const PageStorageKey('draft-voice-controls'));
    final rate =
        find.descendant(of: panel, matching: find.byType(Slider)).first;
    await tester.ensureVisible(rate);
    tester.widget<Slider>(rate).onChanged!(1.3);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.done));
    await tester.pump();
    expect(actions, ['tape-open', 'tape-close']);

    layout.value = draftLayout('writing', back: true);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(l10n.voiceGroup)));
    layout.value = draftLayout('writing', back: true, tapeOpen: true);
    await tester.pumpAndSettle();
    await tester.ensureVisible(rate);
    expect(tester.widget<Slider>(rate).value, 1.3);
    expect(capture.bodies['POST /api/v1/characters'], isNull);
  });

  testWidgets(
      'edit cassette uses the scene and saves voice changes via the quill',
      (tester) async {
    tester.view.physicalSize = const Size(390, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final poses = <LetterCassettePose?>[];
    final character = AICharacter(id: 1, name: 'Alpha');
    api.json('PUT', '/api/v1/characters/1', {'id': 1, 'name': 'Alpha'});
    await tester.pumpWidget(app(
        home: Scaffold(
      body: Builder(
          builder: (context) => SizedBox.expand(
                child: Center(
                    child: TextButton(
                  onPressed: () => openFriendPaperEdit(context, character,
                      cassetteScene: poses.add),
                  child: const Text('Edit'),
                )),
              )),
    )));

    Future<void> openEditor() async {
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(poses.last?.lift, 0);
      final dock = poses.last!;
      expect(dock.center.dx, greaterThan(300));
      expect(dock.center.dy, greaterThan(370));
      final cutoutFinder = find.byWidgetPredicate((widget) =>
          widget is ClipPath &&
          widget.clipBehavior == Clip.antiAliasWithSaveLayer);
      final cutout = tester.widget<ClipPath>(cutoutFinder);
      final bounds = tester.getRect(cutoutFinder);
      final path = cutout.clipper!.getClip(bounds.size);
      expect(path.contains(dock.center - bounds.topLeft), isFalse);
      expect(
          path.contains(Offset(bounds.width / 4, bounds.height / 2)), isTrue);
      // 纸面输入框自带下划线，不能再叠一层普通 Divider。
      expect(find.byType(Divider), findsNothing);
    }

    addTearDown(() {
      TapeSilhouette.hull.value = null;
      TapeSilhouette.canvasRect.value = null;
    });

    Future<void> openCassette() async {
      final rest = poses.last!;
      if (TapeSilhouette.hull.value == null) {
        await tester.tapAt(rest.center);
        await tester.pumpAndSettle();
        // Without a rendered cassette here, this is the dismissible background.
        expect(poses.last, isNull);
        await openEditor();
      }
      // The WebView supplies the normalized visible hull after drawing the prop.
      final viewport = Offset.zero & tester.view.physicalSize;
      final outline = Rect.fromCenter(center: rest.center,
          width: rest.width, height: rest.width * .67);
      TapeSilhouette.canvasRect.value = viewport;
      TapeSilhouette.hull.value = [
        for (final p in [outline.topLeft, outline.topRight, outline.bottomRight, outline.bottomLeft])
          Offset(p.dx / viewport.width, p.dy / viewport.height),
      ];
      await tester.pump();
      await tester.tapAt(rest.center.translate(rest.width * .25, 0));
      await tester.pumpAndSettle();
      expect(poses.last?.lift, 1);
      expect(poses.last!.width, greaterThan(rest.width));
    }

    const request = 'PUT /api/v1/characters/1';
    await openEditor();
    final l10n = l10nOf(tester);
    final panel = find.byKey(const PageStorageKey('edit-voice-controls'));
    final rate =
        find.descendant(of: panel, matching: find.byType(Slider)).first;
    await openCassette();
    // 磁带展开后编辑文字不再整体隐藏：文字留在原位，只被磁带轮廓局部裁掉。
    // （真机验收通过；Web 预览用的是模拟 WebView 层栈，掩膜未必生效。）
    expect(find.byType(TextFormField), findsWidgets);
    await tester.ensureVisible(rate);
    tester.widget<Slider>(rate).onChanged!(1.3);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.done));
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsWidgets);
    expect(poses.last?.lift, 0);
    expect(capture.bodies[request], isNull);

    await openCassette();
    await tester.ensureVisible(rate);
    expect(tester.widget<Slider>(rate).value, 1.3);
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    // 空点先收磁带，编辑纸与编辑器不退出。
    expect(poses.last?.lift, 0);
    expect(find.byType(TextFormField), findsWidgets);
    expect(capture.bodies[request], isNull);

    await openCassette();
    await tester.ensureVisible(rate);
    tester.widget<Slider>(rate).onChanged!(1.2);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.done));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.save));
    await tester.pumpAndSettle();
    expect(jsonDecode(capture.bodies[request]!)['voice_rate'], 1.2);
    expect(poses.last, isNull);
  });

  testWidgets('edit friend paper exposes flip turn to the 3D scene',
      (tester) async {
    // 编辑好友的纸要由 3D 场景渲染：正面 turn=0，背面 turn=π。
    // 交友页不传 onPaperTurn，行为完全不变。
    final turns = <double>[];
    final c = AICharacter(id: 7, name: 'Paper');
    await tester.pumpWidget(app(
        home: Scaffold(
      body: CharacterEditScreen.letter(
        character: c,
        onPaperTurn: (turn, _) => turns.add(turn),
      ),
    )));
    await tester.pumpAndSettle();
    expect(turns.isNotEmpty, isTrue);
    expect(turns.last, 0, reason: 'front face must have zero turn');

    turns.clear();
    await tester.pumpWidget(app(
        home: Scaffold(
      body: CharacterEditScreen.letter(
        character: c,
        letterBack: true,
        onPaperTurn: (turn, _) => turns.add(turn),
      ),
    )));
    await tester.pumpAndSettle();
    expect(turns.isNotEmpty, isTrue);
    expect(turns.last, closeTo(math.pi, 0.01),
        reason: 'back face must turn the 3D paper by pi, got $turns');
  });

  testWidgets('edit paper centers the 3D sheet on the tilted Flutter paper',
      (tester) async {
    // 编辑纸左右留白不同（左 6%、右 14%）：3D 纸中心要落在 Flutter 纸面经过
    // 同一个 rotateZ＋缩放之后的中心上，入场中途和落定后都一样。
    final poses = <EditPaperPose?>[];
    final character = AICharacter(id: 1, name: 'Alpha');
    await tester.pumpWidget(app(
        home: Scaffold(
      body: Builder(
          builder: (context) => SizedBox.expand(
                child: Center(
                    child: TextButton(
                  onPressed: () => openFriendPaperEdit(context, character,
                      paperScene: poses.add),
                  child: const Text('Edit'),
                )),
              )),
    )));
    final paper = find.descendant(
      of: find.byType(CharacterEditScreen),
      matching: find.byWidgetPredicate((w) =>
          w is Positioned &&
          w.top == 0 &&
          w.bottom == 0 &&
          w.child is DecoratedBox),
    );

    void expectCentered() {
      final pose = poses.whereType<EditPaperPose>().last;
      final center = tester.getCenter(paper);
      expect(pose.center.dx, closeTo(center.dx, .5));
      expect(pose.center.dy, closeTo(center.dy, .5));
    }

    await tester.tap(find.text('Edit'));
    var midway = false;
    for (var i = 0; i < 90 && !midway; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final pose = poses.whereType<EditPaperPose>().lastOrNull;
      if (pose != null && pose.formT > .3 && pose.formT < .9) {
        expectCentered();
        midway = true;
      }
    }
    expect(midway, isTrue, reason: 'never saw a mid-entry frame');
    await tester.pumpAndSettle();
    expect(paper, findsOneWidget);
    expectCentered();
  });

  testWidgets('letter: only sealed scene submits and repeat uses the same key',
      (tester) async {
    final keys = <String?>[];
    api.handle('POST', '/api/v1/characters', (request) {
      keys.add(request.headers['Idempotency-Key'] as String?);
      return keys.length == 1
          ? FakeApiAdapter.body({'detail': 'temporary'}, 503)
          : FakeApiAdapter.body({'id': 99, 'name': 'Nova'}, 201);
    });
    final phase = ValueNotifier('writing');
    bool? created;
    final actions = <String>[];
    await tester.pumpWidget(app(
        home: Scaffold(
      body: ValueListenableBuilder<String>(
        valueListenable: phase,
        builder: (_, value, __) => LetterDraftOverlay(
          layout: draftLayout(value),
          onSceneAction: actions.add,
          onClose: (result) => created = result,
        ),
      ),
    )));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    await tester.enterText(find.byType(TextFormField).first, 'Nova');
    await tester.tap(find.text(l10n.letterDraftPack));
    phase.value = 'review';
    await tester.pumpAndSettle();
    expect(keys, isEmpty);
    await tester.tap(find.text(l10n.letterDraftStamp));
    expect(actions, ['pack', 'stamp']);
    expect(keys, isEmpty);

    phase.value = 'sealed';
    await tester.pumpAndSettle();
    expect(actions.last, 'reopen');
    expect(keys.single, isNotEmpty);
    expect(created, isNull);

    phase.value = 'review';
    await tester.pumpAndSettle();
    expect(find.text(l10n.letterDraftExtract), findsNothing);
    await tester.tap(find.text(l10n.retry));
    phase.value = 'sealed';
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.generateGreetingSkip));
    await tester.pumpAndSettle();
    expect(keys, [keys.first, keys.first]);
    expect(created, isTrue);
  });

  testWidgets('paper editor scissors require three complete cuts',
      (tester) async {
    var deletes = 0;
    const open = 'Open editor';
    await tester.pumpWidget(app(
        home: Builder(
      builder: (context) => Scaffold(
          body: Center(
              child: TextButton(
        onPressed: () => openFriendPaperEdit(
          context,
          AICharacter(id: 1, name: 'Alpha'),
          onDelete: () async {
            deletes++;
          },
        ),
        child: const Text(open),
      ))),
    )));
    await tester.tap(find.text(open));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    await tester.tap(find.byTooltip(l10n.deleteFriend));
    await tester.pumpAndSettle();
    final cut = find.byKey(const ValueKey('friend-paper-cut'));
    final rect = tester.getRect(cut);
    for (var index = 0; index < 3; index++) {
      final position = .30 + .185 * index;
      final start = rect.topLeft +
          Offset(rect.width * .06, rect.height * (position - .44 * .115));
      final end = rect.topLeft +
          Offset(rect.width * .94, rect.height * (position + .44 * .115));
      await tester.dragFrom(start, end - start);
      await tester.pumpAndSettle();
      expect(deletes, index == 2 ? 1 : 0);
    }
    expect(cut, findsNothing);
    expect(find.byType(CharacterEditScreen), findsNothing);
  });
}

LetterDraftLayout draftLayout(String phase,
        {bool turning = false,
        bool back = false,
        double faceWidth = 1,
        bool tapeOpen = false}) =>
    LetterDraftLayout(
      turning: turning,
      back: back,
      faceWidth: faceWidth,
      phase: phase,
      sheet: const Rect.fromLTWH(0.12, 0.1, 0.52, 0.76),
      envelope: const Rect.fromLTWH(0.27, 0.37, 0.6, 0.36),
      extract: const Rect.fromLTWH(0.25, 0.42, 0.5, 0.08),
      seal: const Rect.fromLTWH(0.43, 0.22, 0.14, 0.12),
      angle: 0.076,
      envelopeAngle: -0.1,
      tape: const Rect.fromLTWH(0.68, 0.68, 0.14, 0.1),
      tapePanel: tapeOpen ? const Rect.fromLTWH(0.22, 0.20, 0.56, 0.48) : null,
    );

/// 捕获 POST body 的适配器（读 requestStream 后重新灌回，供上层 handler 处理）。
class _CapturingAdapter extends FakeApiAdapter {
  final Map<String, String> bodies = {};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (requestStream != null) {
      final bytes = <int>[];
      await for (final chunk in requestStream) {
        bytes.addAll(chunk);
      }
      bodies['${options.method} ${options.uri.path}'] = utf8.decode(bytes);
      return super.fetch(options,
          Stream<Uint8List>.value(Uint8List.fromList(bytes)), cancelFuture);
    }
    // 兜底：requestStream 为空但带 data 时从 options 捕获
    if (options.method != 'GET' && options.data != null) {
      final d = options.data;
      bodies['${options.method} ${options.uri.path}'] =
          d is String ? d : jsonEncode(d);
    }
    return super.fetch(options, requestStream, cancelFuture);
  }
}
