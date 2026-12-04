import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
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
import 'package:ai_companion/widgets/character_calendar_faces.dart';
import 'package:ai_companion/features/chat/chat_screen.dart';
import 'package:ai_companion/features/chat/chat_letter_parts.dart';
import 'package:ai_companion/features/chat/chat_group_chat_screen.dart';
import 'package:ai_companion/features/settings/douyin_approvals_screen.dart';
import 'package:ai_companion/services/notification_destination.dart';
import 'package:ai_companion/features/home/character_list_screen.dart';
import 'package:ai_companion/features/home/window_home.dart';
import 'package:ai_companion/features/agent/agent_runs_screen.dart';
import 'package:ai_companion/features/diary/my_diary_screen.dart';
import 'package:ai_companion/features/home/pocket_phone_screen.dart';
import 'package:ai_companion/features/plugin/extensions_screen.dart';
import 'package:ai_companion/services/api_client.dart';
import 'package:ai_companion/theme/app_theme.dart';
import 'package:ai_companion/theme/skins/aegean/aegean_architects.dart';
import 'package:ai_companion/widgets/ai_avatar.dart';
import 'package:ai_companion/widgets/character_list_card.dart';
import 'package:ai_companion/widgets/empty_state.dart';
import 'package:ai_companion/widgets/group_list_card.dart';

/// Aurora Phase 2 B2 AI 好友列表测试：
/// GlassBar 顶栏、搜索过滤、Aurora 卡片 + 未读红点、FAB 创建、
/// EmptyState 空态/错误态、reduceMotion 入场直显。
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

  group('AppBar', () {
    testWidgets('title + menu + 右上角工具箱存在；无 FAB / 标题内无邮件图标',
        (tester) async {
      await tester.pumpWidget(l10nApp(home: const CharacterListScreen()));
      await tester.pumpAndSettle();

      final l10n = l10nOf(tester);
      expect(find.text(l10n.aiFriendTitle), findsOneWidget);
      expect(find.byTooltip(l10n.menu), findsOneWidget);
      // #16/#17：创建好友 FAB 已移除，改为右上角工具箱
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byTooltip(l10n.toolboxTitle), findsOneWidget);
      // 邮件/批准入口收进工具箱，标题栏不再常驻
      expect(find.byIcon(Icons.mail_outline), findsNothing);
      expect(find.byIcon(Icons.add), findsNothing);

      // 打开工具箱：织网已移阁楼望远镜（2026-12-01 二批），其余入口齐全
      await tester.tap(find.byTooltip(l10n.toolboxTitle));
      await tester.pumpAndSettle();
      expect(find.text(l10n.weaveLibraryTitle), findsNothing);
      expect(find.text(l10n.dyApprovalsTitle), findsOneWidget);
      expect(find.text(l10n.createFriend), findsOneWidget);
    });

    testWidgets('工具箱内点「创建好友」进入 CharacterEditScreen', (tester) async {
      await tester.pumpWidget(l10nApp(home: const CharacterListScreen()));
      await tester.pumpAndSettle();

      final l10n = l10nOf(tester);
      await tester.tap(find.byTooltip(l10n.toolboxTitle));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.createFriend).last);
      await tester.pumpAndSettle();
      expect(find.byType(CharacterEditScreen), findsOneWidget);
    });
  });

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

  testWidgets('letter draft keeps the same paper margin with or without the pen', (tester) async {
    final draft = LetterDraft();
    var discarded = 0;
    var sent = 0;
    Widget paper(bool active) => l10nApp(home: Scaffold(body: Align(
      alignment: Alignment.topRight,
      child: SizedBox(width: 300, child: LetterDraftBubble(
        draft: draft, active: active, busy: false,
        onEdit: () {}, onChanged: () {},
        onRemove: () => discarded++, onSend: () => sent++,
      )),
    )));
    await tester.pumpWidget(paper(true));
    final l10n = AppLocalizations.of(tester.element(find.byType(LetterDraftBubble)))!;
    final cancel = find.byTooltip(l10n.cancel);
    final input = find.byType(TextField);
    final pen = find.byTooltip(l10n.send);
    expect(tester.getCenter(cancel).dx, lessThan(tester.getRect(input).left));
    final activeInput = tester.getRect(input);
    final paperRight = tester.getRect(find.byType(LetterDraftBubble)).right;
    // 12 px page margin plus 11 px of internal text padding.
    expect(paperRight - activeInput.right, 23);
    expect(tester.getRect(pen).left, activeInput.right);
    await tester.tap(cancel);
    await tester.tap(pen);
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
    draft.dispose();
  });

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
    expect(find.byType(CharacterCalendarFaces), findsNothing);
    expect(find.text(l10n.memoryBook), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'New description');
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.save));
    await tester.pumpAndSettle();
    expect(saved?.appearance, 'New description');
    expect(find.text(l10n.save), findsNothing);
    await tester.tap(find.text(l10n.memoryBook));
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
            onMemoryEntry: (_) {},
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
    expect(tester.getTopLeft(find.text(l10n.charSettings)).dy,
        lessThan(tester.getTopLeft(find.text(l10n.appearance)).dy));

    Future<Finder> openEditor() async {
      await tester.tap(find.byTooltip(l10n.editFriend));
      await tester.pumpAndSettle();
      final editor = find.byType(CharacterEditScreen);
      expect(tester.widget<CharacterEditScreen>(editor).onPaper, isTrue);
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

  testWidgets('room fallback switches friends and opens destinations on a narrow phone',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    _FakeAdapter.charactersResponse([
      {'id': 1, 'name': 'Alpha', 'personality': 'p1'},
      {'id': 2, 'name': 'Beta', 'personality': 'p2'},
    ]);
    await tester.pumpWidget(l10nApp(
      home: const CharacterListScreen(asHome: true),
    ));
    await tester.pumpAndSettle();

    final l10n = l10nOf(tester);
    expect(find.text(l10n.windowHomeRead), findsOneWidget);
    expect(find.text(l10n.memoryBook), findsOneWidget);
    expect(find.text(l10n.aiLife), findsOneWidget);
    expect(find.byType(DropdownButton<int>), findsNothing);
    await tester.tap(find.text(l10n.windowHomeRead));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(SimpleDialog), matching: find.text('Beta')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChatScreen, 'Beta'), findsOneWidget);
    await tester.tapAt(const Offset(3, 300));
    await tester.pumpAndSettle();

    final book = find.text(l10n.memoryBook);
    await tester.ensureVisible(book);
    await tester.tap(book);
    await tester.pumpAndSettle();
    final bookIndex = find.byType(SimpleDialog);
    expect(find.text(l10n.memoryBookTitle('Beta')), findsOneWidget);
    for (final label in [
      l10n.memoryBook,
      l10n.diary,
      l10n.timeline,
      l10n.weaveLibraryTitle,
      l10n.lorebookTitle,
      l10n.worldFactsTitle,
      l10n.stateEmotionMemory,
      l10n.memoryTraceTitle,
      l10n.charSettings,
      l10n.editFriend,
    ]) {
      expect(find.descendant(of: bookIndex, matching: find.text(label)),
          findsOneWidget);
    }
    await tester.tapAt(const Offset(3, 300));
    await tester.pumpAndSettle();
    expect(bookIndex, findsNothing);

    final createFriend = find.text(l10n.createFriend);
    // 列表懒构建：上一步 ensureVisible(memoryBook) 已滚深，createFriend 可能未构建，
    // 用 scrollUntilVisible 反向滚回（-56＝向上）直到出现。
    await tester.scrollUntilVisible(createFriend, -56);
    await tester.pumpAndSettle();
    await tester.tap(createFriend);
    await tester.pumpAndSettle();
    expect(find.byType(CharacterEditScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(CharacterEditScreen))).pop();
    await tester.pumpAndSettle();


    final readLetter = find.text(l10n.windowHomeRead);
    // 列表在记录夹位置（深处），读信瓦片在顶部未被构建：先拖回顶部
    await tester.drag(find.byType(ListView).last, const Offset(0, 800));
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(tester.element(readLetter), alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(readLetter);
    await tester.pumpAndSettle();
    final letters = find.byType(SimpleDialog);
    expect(find.descendant(of: letters, matching: find.text('Alpha')), findsOneWidget);
    expect(find.descendant(of: letters, matching: find.text('Beta')), findsOneWidget);
    await tester.tap(find.descendant(of: letters, matching: find.text('Alpha')));
    await tester.pumpAndSettle();
    expect(tester.widget<ChatScreen>(find.byType(ChatScreen)).asLetter, isTrue);
    expect(find.descendant(of: find.byType(ChatScreen), matching: find.text('Alpha')), findsOneWidget);
    expect(find.descendant(of: find.byType(ChatScreen), matching: find.byType(BackButton)), findsNothing);
    await tester.tapAt(const Offset(3, 300));
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsNothing);

    // 回到列表顶部：后面原有步骤依赖相邻瓦片已构建（列表懒构建）
    await tester.drag(find.byType(ListView).last, const Offset(0, 600));
    await tester.pumpAndSettle();
    // 小手机瓦片在列表尾部：直接向下拖到底让它构建
    await tester.drag(find.byType(ListView).last, const Offset(0, -900));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -900));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.tabAiInteraction));
    await tester.pumpAndSettle();
    // 小手机主屏入场 stagger（2026-12-01）：显式走完再点图标，避免撞动画尾巴。
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text(l10n.dyApprovalsTitle), findsOneWidget);
    expect(find.text(l10n.roomSharedScreen), findsOneWidget);
    expect(find.descendant(
      of: find.byType(PocketPhoneScreen),
      matching: find.text(l10n.tabMoments),
    ), findsOneWidget);
    await tester.tap(find.text(l10n.groupTitle));
    await tester.pumpAndSettle();
    expect(find.text(l10n.noChats), findsOneWidget);
    expect(find.byTooltip(l10n.createGroup), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
    await tester.tapAt(const Offset(3, 300));
    await tester.pumpAndSettle();
    expect(find.byType(PocketPhoneScreen), findsOneWidget);
    await tester.tapAt(const Offset(3, 300));
    await tester.pumpAndSettle();
    expect(find.byType(PocketPhoneScreen), findsNothing);

    final editProfile = find.text(l10n.profileEditInfo);
    await tester.scrollUntilVisible(editProfile, -56);
    await tester.tap(editProfile);
    await tester.pumpAndSettle();
    expect(find.text(l10n.identityUpdate), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
    expect(find.widgetWithText(TextField, l10n.nickname), findsOneWidget);
    await tester.tapAt(const Offset(3, 300));
    await tester.pumpAndSettle();
    expect(find.text(l10n.identityUpdate), findsNothing);

    expect(find.text(l10n.homeTitle), findsNothing);
    for (final (label, id) in [
      (l10n.roomLiving, 'living'),
      (l10n.roomBedroom, 'bedroom'),
      (l10n.roomKitchen, 'kitchen'),
      (l10n.roomBathroom, 'bathroom'),
    ]) {
      final entry = find.text(label);
      await tester.scrollUntilVisible(entry, -56);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      final room = tester.widget<LifeRoom3DView>(find.byType(LifeRoom3DView));
      expect(room.roomId, id);
      final townDoor = find.text(l10n.roomTownDoor);
      if (id == 'living') {
        await tester.tap(townDoor);
        await tester.pumpAndSettle();
        expect(find.text(l10n.roomTownUnavailable), findsOneWidget);
        await tester.tap(find.text(l10n.close));
        await tester.pumpAndSettle();
        expect(find.byType(LifeRoom3DView), findsOneWidget);
      } else {
        expect(townDoor, findsNothing);
      }
      expect(find.byType(BackButton), findsNothing);
      await tester.tapAt(const Offset(3, 300));
      await tester.pumpAndSettle();
      expect(find.byType(LifeRoom3DView), findsNothing);
    }

    expect(tester.takeException(), isNull);
  });

  testWidgets('room fallback opens bedside journal and shelf entries', (tester) async {
    // 床头手账与书柜工具盒/记录夹（2026-11-29）：独立用例避免与长流程的滚动状态纠缠。
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    _FakeAdapter.charactersResponse([
      {'id': 1, 'name': 'Alpha', 'personality': 'p1'},
    ]);
    await tester.pumpWidget(l10nApp(
      home: const CharacterListScreen(asHome: true),
    ));
    await tester.pumpAndSettle();

    final l10n = l10nOf(tester);

    // 床头手账 → 我的空间两选（三批：我的状态移到化妆品热点）→ 我的日记卡片（容器）
    final journal = find.text(l10n.bedsideJournal);
    await tester.scrollUntilVisible(journal, -56);
    await tester.pumpAndSettle();
    await tester.tap(journal);
    await tester.pumpAndSettle();
    final mySpace = find.byType(SimpleDialog);
    expect(find.text(l10n.profileMySpace), findsOneWidget);
    for (final label in [
      l10n.myDiary,
      l10n.profileMyMemos,
    ]) {
      expect(find.descendant(of: mySpace, matching: find.text(label)),
          findsOneWidget);
    }
    expect(find.descendant(of: mySpace, matching: find.text(l10n.profileMyState)),
        findsNothing,
        reason: '三批：我的状态已移到化妆品热点，手账弹窗不再保留');
    await tester.tap(find.descendant(of: mySpace, matching: find.text(l10n.myDiary)));
    await tester.pumpAndSettle();
    expect(find.byType(MyDiaryScreen), findsOneWidget);
    // 我的日记在内嵌 Navigator 容器里，退出走根导航（等价系统返回关容器）
    Navigator.of(tester.element(find.byType(MyDiaryScreen)), rootNavigator: true).pop();
    await tester.pumpAndSettle();

    // 书柜工具盒 → 三选 → 扩展卡片（容器）
    final toolbox = find.text(l10n.shelfToolbox);
    await tester.scrollUntilVisible(toolbox, -56);
    await tester.pumpAndSettle();
    await tester.tap(toolbox);
    await tester.pumpAndSettle();
    final shelfBox = find.byType(SimpleDialog);
    for (final label in [
      l10n.extensions,
      l10n.mcpToolsTitle,
      l10n.channelSecretTitle,
    ]) {
      expect(find.descendant(of: shelfBox, matching: find.text(label)),
          findsOneWidget);
    }
    await tester.tap(find.descendant(of: shelfBox, matching: find.text(l10n.extensions)));
    await tester.pumpAndSettle();
    expect(find.byType(ExtensionsScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(ExtensionsScreen)), rootNavigator: true).pop();
    await tester.pumpAndSettle();

    // 书柜记录夹 → 代理运行卡片（纯卡片，返回箭头可用）
    final records = find.text(l10n.shelfRecords);
    await tester.scrollUntilVisible(records, -56);
    await tester.pumpAndSettle();
    await tester.tap(records);
    await tester.pumpAndSettle();
    expect(find.byType(AgentRunsScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(AgentRunsScreen)), rootNavigator: true).pop();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty desk opens creation and refreshes after a successful result',
      (tester) async {
    final characters = <Map<String, Object?>>[];
    _FakeAdapter.charactersResponse(characters);
    await tester.pumpWidget(l10nApp(
      home: const CharacterListScreen(asHome: true),
    ));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    expect(find.text(l10n.windowHomeRead), findsNothing);
    expect(find.text(l10n.memoryBook), findsNothing);
    await tester.tap(find.text(l10n.createFriend));
    await tester.pumpAndSettle();

    final form = find.byType(CharacterEditScreen);
    expect(form, findsOneWidget);
    characters.add({'id': 1, 'name': 'First friend', 'personality': ''});
    Navigator.of(tester.element(form)).pop(true);
    await tester.pumpAndSettle();

    expect(find.text('First friend'), findsNothing);
    expect(find.text(l10n.windowHomeRead), findsOneWidget);
    expect(find.text(l10n.memoryBook), findsOneWidget);
    await tester.tap(find.text(l10n.windowHomeRead));
    await tester.pumpAndSettle();
    expect(find.descendant(
        of: find.byType(SimpleDialog), matching: find.text('First friend')),
        findsOneWidget);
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
      home: const CharacterListScreen(asHome: true),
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

  testWidgets('offline living room embeds its procedural pets before the scene',
      (tester) async {
    final html = (await tester.runAsync(buildLifeRoomDocument))!;
    final petScript = html.indexOf('globalThis.createLifePetModels =');
    final roomScript = html.indexOf('const petModels = createLifePetModels(T)');
    expect(petScript, greaterThan(0));
    expect(roomScript, greaterThan(petScript));
    expect(html, isNot(contains('src="pets.js"')));
    final data = Uri.dataFromString(html, encoding: utf8, base64: true,
        mimeType: 'text/html');
    expect(data.toString().length, lessThan(2 * 1024 * 1024));
  });

  testWidgets('offline room fits in a Chromium data URL with all maps embedded', (tester) async {
    final html = (await tester.runAsync(buildWindowRoomDocument))!;
    final data = Uri.dataFromString(html, encoding: utf8, base64: true, mimeType: 'text/html');
    expect(data.toString().length, lessThan(2 * 1024 * 1024));
    expect(html, isNot(contains('<script src=')));
    expect('data:image/webp;base64,'.allMatches(html).length, 19);
  });

  group('Search', () {
    testWidgets('filters list by name', (tester) async {
      _FakeAdapter.charactersResponse([
        {'id': 1, 'name': 'Alpha', 'personality': 'p1'},
        {'id': 2, 'name': 'Beta', 'personality': 'p2'},
      ]);
      await tester.pumpWidget(l10nApp(home: const CharacterListScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Beta'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('searchField')), 'alp');
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Beta'), findsNothing);

      // 无匹配 → EmptyState 渲染 noMatchingFriend
      await tester.enterText(find.byKey(const Key('searchField')), 'zzz');
      await tester.pumpAndSettle();
      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.text(l10nOf(tester).noMatchingFriend), findsOneWidget);
    });
  });

  group('Empty / error state', () {
    testWidgets('empty list renders EmptyState with noAiFriend',
        (tester) async {
      _FakeAdapter.charactersResponse([]);
      await tester.pumpWidget(l10nApp(home: const CharacterListScreen()));
      await tester.pumpAndSettle();

      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.text(l10nOf(tester).noAiFriend), findsOneWidget);
    });

    testWidgets('load failure renders error EmptyState with retry',
        (tester) async {
      _FakeAdapter.failCharacters();
      await tester.pumpWidget(l10nApp(home: const CharacterListScreen()));
      await tester.pumpAndSettle();

      final l10n = l10nOf(tester);
      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.text(l10n.loadFailedCheckServer), findsOneWidget);
      expect(find.text(l10n.retry), findsOneWidget);
    });
  });

  group('CharacterListCard', () {
    AICharacter char(String name, {int id = 1}) => AICharacter(
          id: id,
          name: name,
          personality: 'kind and curious',
        );

    Widget cardHost(CharacterListCard card) => MaterialApp(
          home: Scaffold(
            body: Center(child: card),
          ),
        );

    testWidgets('renders name/subtitle and unread badge', (tester) async {
      await tester.pumpWidget(cardHost(CharacterListCard(
        character: char('Alpha'),
        unread: 3,
        onTap: () {},
        onLongPress: () {},
      )));
      await tester.pumpAndSettle();

      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('kind and curious'), findsOneWidget);
      expect(find.byKey(const Key('characterUnreadBadge')), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
    });

    testWidgets('no badge without unread; tap/long-press callbacks fire',
        (tester) async {
      var tapped = false;
      var longPressed = false;
      await tester.pumpWidget(cardHost(CharacterListCard(
        character: char('Alpha'),
        unread: null,
        onTap: () => tapped = true,
        onLongPress: () => longPressed = true,
      )));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('characterUnreadBadge')), findsNothing);

      await tester.tap(find.text('Alpha'));
      await tester.longPress(find.text('Alpha'));
      expect(tapped, isTrue);
      expect(longPressed, isTrue);
    });
  });

  group('好友列表卡片语言与未读角标（几何断言，代替真机肉眼）', () {
    AICharacter cardChar(String name, {int id = 1}) =>
        AICharacter(id: id, name: name, personality: 'kind and curious');

    CharacterListCard oneCard({int? unread}) => CharacterListCard(
          character: cardChar('Alpha'),
          unread: unread,
          onTap: () {},
          onLongPress: () {},
        );

    GroupListCard groupCard() => GroupListCard(
          name: 'ai一家',
          subtitle: 'Alpha、Beta',
          onTap: () {},
          onLongPress: () {},
        );

    /// 指定皮肤起一张卡列表。
    ///
    /// ⚠ theme 与 `SettingsProvider.skinId` **必须同时给**：卡片里的 `isAegean`
    /// 判定读的是 provider（`character_list_card.dart:46`），只给 theme 会静默走
    /// 非 aegean 分支 ⇒ 假绿。
    Future<Widget> skinApp(String skinId, List<Widget> cards) async {
      final settings = SettingsProvider();
      await settings.setSkinId(skinId);
      return MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
        ],
        child: MaterialApp(
          theme: AppTheme.light(0, skinId: skinId),
          locale: const Locale('zh'),
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            ...AppLocalizations.localizationsDelegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SizedBox(width: 360, child: Column(children: cards)),
          ),
        ),
      );
    }

    testWidgets('未读角标压在头像右上角（旧版它挤在正文与箭头之间）', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SizedBox(width: 360, child: oneCard(unread: 3))),
      ));
      await tester.pumpAndSettle();
      final avatar = tester.getRect(find.byType(AIAvatar));
      final badge = tester.getRect(find.byKey(const Key('characterUnreadBadge')));
      // 落在头像的右上角象限，并且不越出头像右缘
      expect(badge.center.dx, greaterThan(avatar.center.dx));
      expect(badge.center.dy, lessThan(avatar.center.dy));
      expect(badge.right, lessThanOrEqualTo(avatar.right + 0.5));
      // 角标必须在箭头左边：旧版它挂在正文之后、贴着箭头，读起来像正文的一部分
      final chevron = tester.getRect(find.byIcon(Icons.chevron_right));
      expect(badge.right, lessThan(chevron.left));
    });

    testWidgets('aegean：群卡与角色卡共用同一套卡片语言，且行高不再差 6.4px',
        (tester) async {
      await tester.pumpWidget(await skinApp('aegean', [oneCard(), groupCard()]));
      await tester.pumpAndSettle();
      // 旧版只有角色卡包金角框（1 个）⇒ 同一个列表两套语言
      expect(find.byType(AegeanCardFrame), findsNWidgets(2));
      expect(tester.getSize(find.byType(CharacterListCard)).height,
          closeTo(tester.getSize(find.byType(GroupListCard)).height, 0.5));
    });

    testWidgets('其它皮肤零变化：不加金角框，两类卡仍等高', (tester) async {
      await tester.pumpWidget(await skinApp('paper', [oneCard(), groupCard()]));
      await tester.pumpAndSettle();
      expect(find.byType(AegeanCardFrame), findsNothing);
      expect(tester.getSize(find.byType(CharacterListCard)).height,
          closeTo(tester.getSize(find.byType(GroupListCard)).height, 0.5));
    });
  });

  group('Character tap integration', () {
    testWidgets('tap card sets ChatProvider and pushes ChatScreen',
        (tester) async {
      _FakeAdapter.charactersResponse([
        {'id': 1, 'name': 'Alpha', 'personality': 'p1'},
        {'id': 2, 'name': 'Beta', 'personality': 'p2'},
      ]);
      final chat = ChatProvider();
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: chat),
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
          home: const CharacterListScreen(),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Beta'), findsOneWidget);

      await tester.tap(find.text('Alpha'));
      await tester.pumpAndSettle(); // 入场动画结束（此后无帧调度）
      await tester.pump(const Duration(milliseconds: 250)); // 推进 onTap 的 200ms 延迟，触发 push
      await tester.pumpAndSettle(); // 路由转场完成
      expect(chat.currentCharacter?.id, 1);
      expect(find.byType(ChatScreen), findsOneWidget);
    });
  });

  group('Toolbox', () {
    testWidgets('tooltip uses toolboxTitle; no FAB', (tester) async {
      _FakeAdapter.charactersResponse([]);
      await tester.pumpWidget(l10nApp(home: const CharacterListScreen()));
      await tester.pumpAndSettle();

      final l10n = l10nOf(tester);
      // #16：入口收敛到右上角工具箱，tooltip 为工具箱；不再有 FAB
      expect(find.byTooltip(l10n.toolboxTitle), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
    });
  });

  group('Entrance animation', () {
    testWidgets('reduceMotion=true: cards visible immediately, no stagger',
        (tester) async {
      _FakeAdapter.charactersResponse([
        {'id': 1, 'name': 'Alpha', 'personality': 'p1'},
        {'id': 2, 'name': 'Beta', 'personality': 'p2'},
      ]);
      final s = SettingsProvider();
      await s.setReduceMotion(true);
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => ChatProvider()),
          ChangeNotifierProvider.value(value: s),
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
          home: const CharacterListScreen(),
        ),
      ));
      // 只 pump 少量帧（不给错峰计时器时间），reduceMotion 下应直接渲染完成
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Beta'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('default: cards appear with stagger (2nd item delayed)',
        (tester) async {
      _FakeAdapter.charactersResponse([
        {'id': 1, 'name': 'Alpha', 'personality': 'p1'},
        {'id': 2, 'name': 'Beta', 'personality': 'p2'},
      ]);
      await tester.pumpWidget(l10nApp(home: const CharacterListScreen()));
      await tester.pump(); // 首帧
      await tester.pump(const Duration(milliseconds: 10));

      // 第一项（0ms 延迟）已入场，第二项（50ms 延迟）仍在等待
      final betaOpacity = tester.widget<AnimatedOpacity>(
        find
            .ancestor(
              of: find.text('Beta'),
              matching: find.byType(AnimatedOpacity),
            )
            .first,
      );
      expect(betaOpacity.opacity, 0);
      expect(find.text('Alpha'), findsOneWidget);

      await tester.pumpAndSettle();
      expect(find.text('Beta'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}

/// Dio HttpClientAdapter 桩：按 path 返回固定 JSON（不产生真实网络请求）。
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
