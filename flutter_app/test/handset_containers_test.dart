// 收纳盒入卡片的静态守卫（2026-11-30）。
//
// 背景：收纳盒（HomeDrawer）经 showRoomObject 打开时漏传 handset: true，
// 导致 12 个设置子页实际以根导航器全屏打开，与「功能性 UI 不占满全屏」的拍板不一致。
// 这条守卫钉住三件事：
// ① 收纳盒卡片必须传 handset: true；
// ② 12 个设置页必须接受 inHandset 并在内嵌时隐藏自带返回箭头；
// ③ 卡片内没有命名路由表，配对码／重跑向导必须走根导航器。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _settings = <String>[
  'lib/features/phone/phone_perception_screen.dart',
  'lib/features/settings/dnd_settings_screen.dart',
  'lib/features/settings/appearance_screen.dart',
  'lib/features/settings/account_admin_screen.dart',
  'lib/features/settings/account_linking_screen.dart',
  'lib/features/settings/permission_admin_screen.dart',
  'lib/features/settings/api_config_screen.dart',
  'lib/features/settings/context_budget_screen.dart',
  'lib/features/settings/backup_screen.dart',
  'lib/features/settings/update_announcement_screen.dart',
  'lib/features/settings/support_screen.dart',
  'lib/features/auth/user_agreement_screen.dart',
];

/// 好友资料页（ProfileScreen）内的 4 个子页：跟着 `inRoom` 传入 inHandset。
const _profileSubPages = <String>[
  'lib/features/state/user_visual_state_screen.dart',
  'lib/features/character/relationship_screen.dart',
  'lib/features/diary/my_diary_screen.dart',
  'lib/features/diary/my_memos_screen.dart',
];

String _read(String rel) => File(rel).readAsStringSync();

void main() {
  test('收纳盒卡片必须走 handset（否则子页在根导航器全屏打开）', () {
    final src = _read('lib/features/home/character_list_screen.dart');
    final drawerCall = RegExp(
      r'showRoomObject\(\s*context,\s*paper:\s*false,\s*handset:\s*true,\s*builder:\s*\(context\)\s*=>\s*HomeDrawer\(',
      dotAll: true,
    );
    expect(drawerCall.hasMatch(src), isTrue,
        reason: '收纳盒的 showRoomObject 必须传 handset: true');
  });

  test('12 个收纳盒设置页都接受 inHandset 并隐藏自带返回箭头', () {
    for (final rel in _settings) {
      final src = _read(rel);
      expect(src.contains('this.inHandset = false'), isTrue,
          reason: '$rel 缺少 inHandset 参数');
      expect(src.contains('final bool inHandset;'), isTrue,
          reason: '$rel 缺少 inHandset 字段');
      expect(RegExp(r'automaticallyImplyLeading:\s*!(widget\.)?inHandset')
          .hasMatch(src), isTrue,
          reason: '$rel 的 AppBar 未按 inHandset 关闭返回箭头');
    }
  });

  test('卡片内没有命名路由：配对码与重跑向导走根导航器', () {
    final src = _read('lib/widgets/home_drawer.dart');
    expect(
        RegExp(r"Navigator\.of\(context, rootNavigator: true\)\s*\.?\s*\n?\s*pushNamed\('/pair-server'\)",
                dotAll: true)
            .hasMatch(src) ||
            src.contains('rootNavigator: true') &&
                src.contains("pushNamed('/pair-server')"),
        isTrue,
        reason: '配对码页在卡片内没有命名路由，必须走根导航器');
    expect(src.contains('rootNavigator'), isTrue);
  });

  test('编辑资料走身份证卡，原资料页三入口移到化妆品热点', () {
    final home = _read('lib/features/home/character_list_screen.dart');
    final identityCard = RegExp(
      r'onProfile:.*?showRoomObject\(\s*context,\s*paper:\s*true,\s*handset:\s*false,.*?const IdentityCardScreen\(\)',
      dotAll: true,
    );
    expect(identityCard.hasMatch(home), isTrue,
        reason: '无场景时保留可用的资料入口');
    final scene = _read('assets/window_home/room.js');
    final html = _read('assets/window_home/room.html');
    final bridge = _read('lib/features/home/window_home.dart');
    expect(html, contains('<form id="identity-face"'));
    expect(scene, contains('projectSurface(identityForm, idcard'));
    expect(scene, contains('send("profile:save:"'));
    expect(bridge, contains("const path = '/api/v1/auth/profile'"));
    expect(bridge, isNot(contains("case 'profile':")));
    for (final label in const ['PersonalBioScreen', 'UserVisualStateScreen', 'RelationshipScreen']) {
      expect(home.contains(label), isTrue,
          reason: '化妆品热点缺少入口 $label');
    }

    final profile = _read('lib/features/home/profile_screen.dart');
    for (final cls in const [
      'UserVisualStateScreen',
      'RelationshipScreen',
      'MyDiaryScreen',
      'MyMemosScreen',
    ]) {
      expect(
          RegExp(r'\b' + cls + r'\(inHandset: widget\.inRoom\)').hasMatch(profile),
          isTrue,
          reason: 'ProfileScreen 应以 inHandset: widget.inRoom 打开 $cls');
    }

    for (final rel in _profileSubPages) {
      final src = _read(rel);
      expect(src.contains('this.inHandset = false'), isTrue,
          reason: '$rel 缺少 inHandset 参数');
      expect(RegExp(r'automaticallyImplyLeading:\s*!(widget\.)?inHandset')
          .hasMatch(src), isTrue,
          reason: '$rel 的 AppBar 未按 inHandset 关闭返回箭头');
    }
  });

  test('卡片栈内下钻的 5 处调用不漏传 inHandset', () {
    // 好友详情（信纸背面）内的三个子页：都在卡片栈里，不该再画自己的返回箭头
    final detail = _read('lib/features/character/character_detail_screen.dart');
    for (final cls in const [
      'LifeHomeScreen',
      'MemoryBookScreen',
    ]) {
      expect(RegExp(r'\b' + cls + r'\([\s\S]{0,200}?inHandset: true').hasMatch(detail),
          isTrue,
          reason: '好友详情打开 $cls 时应传 inHandset: true');
    }
    expect(RegExp(r'WeaveLibraryScreen\([\s\S]{0,120}?inHandset: true')
        .hasMatch(detail), isTrue,
        reason: '好友详情打开织库时应传 inHandset: true');

    // 群列表（小手机内）与微信内群聊
    expect(
        RegExp(r'ChatGroupChatScreen\([\s\S]{0,160}?inHandset: true')
            .hasMatch(_read('lib/features/home/character_list_screen.dart')),
        isTrue,
        reason: '小手机群列表打开群聊时应传 inHandset: true');
    expect(
        RegExp(r'ChatGroupChatScreen\([\s\S]{0,200}?inHandset: true')
            .hasMatch(_read('lib/features/phone/phone_wechat_home.dart')),
        isTrue,
        reason: '微信内群聊应传 inHandset: true');

    // 收纳盒的资料入口：已在卡内，用 inRoom 语义隐藏返回箭头
    expect(
        _read('lib/widgets/home_drawer.dart')
            .contains('ProfileScreen(inRoom: true)'),
        isTrue,
        reason: '收纳盒的资料入口应传 inRoom: true');
    expect(
        _read('lib/features/settings/account_admin_screen.dart')
            .contains('AccountLinkingScreen(inHandset: true)'),
        isTrue,
        reason: '账号管理打开账号关联时应传 inHandset: true');
  });

  test('三级页：卡片内子页都接受 inHandset，且父页下钻时传参', () {
    const level3 = <String>[
      'lib/features/character/agent_mind_screen.dart',
      'lib/features/agent/agent_runs_screen.dart',
      'lib/features/chat/archive_screen.dart',
      'lib/features/character/character_settings_screen.dart',
      'lib/features/diary/diary_screen.dart',
      'lib/features/memory/emotion_memory_screen.dart',
      'lib/features/game/game_achievements_screen.dart',
      'lib/features/game/game_content_screen.dart',
      'lib/features/game/game_history_screen.dart',
      'lib/features/game/game_room_screen.dart',
      'lib/features/life/life_artifacts_screen.dart',
      'lib/features/life/life_browsing_screen.dart',
      'lib/features/life/life_profile_screen.dart',
      'lib/features/life/life_timeline_screen.dart',
      'lib/features/memory/memory_detail_screen.dart',
      'lib/features/diary/my_diary_edit_screen.dart',
      'lib/features/phone/phone_pet_screen.dart',
      'lib/features/state/state_history_screen.dart',
      'lib/features/memory/timeline_screen.dart',
      'lib/features/state/visual_state_screen.dart',
      'lib/features/weave/weave_canvas_screen.dart',
      'lib/features/phone/phone_wechat_home.dart',
    ];
    for (final rel in level3) {
      final src = _read(rel);
      expect(src.contains('this.inHandset = false'), isTrue,
          reason: '$rel 缺少 inHandset 参数');
    }

    // 父页下钻必须传参（否则子页在卡内仍会画自己的返回箭头）
    const wiring = <String, String>{
      'lib/features/character/character_detail_screen.dart': '好友详情',
      'lib/features/life/life_home_screen.dart': 'AI 生活',
      'lib/features/game/game_console_screen.dart': '游戏机',
      'lib/features/memory/memory_book_screen.dart': '记忆本',
      'lib/features/state/visual_state_screen.dart': '八维状态',
      'lib/features/phone/phone_desktop_view.dart': '小手机桌面',
      'lib/features/phone/app_browser.dart': '手机浏览器',
      'lib/features/weave/weave_library_screen.dart': '织库',
      'lib/features/diary/my_diary_screen.dart': '我的日记',
    };
    for (final e in wiring.entries) {
      expect(_read(e.key).contains('inHandset: true'), isTrue,
          reason: '${e.value} 下钻子页时应传 inHandset: true');
    }
  });

  test('全屏缺口：主页抽屉改开卡片、信件卡带嵌套栈、角色设置卡可下钻', () {
    // ① 主页抽屉是覆盖层，没有卡片容器：overlay 版本必须改开房间卡片，
    //    否则 14 个设置入口都会落到根导航器全屏。
    final drawer = _read('lib/widgets/home_drawer.dart');
    expect(
        drawer.contains(
            'showRoomObject(context, paper: false, handset: true, builder: builder)'),
        isTrue,
        reason: 'section == null（主页抽屉）时必须改开房间卡片');
    final inHandsetCalls = RegExp(
            r'openPage\(\(_\) => const \w+Screen\(inHandset: true\)\)')
        .allMatches(drawer)
        .length;
    expect(inHandsetCalls, 14,
        reason: '抽屉里 14 个设置入口都要传 inHandset: true（卡内不画返回箭头）');
    expect(drawer.contains('ProfileScreen(inRoom: true)'), isTrue,
        reason: '资料入口应复用 inRoom 语义并走 openPage');

    // ② 信件卡（paper: true）必须带 handset：好友详情是内嵌渲染在信纸背面的，
    //    没有嵌套栈时它内部的 14 处 push 会全部落到根导航器（全屏）。
    final home = _read('lib/features/home/character_list_screen.dart');
    final letterCards =
        RegExp(r'paper: true,\s*handset: true').allMatches(home).length;
    expect(letterCards, greaterThanOrEqualTo(2),
        reason: '两处信件卡（通知直达 / 窗边去信）都必须传 handset: true');

    // ③ 角色设置卡要带嵌套栈（它有三个二级页），二级页各自接受 inHandset。
    expect(
        RegExp(r'CharacterSettingsScreen\([\s\S]{0,140}?\), true\)')
            .hasMatch(home),
        isTrue,
        reason: '角色设置卡必须 nested: true，否则设定集／世界观／记忆轨迹会全屏');
    for (final rel in const [
      'lib/features/character/lorebook_screen.dart',
      'lib/features/character/world_settings_screen.dart',
      'lib/features/character/memory_trace_screen.dart',
    ]) {
      final src = _read(rel);
      expect(src.contains('this.inHandset = false'), isTrue,
          reason: '$rel 缺少 inHandset 参数');
      expect(RegExp(r'automaticallyImplyLeading:\s*!widget\.inHandset')
          .hasMatch(src), isTrue,
          reason: '$rel 的 AppBar 未按 inHandset 关闭返回箭头');
    }
    for (final rel in const [
      'lib/features/character/settings_sections_daily.dart',
      'lib/features/character/settings_sections_social.dart',
    ]) {
      expect(_read(rel).contains('inHandset: true'), isTrue,
          reason: '$rel 下钻设置子页时应传 inHandset: true');
    }
  });

  test('复查：菜单入口不分叉、卡内页与插件的下钻不漏传', () {
    final home = _read('lib/features/home/character_list_screen.dart');
    // 「更多」菜单里的审批不再按房间态分叉——分叉的 else 会 push 到根导航器。
    expect(home.contains('if (inRoom) {'), isFalse,
        reason: '审批入口不应再按 inRoom 分叉到根导航器');
    expect(
        RegExp(r'WeaveLibraryScreen\([\s\S]{0,90}?inHandset: true')
            .allMatches(home)
            .length,
        greaterThanOrEqualTo(1),
        reason: '织网入口已移阁楼望远镜，列表仅记忆本条目保留且传 inHandset');
    expect(home.contains('AgentRunsScreen(inHandset: true)'), isTrue,
        reason: '书柜记录夹是卡片根页，应隐藏自带返回箭头');

    // 好友详情里的「AI 生活」入口
    expect(
        RegExp(r'LifeHomeScreen\([\s\S]{0,160}?inHandset: true').hasMatch(
            _read('lib/features/character/character_detail_screen.dart')),
        isTrue,
        reason: '好友详情打开 AI 生活时应传 inHandset: true');

    // 记忆详情递归打开关联记忆时继承容器状态；织网详情里的记忆详情固定在卡内
    expect(
        _read('lib/features/memory/memory_detail_screen.dart')
            .contains('inHandset: widget.inHandset'),
        isTrue,
        reason: '记忆详情里打开关联记忆应继承 inHandset');
    expect(
        _read('lib/widgets/weave_detail_sheet.dart')
            .contains('MemoryDetailScreen(memory: _toMemory(m), inHandset: true)'),
        isTrue,
        reason: '织网详情里打开记忆详情应传 inHandset: true');

    // 插件 webview 的站内白名单跳转
    final webview = _read('lib/features/plugin/plugin_webview_screen.dart');
    expect(webview.contains('ExtensionsScreen(inHandset: true)'), isTrue,
        reason: '插件页内跳扩展应传 inHandset: true');
    expect(webview.contains('ProfileScreen(inRoom: true)'), isTrue,
        reason: '插件页内跳资料应传 inRoom: true');
    expect(webview.contains('ChatScreen(inHandset: true)'), isTrue,
        reason: '插件页内跳聊天应传 inHandset: true');

    // 工具盒与插件链路：MCP 工具 / 渠道密钥 / 聊天都改成卡内呈现
    expect(home.contains('MCPToolsScreen(inHandset: true)'), isTrue,
        reason: '书柜工具盒的 MCP 工具是卡片根页，应隐藏返回箭头');
    expect(home.contains('WechatBridgeSecretScreen(inHandset: true)'), isTrue,
        reason: '书柜工具盒的渠道密钥是卡片根页，应隐藏返回箭头');
    expect(
        _read('lib/features/plugin/extensions_screen.dart')
            .contains('MCPToolsScreen(inHandset: true)'),
        isTrue,
        reason: '扩展页内跳 MCP 工具应传 inHandset: true');
    expect(
        _read('lib/features/plugin/plugin_card.dart')
            .contains('WechatBridgeSecretScreen(inHandset: true)'),
        isTrue,
        reason: '插件卡内跳渠道密钥应传 inHandset: true');
  });

  test('记忆本近景：独立纸张翻到左页，右页原位阅读', () {
    // ① 场景：点记忆本直接拉近镜头（不再发 memory 让 Flutter 弹窗），
    //    书本为新建模，且按「暂时不贴图」只用纯色材质。
    final room = _read('assets/window_home/room.js');
    expect(room.contains('book: [['), isTrue, reason: '缺少书本近景机位 poses.book');
    expect(RegExp(r'if \(key === "memory"\) \{\s*go\("book"\);').hasMatch(room),
        isTrue, reason: '点记忆本应 go("book") 拉近镜头');
    final build = RegExp(r'function buildBook\(parent, scale(?:, [^)]*)?\) \{[\s\S]*?\n    \}')
        .firstMatch(room)?.group(0);
    expect(build, isNotNull, reason: '缺少书本建模函数 buildBook');
    expect(build!.contains('texture('), isFalse,
        reason: '书本暂时不贴图，buildBook 内不得加载贴图');
    expect(room.contains('turningLeaf.side = T.DoubleSide'), isTrue);
    expect(room.contains('shapeBookLeaf(bookFlip.forward'), isTrue);
    expect(room.contains('bookLeafMesh.castShadow = false'), isTrue);
    expect(room.contains('send("memory:"'), isFalse);
    expect(room.contains('model.localToWorld'), isTrue);
    expect(room.contains('const albumModel = buildBook(album, albumScale, albumCloth, albumHinge)'), isTrue);
    expect(room.contains('album: [album,'), isTrue);
    expect(room.contains('album.position.x = x;'), isTrue);
    expect(room.contains('poseAlbum(mode === "album" ? u : 1 - u)'), isTrue);
    expect(room.contains('V(0.25, 0.058, -0.025)'), isTrue,
        reason: '读内容时，机位以新右页为中心');
    expect(room.contains('place(bookIndex, leftPage)'), isTrue);
    expect(room.contains('page: normalize(rightPage)'), isTrue);
    expect(room.contains('send("book:view:" + view)'), isTrue);
    expect(room.contains('place(bookBookmarks, bookmarkBounds)'), isTrue);
    expect(room.contains('renderer.shadowMap.autoUpdate = false'), isTrue);
    expect(room.contains('camera.up.copy(m.upFrom).lerp(m.upTo, t)'), isTrue);

    final window = _read('lib/features/home/window_home.dart');
    expect(window.contains("event.startsWith('book:view:')"), isTrue);
    expect(window.contains('sender.id == layout.friend'), isTrue);
    expect(window.contains('BookPageOverlay('), isTrue);
    final overlay = _read('lib/features/home/book_page_overlay.dart');
    for (final screen in ['MemoryBookScreen', 'DiaryScreen',
        'TimelineScreen', 'EmotionMemoryScreen']) {
      expect(overlay.contains('$screen('), isTrue);
    }
    expect(overlay.contains('AlbumScreen(characterId: id, onPaper: true)'), isTrue);
    final diary = _read('lib/features/diary/diary_screen.dart');
    expect(diary.contains('inlineSelection: true'), isTrue);
    expect(diary.indexOf('await _api.getPrivacyStatus'),
        lessThan(diary.indexOf('await _api.getDiary(')));
    expect(window.contains("'memoryEntries':"), isTrue);

    // ④ 卡片开着时锁场景输入；点卡片外由场景报 card:dismiss 关键，书本不收起。
    //    2026-12-01 起该机制下沉到 showRoomObject（RoomCardGate），覆盖全部房间卡片，
    //    不再只给记忆本单独接线。
    expect(room.contains('window.roomInput = (enabled)'), isTrue);
    expect(room.contains('send("card:dismiss")'), isTrue);
    final gate = _read('lib/features/home/room_object_route.dart');
    expect(gate.contains('class RoomCardGate'), isTrue,
        reason: '所有房间卡片统一经闸门锁场景/关键，不只记忆本');
    expect(gate.contains('RoomCardGate._dismissers.add(dismiss)'), isTrue,
        reason: 'showRoomObject 开卡必须登记关闭器');
    expect(gate.contains('RoomCardGate._dismissers.remove(dismiss)'), isTrue,
        reason: '关卡（含遮罩/返回关闭）必须注销关闭器并解锁场景');
    expect(gate.contains('current.isCurrent'), isTrue,
        reason: '只关最上层卡片，卡片上再压的全屏页不能被误关');
    expect(window.contains('RoomCardGate.attach(_roomLock)'), isTrue);
    expect(window.contains('RoomCardGate.detach(_roomLock)'), isTrue);
    expect(window.contains("event == 'card:dismiss'"), isTrue);
    expect(window.contains('RoomCardGate.dismissTop()'), isTrue);
    expect(
        RegExp(r"if \(event == 'card:dismiss'\)[\s\S]{0,120}?if \(_busy \|\| !_visible \|\| _background\) return;")
            .hasMatch(window),
        isTrue,
        reason: 'card:dismiss 必须在忙闸之前处理，否则卡片开着时收不到');
  });

  test('创建好友从读信近景进入纸张、信封和印章流程', () {
    final room = _read('assets/window_home/room.js');
    // ① 入口是笔墨物件：anchor 保留，闸改 letters 近景（2026-12-01 二批）。
    expect(room.contains('createFriend: [writing'), isTrue,
        reason: '创建好友应是笔墨物件独立热点');
    expect(room.contains('go("draft");'), isTrue);
    expect(room.contains('buildRoomDraft(T, foregroundScene'), isTrue);
    final draft = _read('assets/window_home/draft.js');
    expect(draft.contains('flap.rotation.x = Math.PI * close'), isTrue);
    expect(draft.contains('paper.position.set'), isTrue);
    expect(draft.contains('imprint.visible = waxSet'), isTrue);
    expect(room.contains('const desktopEnvelope = envelopeTemplate.clone()'), isTrue);
    expect(draft.contains('const envelope = envelopeTemplate.clone()'), isTrue);
    expect(draft.contains('new T.ExtrudeGeometry(shape'), isTrue);
    final overlay = _read('lib/features/home/letter_draft_overlay.dart');
    expect(overlay.contains("phase == 'sealed' && _step == _Step.stamping"), isTrue);
    expect(overlay.contains('stampLetter()'), isTrue);
    expect(room.contains('isCreate ? mode === "letters" && !transition'), isTrue,
        reason: '笔墨标签只在 letters 近景可见');
    expect(room.contains('"mirror", "letters", "attic"].includes(next)'), isTrue,
        reason: 'letters/attic 近景标签须可操作');
    expect(room.contains('create.className = "letter-create"'), isFalse,
        reason: '读信面板末尾的创建好友虚线按钮应移除');
    final html = _read('assets/window_home/room.html');
    expect(html.contains('#letter-choices button.letter-create'), isFalse);
    // ② 笔墨摆在信封堆左上角外侧；letters 拾取只留信封。
    expect(room.contains('const writing = group(desk, -0.67, 0.797, 0.25)'), isTrue);
    expect(room.contains('ray.intersectObject(writing, true).length'), isTrue,
        reason: 'letters 近景点笔墨物件也进创建好友');
    // ③ 椅背立柱顶端取样顶圈中心线、底端插座板，上下接实不留缝。
    expect(room.contains('const hoopSamples'), isTrue);
    expect(room.contains('[x, 0.44, 0.17]'), isTrue, reason: '立柱底端插进座板');
    expect(room.contains('[top.x, top.y, top.z]'), isTrue, reason: '立柱顶端落在顶圈上');
    expect(room.contains('[x, 0.95 - 0.1 * Math.abs(x), 0.225]'), isFalse,
        reason: '旧的悬空立柱顶端不得回潮');
  });

  test('茶杯近景：水汽条目＋三茶包切 tab，点空白回桌边', () {
    final room = _read('assets/window_home/room.js');
    // ① 点 AI 生活拉近到茶杯机位，不再直接发 life 弹窗。
    expect(room.contains('cup: [['), isTrue, reason: '缺少茶杯近景机位 poses.cup');
    expect(RegExp(r'if \(key === "life"\) \{[\s\S]{0,120}?go\("cup"\);').hasMatch(room),
        isTrue, reason: '点 AI 生活应 go("cup") 拉近镜头');
    // ② 碟子加宽明显；红茶包倚杯，绿茶包与荞麦茶包摆在碟前桌面。
    expect(room.contains('[0.105, 0.016]'), isTrue, reason: '碟子外圈应加宽');
    for (final key in ['timeline', 'profile', 'artifacts']) {
      expect(room.contains('buildTeaBag("$key"'), isTrue, reason: '缺少茶包 $key');
    }
    expect(room.contains('buildTeaBag("timeline", 0x7a4030, 0, 0.022, 0.082'), isTrue,
        reason: '红茶包搁碟上倚杯壁');
    expect(room.contains('buildTeaBag("profile", 0x5d7a4a, -0.06, -0.0007, 0.136'), isTrue,
        reason: '绿茶包应平放在碟子前方的左侧');
    expect(room.contains('buildTeaBag("artifacts", 0x9a7b4f, 0.05, 0.0022, 0.13'), isTrue,
        reason: '荞麦茶包平放碟旁桌面');
    // ③ 水汽＝程序化噪声 shader（零新增贴图），仅近景可见且持续上漂。
    final steam = RegExp(r'const steam = group\(cup[\s\S]*?steam\.visible = false;')
        .firstMatch(room)?.group(0);
    expect(steam, isNotNull, reason: '缺少水汽建模');
    expect(steam!.contains('texture('), isFalse, reason: '水汽不得新增贴图资产');
    expect(steam.contains('new T.ShaderMaterial'), isTrue);
    expect(room.contains('if (transition || foldTurn || bookFlip || draft.moving || !cfg.still) invalidate();'), isTrue,
        reason: '常态水汽也飘，需持续动画');
    expect(room.contains('steam.visible = true'), isTrue,
        reason: '未进近景时水汽仍可见');
    expect(room.contains('mode === "cup" ? 1 : 0.35'), isTrue,
        reason: '常态水汽上升更慢');
    expect(room.contains('!transition && !inputLocked'), isTrue,
        reason: '卡片开着时水汽覆盖层让位，点空白才能关卡片');
    // ④b 气泡卡片轮播：球面衰减＋起伏，聚焦放大不透明度封顶 0.75。
    expect(room.contains('function layoutSteam('), isTrue);
    expect(room.contains('steam-card'), isTrue);
    expect(room.contains('steamFocus'), isTrue);
    expect(room.contains('to = 0.75'), isTrue, reason: '聚焦卡不透明度封顶 75%');
    expect(room.contains('const fade = Math.max(0, 1 - d * d)'), isTrue,
        reason: '上下端球面衰减到看不见');
    expect(room.contains('hw = 0.185'), isTrue,
        reason: '水汽条目区加宽，兜得住气泡卡片');
    expect(room.contains('projectedRight - projectedLeft, w * 0.64'), isTrue,
        reason: '未展开的摘要限制为 64% 屏宽');
    expect(room.contains('to = fade * 0.95'), isTrue,
        reason: '常态气泡白天更实、看得清');
    expect(room.contains('steamScrollTarget = Math.max(0, Math.min('), isTrue,
        reason: '气泡滚动两端都要夹紧，不能一边无上限');
    // ④ 覆盖层条目按当前茶包 tab 展示，点条目在同一个泡泡中变形展开。
    final html = _read('assets/window_home/room.html');
    expect(html.contains('id="cup-steam"'), isTrue);
    expect(html.contains('.steam-card.is-open'), isTrue);
    expect(html.contains('grid-template-rows: 1fr'), isTrue);
    expect(html.contains('.steam-card.is-open .steam-detail-body'), isTrue);
    expect(room.contains('setSteamFocus(steamFocus === index ? -1 : index)'), isTrue);
    expect(room.contains('details.inert = !expanded'), isTrue);
    expect(room.contains('text.textContent = entry.body'), isTrue);
    expect(html.contains('background: #ffffffd9'), isTrue,
        reason: '白天泡泡底色更实，保证对比度');
    expect(room.contains('send("life:" + activeTea)'), isFalse);
    expect(room.contains('function renderSteam()'), isTrue);
    // ⑤ 点茶包本地切 tab；水汽区不收起；点别处回桌边（book 死分支一并修）。
    final pointerModes = RegExp(r'!\[([^\n]+)\]\.includes\(mode\)').allMatches(room);
    expect(pointerModes.any((match) {
      final modes = match.group(1)!.split(', ');
      return modes.contains('"book"') &&
          modes.contains('"album"') &&
          modes.contains('"cup"');
    }), isTrue, reason: '三种近景都须处理点空白返回');
    expect(room.contains('if (mode === "cup") {'), isTrue);
    expect(room.contains('activeTea = key;'), isTrue);
    // ⑥ Flutter：桥只发送条目正文与元数据。
    final window = _read('lib/features/home/window_home.dart');
    expect(window.contains("event.startsWith('life:')"), isFalse);
    expect(window.contains("'lifeEntries':"), isTrue);
    expect(window.contains("case 'life':"), isFalse,
        reason: '茶杯近景接管后不应再保留旧的 life 弹窗事件');
    final life = _read('lib/features/life/life_home_screen.dart');
    expect(life.contains('initialIndex: initialTab.clamp(0, 2)'), isTrue);
    final home = _read('lib/features/home/character_list_screen.dart');
    expect(home.contains('_openLifeTab'), isFalse);
    expect(home.contains("text(item['content_text'])"), isTrue);
    expect(home.contains("text(item['description'])"), isTrue);
    expect(home.contains('lifeEmpty:'), isTrue);
  });

  test('连接补光移除：夜雾随环境衰减、雾柱下窄上宽带破形', () {
    final room = _read('assets/window_home/room.js');
    // ① 连接近景不再加补光光源（地址字自发光已够），LED 微光保留。
    expect(room.contains('routerFill'), isFalse,
        reason: '为看清而加的 routerFill 补光应移除');
    expect(room.contains('panelGlow.visible = next === "router"'), isTrue);
    // ② 水汽 shader 不吃场景光：夜间靠 uDim 衰减＋偏冷，白天恢复。
    expect(room.contains('uDim: { value: 1 }'), isTrue);
    expect(room.contains('data.night ? 0.35 : 1.0'), isTrue,
        reason: 'roomConfigure 需按夜间拨 uDim');
    expect(room.contains('(0.45+0.55*uDim)'), isTrue);
    // ③ 雾柱下窄上宽＋噪声破形，不得回潮成规整常宽柱。
    expect(room.contains('mix(0.16,0.40,vUv.y)'), isTrue);
    expect(room.contains('float sway='), isTrue);
    expect(room.contains('smoothstep(0.0,0.25,vUv.x)*smoothstep(1.0,0.75,vUv.x)'),
        isFalse, reason: '旧的常宽柱遮罩不得回潮');
    expect(room.contains('float half='), isFalse,
        reason: 'half 是 GLSL 保留字，曾致雾 shader 编译失败整片不画');
  });

  test('房间态沉浸：移除顶部好友下拉与底栏', () {
    final home = _read('lib/features/home/character_list_screen.dart');
    expect(RegExp(r'appBar: showRoom\s*\? null\s*:\s*AppBar').hasMatch(home),
        isTrue, reason: '房间态去顶栏，好友列表保留顶栏');
    expect(home.contains('DropdownButtonHideUnderline'), isFalse);
    expect(home.contains('_deskFriendId = characterId'), isTrue,
        reason: '从信封选择角色后，桌边角色随之切换');
    final shell = _read('lib/features/home/home_screen.dart');
    expect(shell.contains('bottomNavigationBar: HomeBottomBar'), isFalse,
        reason: '底部主页/朋友圈白条移除，靠左右滑切换');
  });

  test('小手机主屏现代化：状态栏/大时钟/图标网格/手势条＋挖孔窄边框', () {
    final pocket = _read('lib/features/home/pocket_phone_screen.dart');
    expect(pocket.contains('class PocketPhoneScreen extends StatefulWidget'),
        isTrue, reason: '主屏需时钟与入场动画，改 StatefulWidget');
    expect(pocket.contains('Icons.signal_cellular_alt_rounded'), isTrue,
        reason: '状态栏信号/wifi/电池 glyph');
    expect(pocket.contains('fontSize: 46'), isTrue, reason: '大时钟 At-a-Glance');
    expect(pocket.contains('formatMediumDate'), isTrue, reason: '日期走本地化');
    expect(pocket.contains('AnimatedScale'), isTrue, reason: '图标按压缩放反馈');
    expect(pocket.contains('width: 108'), isTrue, reason: '底部手势条');
    expect(pocket.contains('l10n.virtualPhone'), isTrue,
        reason: '虚拟手机筹备 widget 复用现成 key');
    expect(pocket.contains('DouyinApprovalBadge.count'), isTrue,
        reason: '批准红点计数上图标');
    expect(pocket.contains('Timer.periodic'), isTrue, reason: '时钟走字');
    expect(pocket.contains('reduceMotion'), isTrue, reason: '入场尊重减少动效');
    final route = _read('lib/features/home/room_object_route.dart');
    expect(route.contains('handset ? 34 : 20'), isTrue,
        reason: '手机外壳大圆角窄边框');
    expect(route.contains('top: 13'), isTrue, reason: '挖孔前摄点');
    expect(route.contains('EdgeInsets.all(7)'), isTrue, reason: '窄边框带宽');
  });

  test('二批：读信可操作/信纸资料和实体记忆本/镜子头像/阁楼望远镜', () {
    final room = _read('assets/window_home/room.js');
    // ① 阁楼：机位＋望远镜＋织网 anchor＋出口按钮，点空白回 stand。
    expect(room.contains('attic: [['), isTrue, reason: '缺少阁楼机位 poses.attic');
    expect(room.contains('const telescope = group(attic'), isTrue,
        reason: '阁楼里要有观星望远镜');
    expect(room.contains('weave: [telescope'), isTrue, reason: '织网入口改到望远镜');
    expect(room.contains('"living", "kitchen", "bathroom", "attic"'), isTrue,
        reason: '起身出口列表加阁楼');
    expect(room.contains('if (key === "attic") go("attic");'), isTrue,
        reason: '阁楼是场景内房间，不走 room: 事件');
    // ② 四批：桌面点镜子拉近；近景分层＝镜面换图/化妆品状态/身份证资料。
    expect(room.contains('profile: [idcard'), isTrue,
        reason: '身份证＝编辑资料入口');
    expect(room.contains('state: [vanity'), isTrue,
        reason: '化妆品＝我的状态入口');
    expect(room.contains('send("avatar")'), isTrue, reason: '镜子换图事件仍在');
    final profile = _read('lib/features/home/profile_screen.dart');
    expect(profile.contains('onTap: _changeAvatar'), isFalse,
        reason: '编辑资料头像不再点击换图');
    expect(profile.contains('class AvatarSheet extends StatelessWidget'), isTrue,
        reason: '换/删头像集中在镜子触发的 sheet');
    expect(profile.contains('child: Material('), isTrue,
        reason: 'sheet 的 ListTile 需要 Material 祖先，否则 release 灰屏');
    // ③ 描写直接写在信纸上，重复的日记与记忆从实体书进入。
    final detail = _read('lib/features/character/character_detail_screen.dart');
    expect(detail.contains("widget.onMemoryEntry!('settings')"), isTrue);
    expect(detail.contains("widget.onMemoryEntry!('trace')"), isFalse);
    expect(detail.contains('openFriendPaperEdit'), isTrue);
    expect(detail.contains("widget.onMemoryEntry!('emotion')"), isFalse);
    expect(detail.contains('painter: const _LetterRules()'), isTrue);
    expect(room.contains('window.roomOpenMemory = (id)'), isTrue);
    final chat = _read('lib/features/chat/chat_screen.dart');
    expect(chat.contains('onMemoryEntry: widget.onMemoryEntry'), isTrue,
        reason: '聊天信纸卡要把背面入口回调传下去');
    // ④ Web 卡片打开期间房间 iframe 不抢点击（读信按钮按不了根因）。
    final route = _read('lib/features/home/room_object_route.dart');
    expect(route.contains('lockedListenable'), isTrue,
        reason: '闸门锁状态要可监听');
    final window = _read('lib/features/home/window_home.dart');
    expect(window.contains('lockedListenable.addListener(_syncRoomPointer)'), isTrue,
        reason: 'window_home 监听锁状态同步 iframe pointer-events');
    final gate = _read('lib/features/home/room_pointer_gate_web.dart');
    expect(gate.contains("style.pointerEvents"), isTrue,
        reason: 'Web 实现关 iframe 命中');
    // ⑤ 织网从工具盒 popup 移除（入口已在望远镜）。
    final list = _read('lib/features/home/character_list_screen.dart');
    expect(list.contains("item('weave', Icons.blur_circular"), isFalse,
        reason: '工具盒 popup 不再挂织网');
    expect(list.contains('onAvatar: _changeAvatarDirect'), isTrue,
        reason: '镜子头像事件直连相册选图');
    expect(list.contains('_openMemoryEntry(key, current ?? opened)'), isTrue,
        reason: '信纸上的资料操作绑定本封信的角色');
    expect(window.contains('if (openBook) await openMemoryBookFor(id);'), isTrue);
  });
  test('三批：镜子直连相册/头像标签进资料/本子四入口/手账近景/茶杯边界', () {
    final room = _read('assets/window_home/room.js');
    final html = _read('assets/window_home/room.html');
    final window = _read('lib/features/home/window_home.dart');
    final list = _read('lib/features/home/character_list_screen.dart');
    final route = _read('lib/features/home/room_object_route.dart');
    final profile = _read('lib/features/home/profile_screen.dart');

    // ① 镜子分层：近景镜面发 avatar 换图；身份证进编辑资料。
    expect(room.contains('profile: [idcard'), isTrue);
    expect(profile.contains('Future<bool> changeAvatarFromGallery('), isTrue,
        reason: '换图逻辑须可直连复用');
    expect(list.contains('onAvatar: _changeAvatarDirect'), isTrue);

    // ② 信纸卡跳过手机外壳：paper 分支在 handset 之前，控件直接落纸上。
    expect(route.contains('? paper\n                    ? Theme('), isTrue,
        reason: '信纸卡不应渲染手机壳');

    // ③ 本子只留四入口；完整表仍给降级弹窗。
    expect(window.contains("{'diary', 'memories', 'timeline', 'emotion'}"), isTrue);
    expect(list.contains("case 'diary'"), isFalse,
        reason: '手账入口走独立回调，不混进记忆本');

    // ④ 手账选项贴在本子上，状态仍在化妆品。
    expect(room.contains('journal: [['), isTrue);
    expect(room.contains('go("journal")'), isTrue);
    expect(room.contains('const journalPen'), isTrue,
        reason: '笔放在手账旁边而非压在本子上');
    expect(room.contains('const idcard'), isTrue, reason: '化妆品左边新增身份证');
    expect(html.contains('id="journal-entries"'), isFalse);
    expect(room.contains('projectSurface(journalPage, journal'), isTrue);
    expect(window.contains("event == 'journal:diary' || event == 'journal:memo'"), isTrue);
    expect(window.contains("case 'state':"), isTrue);
    expect(list.contains('_openMyStateFromRoom'), isTrue);

    // ⑤ 茶杯滚动两端夹紧。
    expect(RegExp(r'steamScrollTarget = Math\.max\(0, Math\.min\(')
            .allMatches(room).length,
        2, reason: 'wheel 与拖动两处都要夹紧');
  });

  test('四批：信纸唯一纸面/镜子分层/本子手写翻页/手账摆位', () {
    final room = _read('assets/window_home/room.js');
    final html = _read('assets/window_home/room.html');
    final chat = _read('lib/features/chat/chat_screen.dart');

    expect(chat.contains("AssetImage('assets/window_home/parchment.webp')"),
        isFalse, reason: '聊天信纸卡不得再画第二张纸');
    expect(room.contains('send("avatar");'), isTrue);
    expect(room.contains('activate("state");'), isTrue);
    expect(room.contains('activate("profile");'), isTrue);
    expect(html.contains('id="book-index"'), isTrue);
    expect(html.contains('id="book-bookmarks"'), isTrue);
    expect(html.contains('id="book-content"'), isFalse);
    expect(html.contains('@keyframes book-flip'), isFalse);
    expect(room.contains('group(nightstand, -0.112, 0.503, -0.132)'), isTrue);
    expect(html.contains('id="journal-page"'), isTrue);
  });

}
