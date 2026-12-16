import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:ai_companion/widgets/paper_stickers.dart';
import 'package:ai_companion/features/life/life_room_3d_view.dart';
import 'package:ai_companion/features/home/room_object_route.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ai_companion/models/character.dart';
import 'package:ai_companion/providers/chat_provider.dart';
import 'package:ai_companion/providers/settings_provider.dart';
import 'package:ai_companion/features/character/character_edit_screen.dart';
import 'package:ai_companion/features/character/character_detail_screen.dart';
import 'package:ai_companion/features/character/character_settings_screen.dart';
import 'package:ai_companion/features/chat/chat_screen.dart';
import 'package:ai_companion/features/chat/chat_letter_parts.dart';
import 'package:ai_companion/features/chat/chat_group_chat_screen.dart';
import 'package:ai_companion/features/settings/douyin_approvals_screen.dart';
import 'package:ai_companion/services/notification_destination.dart';
import 'package:ai_companion/features/home/character_list_screen.dart';
import 'package:ai_companion/features/home/window_home.dart';
import 'package:ai_companion/features/home/shelf_workbook.dart';
import 'package:ai_companion/services/api_client.dart';

/// Aurora Phase 2 B2 AI 好友列表测试：
/// GlassBar 顶栏、搜索过滤、Aurora 卡片 + 未读红点、FAB 创建、
/// EmptyState 空态/错误态、reduceMotion 入场直显。
/// 离线文档以 data URL 交给 WebView，Chromium 上限 2 MiB。留 512 KiB 余量，
/// 免得下一次加内联贴图时悄悄贴到上限；实测读数见 dev-changelog 2026-12-12。
const _dataUrlBudget = 1536 * 1024;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiClient().dio.httpClientAdapter = _FakeAdapter.instance;
    _FakeAdapter.reset();
    NotificationDestination.pending.value = null;
  });

  Widget l10nApp({required Widget home}) => MultiProvider(
        // 与 main.dart 一致：Provider 包在 MaterialApp 外，push 出的新路由可见
        providers: [
          ChangeNotifierProvider(create: (_) => ChatProvider()),
          ChangeNotifierProvider(create: (_) => SettingsProvider()),
        ],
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
        ),
      );

  AppLocalizations l10nOf(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(CharacterListScreen)))!;

  testWidgets('letter turns only when tapping inside the upper-right triangle', (tester) async {
    var turns = 0;
    await tester.pumpWidget(l10nApp(home: Scaffold(body: Center(
      child: LetterCorner(label: 'Flip sheet', onTap: () => turns++),
    ))));
    final origin = tester.getTopLeft(find.byType(LetterCorner));
    await tester.tapAt(origin + const Offset(6, 35));
    expect(turns, 0);
    await tester.tapAt(origin + const Offset(35, 7));
    expect(turns, 1);
  });

  testWidgets('letter strip shows timer records on paper and toggles closed', (tester) async {
    var drafts = 0;
    var phone = 0;
    await tester.pumpWidget(l10nApp(home: Scaffold(body: LetterDock(
      characterId: 7, writing: false, still: true,
      onDraft: () => drafts++, onImage: () {}, onFile: () {},
      onPhone: () => phone++,
      loadTimers: (id) async {
        expect(id, 7);
        return [{'id': 1, 'owner': 'user', 'content_hint': 'Bring a book', 'left_minutes': 3}];
      },
      deleteTimer: (_, __) async {},
    ))));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('计时'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Bring a book'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(find.text('计时'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Bring a book'), findsNothing);
    await tester.tap(find.byTooltip('拿起羽毛笔'));
    await tester.tap(find.text('电话'));
    expect(drafts, 1);
    expect(phone, 1);
    await tester.tap(find.text('表情'));
    await tester.pumpAndSettle();
    expect(find.text('表情包'), findsNothing);
    expect(find.text('计时'), findsNothing);
    await tester.tapAt(const Offset(10, 250));
    await tester.pumpAndSettle();
    expect(find.text('计时'), findsOneWidget);
  });

  for (final paperInset in [0.0, 30.0, 60.0]) {
    testWidgets('letter draft keeps its writing area and pen clearance at inset $paperInset', (tester) async {
      final draft = LetterDraft();
      addTearDown(draft.dispose);
      var discarded = 0;
      var sent = 0;
      Widget paper(bool active) => l10nApp(home: Scaffold(body: Align(
        alignment: Alignment.topRight,
        child: Padding(padding: EdgeInsets.only(right: paperInset),
          child: SizedBox(width: 450, child: LetterDraftBubble(
            draft: draft, active: active, busy: false, paperRight: paperInset,
            onEdit: () {}, onChanged: () {},
            onRemove: () => discarded++, onSend: () => sent++,
          ))),
      )));
      await tester.pumpWidget(paper(true));
      final l10n = AppLocalizations.of(tester.element(find.byType(LetterDraftBubble)))!;
      final cancel = find.byTooltip(l10n.cancel);
      final input = find.byType(TextField);
      final pen = find.byTooltip(l10n.send);
      expect(tester.getCenter(cancel).dx, lessThan(tester.getRect(input).left));
      final activeInput = tester.getRect(input);
      final paperRight = tester.getRect(find.byType(LetterDraftBubble)).right;
      // Page and text padding plus only the clearance missing from the outer paper inset.
      final extraClearance = (42 - paperInset).clamp(0.0, 42.0);
      expect(paperRight - activeInput.right, 23 + extraClearance);
      final penRect = tester.getRect(pen);
      final bubble = tester.getRect(find.ancestor(
        of: input,
        matching: find.byWidgetPredicate((w) =>
            w is CustomPaint && w.painter != null),
      ).first);
      final inputEdge = activeInput.centerRight - const Offset(2, 0);
      await tester.tapAt(inputEdge);
      await tester.pump();
      expect(draft.focus.hasFocus, isTrue);
      expect(sent, 0);
      await tester.tapAt(bubble.centerRight - const Offset(2, 0));
      expect(sent, 0);
      await tester.tap(cancel);
      await tester.tapAt(penRect.center + const Offset(9, -30));
      expect(discarded, 1);
      expect(sent, 1);
      await tester.pumpWidget(paper(false));
      expect(tester.getRect(input), activeInput);
      expect(pen, findsNothing);
      await tester.enterText(input, List.filled(10, 'a full line').join(' '));
      await tester.pump();
      final longInput = tester.getRect(input);
      expect(longInput.right, activeInput.right);
      expect(longInput.width, greaterThan(activeInput.width));
      expect(longInput.height, greaterThan(activeInput.height));
      await tester.enterText(input, '');
      await tester.pump();
      expect(tester.getRect(input), activeInput);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('letter back writes on the paper and offers one memory book entry', (tester) async {
    var openBook = 0;
    AICharacter? saved;
    final role = {'id': 8, 'name': 'Reader', 'appearance': 'Old description'};
    _FakeAdapter.charactersResponse([role]);
    await tester.pumpWidget(l10nApp(home: CharacterDetailScreen(
      character: AICharacter.fromJson(role),
      sessionId: 1,
      onTurnLetterFront: () {},
      onOpenMemoryBook: () => openBook++,
      onProfileChanged: (value) => saved = value,
    )));
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(tester.element(find.byType(CharacterDetailScreen)))!;
    expect(find.text(l10n.weaveLibraryTitle), findsNothing);
    // 贴纸只留图形（12-08），靠语义标签定位
    final bookSticker = find.byWidgetPredicate(
        (w) => w is PaperSticker && w.semanticLabel == l10n.memoryBook);
    expect(bookSticker, findsOneWidget);
    await tester.enterText(find.byType(TextField), 'New description');
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.save));
    await tester.pumpAndSettle();
    expect(saved?.appearance, 'New description');
    expect(find.text(l10n.save), findsNothing);
    await tester.tap(bookSticker);
    expect(openBook, 1);
  });

  testWidgets('folded crane opens the shared form and only the quill saves',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final role = {'id': 8, 'name': 'Reader', 'gender': 'female',
      'birthday': '05-19', 'height': 170, 'weight': 58};
    var saves = 0;
    AICharacter? saved;
    _FakeAdapter.charactersResponse([role], onFriendUpdate: () => saves++);
    await tester.pumpWidget(l10nApp(home: Builder(builder: (context) {
      return Scaffold(body: TextButton(
        onPressed: () => showRoomObject(context, paper: true, handset: true,
          builder: (_) => CharacterDetailScreen(
            character: AICharacter.fromJson(role),
            sessionId: 1,
            onTurnLetterFront: () {},
            useSceneLetterProps: true,
            onMemoryEntry: (key) {
              expect(key, 'settings');
              showRoomObject(context, paper: true, handset: true,
                builder: (_) => const CharacterSettingsScreen(
                  characterId: 8, characterName: 'Reader', inHandset: true,
                ));
            },
            onOpenMemoryBook: () {},
            onProfileChanged: (profile) => saved = profile,
          ),
        ),
        child: const Text('Open letter'),
      ));
    })));
    await tester.tap(find.text('Open letter'));
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(tester.element(find.byType(CharacterDetailScreen)))!;
    expect(find.text('#8'), findsOneWidget);
    expect(find.text(l10n.genderFemale), findsOneWidget);
    expect(find.text('05-19'), findsOneWidget);
    expect(find.text('170 cm'), findsOneWidget);
    expect(find.text('58 kg'), findsOneWidget);
    expect(find.text(l10n.manualMoment), findsNothing);
    expect(find.text(l10n.memoryTraceTitle), findsNothing);
    final gearSticker = find.byWidgetPredicate(
        (w) => w is PaperSticker && w.semanticLabel == l10n.charSettings);
    expect(tester.getTopLeft(gearSticker).dy,
        lessThan(tester.getTopLeft(find.text(l10n.appearance)).dy));

    await tester.tap(gearSticker);
    await tester.pumpAndSettle();
    final settings = find.byType(CharacterSettingsScreen);
    expect(find.descendant(of: settings, matching: find.byType(ShelfWorkbook)),
        findsOneWidget);
    expect(find.text(l10n.aiDiary), findsOneWidget);
    await tester.tapAt(const Offset(7, 230));
    await tester.pumpAndSettle();
    expect(settings, findsNothing);
    expect(gearSticker, findsOneWidget);

    Future<Finder> openEditor() async {
      await tester.tap(find.byTooltip(l10n.editFriend));
      await tester.pumpAndSettle();
      final editor = find.byType(CharacterEditScreen);
        return find.descendant(of: editor, matching: find.byType(TextFormField)).first;
    }

    final field = await openEditor();
    await tester.enterText(field, 'Discard this');
    await tester.tapAt(const Offset(7, 200));
    await tester.pumpAndSettle();
    expect(find.byType(CharacterEditScreen), findsNothing);
    expect(saves, 0);
    await tester.enterText(await openEditor(), 'New name');
    await tester.tap(find.byTooltip(l10n.save));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(saved?.name, 'New name');
    expect(find.byType(CharacterEditScreen), findsNothing);
  });

  testWidgets('scissors require three complete separate swipes', (tester) async {
    var requests = 0;
    var callbacks = 0;
    final role = {'id': 8, 'name': 'Reader'};
    _FakeAdapter.charactersResponse([role], onFriendDelete: () => requests++);
    await tester.pumpWidget(l10nApp(home: CharacterDetailScreen(
      character: AICharacter.fromJson(role),
      sessionId: 1,
      onTurnLetterFront: () {},
      onLetterDeleted: () => callbacks++,
    )));
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(tester.element(find.byType(CharacterDetailScreen)))!;
    final sheet = find.byKey(const ValueKey('friend-paper-cut'));
    Future<void> openCutter() async {
      await tester.tap(find.byTooltip(l10n.deleteFriend));
      await tester.pumpAndSettle();
    }

    Future<void> swipe(int cut, {double end = .96}) async {
      final bounds = tester.getRect(sheet);
      Offset point(double x) => bounds.topLeft + Offset(
        bounds.width * x, bounds.height * (.30 + .185 * cut + (x - .5) * .115),
      );
      final drag = await tester.startGesture(point(.04));
      for (var step = 1; step <= 12; step++) {
        await drag.moveTo(point(.04 + (end - .04) * step / 12));
      }
      await drag.up();
      await tester.pumpAndSettle();
    }

    await openCutter();
    await swipe(0, end: .5);
    expect(find.text(l10n.letterCutProgress(0)), findsOneWidget);
    await swipe(0);
    await tester.tapAt(const Offset(3, 150));
    await tester.pumpAndSettle();
    expect(requests, 0);
    await openCutter();
    await swipe(0);
    await swipe(1);
    expect(requests, 0);
    expect(callbacks, 0);
    await swipe(2);
    expect(requests, 1);
    expect(callbacks, 1);
    expect(sheet, findsNothing);
  });

  testWidgets('3D unavailable only offers retry on the desk', (tester) async {
    _FakeAdapter.charactersResponse([]);
    await tester.pumpWidget(l10nApp(home: const CharacterListScreen()));
    await tester.pumpAndSettle();
    final l = l10nOf(tester);
    expect(find.textContaining(l.loadFailed), findsOneWidget);
    expect(find.text(l.windowHomeRead), findsNothing);
    expect(find.text(l.createFriend), findsNothing);
    await tester.tap(find.textContaining(l.retry));
    await tester.pumpAndSettle();
    expect(find.textContaining(l.loadFailed), findsOneWidget);
  });

  testWidgets('notification taps open room routes and return to the desk',
      (tester) async {
    final groups = <Map<String, Object?>>[{'id': 4, 'name': 'Garden group'}];
    _FakeAdapter.charactersResponse(
      [{'id': 8, 'name': 'Letter author', 'personality': 'p'}],
      groups: groups,
    );
    NotificationDestination.receivePayload('{"route":"chat","character_id":"8"}');
    await tester.pumpWidget(l10nApp(
      home: const CharacterListScreen(),
    ));
    await tester.pumpAndSettle();

    final letter = find.byType(ChatScreen);
    expect(tester.widget<ChatScreen>(letter).asLetter, isTrue);
    final paperNavigator = Navigator.of(tester.element(letter));
    expect(paperNavigator.overlay!.widget.clipBehavior, Clip.none);
    final provider = tester.element(letter).read<ChatProvider>();
    expect(provider.currentCharacter?.id, 8);
    final ink = find.byTooltip('蘸墨写下一条');
    await tester.tap(find.byTooltip('拿起羽毛笔'));
    await tester.pumpAndSettle();
    final drafts = find.byType(LetterDraftBubble);
    expect(drafts, findsOneWidget);
    await tester.tap(ink);
    await tester.pumpAndSettle();
    expect(drafts, findsOneWidget);
    await tester.enterText(find.byType(TextField), '   ');
    await tester.tap(ink);
    await tester.pumpAndSettle();
    expect(drafts, findsOneWidget);
    await tester.enterText(find.byType(TextField), 'First letter');
    await tester.tap(ink);
    await tester.pumpAndSettle();
    expect(drafts, findsNWidgets(2));
    expect(tester.element(find.byType(CharacterListScreen)).read<ChatProvider>(),
        isNot(same(provider)));
    await tester.tapAt(const Offset(3, 300));
    await tester.pumpAndSettle();
    expect(letter, findsNothing);

    NotificationDestination.receivePayload('{"route":"group_chat","group_id":4}');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    final group = find.byType(ChatGroupChatScreen);
    expect(tester.widget<ChatGroupChatScreen>(group).groupId, 4);
    expect(tester.widget<ChatGroupChatScreen>(group).inHandset, isTrue);
    final phoneNavigator = Navigator.of(tester.element(group));
    expect(phoneNavigator.overlay!.widget.clipBehavior, Clip.hardEdge);
    final l10n = l10nOf(tester);
    final groupMenu = find.descendant(
      of: group,
      matching: find.byType(PopupMenuButton<void>),
    );
    Future<void> chooseDelete() async {
      await tester.tap(groupMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.deleteGroup));
      await tester.pumpAndSettle();
      expect(find.text(l10n.deleteGroupConfirm), findsOneWidget);
    }
    await chooseDelete();
    await tester.tap(find.text(l10n.cancel));
    await tester.pumpAndSettle();
    expect(group, findsOneWidget);
    expect(groups, hasLength(1));

    await chooseDelete();
    await tester.tap(find.text(l10n.delete));
    await tester.pumpAndSettle();
    expect(groups, isEmpty);
    expect(group, findsNothing);

    NotificationDestination.receivePayload('{"route":"douyin_approvals"}');
    await tester.pumpAndSettle();
    final approvals = find.byType(DouyinApprovalsScreen);
    expect(tester.widget<DouyinApprovalsScreen>(approvals).inHandset, isTrue);
    await tester.tapAt(const Offset(3, 300));
    await tester.pumpAndSettle();
    expect(approvals, findsNothing);
    expect(find.byType(WindowHome), findsOneWidget);
  });

  testWidgets('choosing master ends a room visit and attic back restores its origin once', (tester) async {
    _FakeAdapter.charactersResponse([]);
    await tester.pumpWidget(l10nApp(home: const CharacterListScreen()));
    await tester.pumpAndSettle();
    final home = tester.widget<WindowHome>(find.byType(WindowHome));
    final rooms = find.byType(LifeRoom3DView);
    LifeRoom3DView currentRoom() => tester.widget<LifeRoom3DView>(rooms);

    final visit = home.onRoom('living');
    await tester.pumpAndSettle();
    currentRoom().onRoomPick!('kitchen');
    await tester.pumpAndSettle();
    currentRoom().onRoomPick!('attic');
    await tester.pumpAndSettle();
    await visit;

    final restored = home.onRoom('restore');
    await tester.pumpAndSettle();
    expect(currentRoom().roomId, 'kitchen');
    expect(currentRoom().hasPreviousRoom, isTrue);
    expect(currentRoom().restoreKeys, isTrue);
    currentRoom().onRoomPick!('master');
    await tester.pumpAndSettle();
    await restored;

    // A stale back event after arriving home must never push another route.
    final stale = home.onRoom('restore');
    await tester.pumpAndSettle();
    expect(rooms, findsNothing);
    expect(find.byType(WindowHome), findsOneWidget);
    await stale;
  });

  testWidgets('offline living room embeds the pet loader before the models and scene',
      (tester) async {
    final html = (await tester.runAsync(buildLifeRoomDocument))!;
    final loaderScript = html.indexOf('Three.js r160 addons (GLTFLoader)');
    final petScript = html.indexOf('globalThis.createLifePetModels =');
    final rigScript = html.indexOf('function rigPetBody(');
    final roomBoot = html.indexOf('window.RoomBridge.postMessage("boot")');
    expect(loaderScript, greaterThan(0));
    expect(rigScript, greaterThan(loaderScript));
    expect(petScript, greaterThan(rigScript));
    expect(roomBoot, greaterThan(petScript));
    expect(html, isNot(contains('src="pet_rig.js"')));
    expect(html, isNot(contains('src="pets.js"')));
    final data = Uri.dataFromString(html, encoding: utf8, base64: true,
        mimeType: 'text/html');
    expect(data.toString().length, lessThan(_dataUrlBudget));
  });

  testWidgets('offline room fits in a Chromium data URL with all maps embedded', (tester) async {
    final html = (await tester.runAsync(buildWindowRoomDocument))!;
    final data = Uri.dataFromString(html, encoding: utf8, base64: true, mimeType: 'text/html');
    expect(data.toString().length, lessThan(_dataUrlBudget));
    expect(html, isNot(contains('<script src=')));
    // 20 张场景贴图＋支持作者里的微信赞赏码（reward-qrcode.webp）。
    final commands = (await tester.runAsync(buildWindowTextureCommands))!;
    expect(commands.length, greaterThan(1));
    expect(commands.every((c) => c.length < 200 * 1024), isTrue);
    expect('data:image/webp;base64,'.allMatches(commands.join()).length, 21);
    expect(html, isNot(contains('data:image/webp;base64,')));
  });

  testWidgets('failed account data retries in the house without a legacy toolbar', (tester) async {
    _FakeAdapter.failCharacters();
    await tester.pumpWidget(l10nApp(home: const CharacterListScreen()));
    await tester.pumpAndSettle();
    final l = l10nOf(tester);
    expect(find.text(l.loadFailedCheckServer), findsOneWidget);
    expect(find.byTooltip(l.toolboxTitle), findsNothing);
    _FakeAdapter.charactersResponse([]);
    await tester.tap(find.text(l.retry));
    await tester.pumpAndSettle();
    expect(find.byType(WindowHome), findsOneWidget);
  });
}

class _FakeAdapter implements HttpClientAdapter {
  static final _FakeAdapter instance = _FakeAdapter();

  ResponseBody Function(RequestOptions options)? _handler;

  static void reset() {
    instance._handler = null;
  }

  static void charactersResponse(
    List<Map<String, Object?>> chars, {
    List<Map<String, Object?>> groups = const [],
    VoidCallback? onFriendUpdate,
    VoidCallback? onFriendDelete,
  }) {
    instance._handler = (options) {
      if (options.uri.path == '/api/v1/chat/sessions') {
        return _jsonBody({'id': 7, 'character_id': 8}, 200);
      }
      if (options.uri.path == '/api/v1/chat/sessions/7/messages') {
        return _jsonBody({'messages': []}, 200);
      }
      if (options.uri.path == '/api/v1/auth/profile') {
        return _jsonBody({'id': 1, 'username': 'user', 'nickname': 'Reader'}, 200);
      }
      if (options.uri.path == '/api/v1/life-home/state') {
        return _jsonBody({
          'current_room': 'living',
          'rooms': [
            for (final id in ['living', 'bedroom', 'kitchen', 'bathroom'])
              {'id': id, 'name': id, 'furniture': []},
          ],
        }, 200);
      }
      if (options.uri.path == '/api/v1/characters') {
        return _jsonBody({'characters': chars}, 200);
      }
      if (options.method == 'PUT' && options.uri.path == '/api/v1/characters/8') {
        onFriendUpdate?.call();
        final current = chars.firstWhere((character) => character['id'] == 8);
        return _jsonBody({...current, ...options.data as Map<String, dynamic>}, 200);
      }
      if (options.method == 'DELETE' && options.uri.path == '/api/v1/characters/8') {
        onFriendDelete?.call();
        return _jsonBody({}, 200);
      }
      if (options.uri.path == '/api/v1/chat-groups') {
        return _jsonBody({'items': groups}, 200);
      }
      if (options.uri.path == '/api/v1/chat-groups/4' &&
          options.method == 'DELETE') {
        groups.removeWhere((group) => group['id'] == 4);
        return _jsonBody({}, 200);
      }
      if (options.uri.path == '/api/v1/chat-groups/4/messages') {
        return _jsonBody({'items': []}, 200);
      }
      return _jsonBody({'detail': 'not found'}, 404);
    };
  }

  static void failCharacters() {
    instance._handler = (options) {
      if (options.uri.path == '/api/v1/characters') {
        return _jsonBody({'detail': 'boom'}, 500);
      }
      return _jsonBody({'detail': 'not found'}, 404);
    };
  }

  static ResponseBody _jsonBody(Map<String, Object?> data, int status) =>
      ResponseBody.fromString(
        jsonEncode(data),
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final handler = _handler;
    if (handler != null) return handler(options);
    return _jsonBody({'detail': 'not found'}, 404);
  }
}
