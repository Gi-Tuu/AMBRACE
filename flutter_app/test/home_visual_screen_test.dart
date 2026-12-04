import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:ai_companion/features/life/life_room_3d_view.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ai_companion/features/life/home_visual_screen.dart';
import 'package:ai_companion/features/life/home_visual_models.dart';
import 'package:ai_companion/features/life/home_visual_painter.dart';
import 'package:ai_companion/services/api_client.dart';
import 'package:ai_companion/widgets/life_home_controls.dart';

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

Widget _wrapChild(Widget child) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        ...AppLocalizations.localizationsDelegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );

void main() {
  testWidgets('3D materials fit inside the offline WebView document', (tester) async {
    final doc = (await tester.runAsync(buildLifeRoomDocument))!;
    final uri = Uri.dataFromString(doc, encoding: utf8, base64: true, mimeType: 'text/html');
    expect(uri.toString().length, lessThan(2 * 1024 * 1024));
    expect('data:image/webp;base64,'.allMatches(doc).length, 17);
    expect(doc, isNot(contains('<script src=')));
  });

  group('HomeLayoutMath 自由摆放几何（纯逻辑）', () {
    test('logicToGrid 逻辑像素 → 浮点格坐标', () {
      final g = HomeLayoutMath.logicToGrid(const Offset(140, 90));
      expect(g.dx, 3.5);
      expect(g.dy, 2.25);
      // 小数像素也换算为小数格（自由摆放，不吸附格子）
      final g2 = HomeLayoutMath.logicToGrid(const Offset(131, 77));
      expect(g2.dx, closeTo(3.275, 1e-9));
      expect(g2.dy, closeTo(1.925, 1e-9));
    });

    test('hitTestRect 浮点矩形命中检测', () {
      // 沙发 gx=3.5 gy=2.25 gw=2 gh=1 → 逻辑矩形 (140,90,80,40)
      bool hit(Offset p) => HomeLayoutMath.hitTestRect(p,
          gx: 3.5, gy: 2.25, gw: 2, gh: 1);
      expect(hit(const Offset(150, 100)), isTrue);
      expect(hit(const Offset(219, 129)), isTrue);
      expect(hit(const Offset(139, 100)), isFalse); // 左侧外
      expect(hit(const Offset(150, 89)), isFalse); // 上方外
    });

    test('clampGrid 落位钳制在画布内（0-16 / 0-12 格）', () {
      // 家具 2x1：gx 上限 14、gy 上限 11
      final c1 = HomeLayoutMath.clampGrid(const Offset(15.5, 10), 2, 1);
      expect(c1.dx, 14);
      expect(c1.dy, 10);
      final c2 = HomeLayoutMath.clampGrid(const Offset(0.2, 11.9), 2, 1);
      expect(c2.dx, closeTo(0.2, 1e-9));
      expect(c2.dy, 11);
      final c3 = HomeLayoutMath.clampGrid(const Offset(-1, -2), 2, 1);
      expect(c3.dx, 0);
      expect(c3.dy, 0);
      // 1x2 家具：gy 上限 10
      final c4 = HomeLayoutMath.clampGrid(const Offset(3.75, 11.5), 1, 2);
      expect(c4.dx, closeTo(3.75, 1e-9));
      expect(c4.dy, 10);
    });
  });

  group('HomeLayoutMath v3.3 家具朝向（纯逻辑）', () {
    test('nextRotation 循环切换 0→…→7→0（8 向）', () {
      expect(HomeLayoutMath.nextRotation(0), 1);
      expect(HomeLayoutMath.nextRotation(2), 3);
      expect(HomeLayoutMath.nextRotation(3), 4);
      expect(HomeLayoutMath.nextRotation(4), 5);
      expect(HomeLayoutMath.nextRotation(6), 7);
      expect(HomeLayoutMath.nextRotation(7), 0);
    });

    test('furnitureAssetKey：S=0 前 + 斜向 4-7 + 脏数据钳制', () {
      expect(HomeLayoutMath.furnitureAssetKey('bed', 0), 'furn_bed_0');
      expect(HomeLayoutMath.furnitureAssetKey('bed', 7), 'furn_bed_7');
      expect(HomeLayoutMath.furnitureAssetKey('bed', 9), 'furn_bed_7');
      expect(HomeLayoutMath.furnitureAssetKey('bed', -2), 'furn_bed_0');
    });

    test('furnitureFitScale：8 向图缩进旧单图占位（床 113×160 → 80×96 取 0.6）', () {
      final s = HomeLayoutMath.furnitureFitScale(
          srcW: 113, srcH: 160, boxW: 80, boxH: 96);
      expect(s, closeTo(0.6, 1e-9));
      expect(80 * 0, 0);
      expect(HomeLayoutMath.furnitureFitScale(
          srcW: 80, srcH: 96, boxW: 80, boxH: 96), closeTo(1.0, 1e-9));
      expect(HomeLayoutMath.furnitureFitScale(
          srcW: 0, srcH: 160, boxW: 80, boxH: 96), 1.0);
    });

    test('furnitureAssetKeys：旧单图 + 25 家具 × 8 方向', () {
      final keys = HomeLayoutMath.furnitureAssetKeys();
      expect(keys.length, HomeLayoutMath.furnitureKeys.length * 9);
      expect(keys.contains('furn_bed'), isTrue);
      expect(keys.contains('furn_clock_7'), isTrue);
    });

    test('clampRotation 后端字段 0-7 钳制', () {
      expect(HomeLayoutMath.rotationMax, 7);
      expect(HomeLayoutMath.clampRotation(-1), 0);
      expect(HomeLayoutMath.clampRotation(8), 7);
      expect(HomeLayoutMath.clampRotation(5), 5);
      expect(HomeLayoutMath.clampRotation(7), 7);
    });
  });

  group('LifeHomeRoomTabBar 房间 Tab 布局（v3.3 ②）', () {
    const rooms = [
      LifeHomeRoom('living', '客厅'),
      LifeHomeRoom('bedroom', '卧室'),
      LifeHomeRoom('kitchen', '厨房'),
      LifeHomeRoom('bathroom', '浴室'),
    ];

    testWidgets('四房间居中一行 + 右端「家具编辑」按钮；切换/编辑回调', (tester) async {
      String? selected;
      var editTaps = 0;
      await tester.pumpWidget(_wrapChild(LifeHomeRoomTabBar(
        rooms: rooms,
        currentRoomId: 'living',
        editing: false,
        onSelectRoom: (id) => selected = id,
        onEditTap: () => editTaps++,
      )));

      for (final name in ['客厅', '卧室', '厨房', '浴室']) {
        expect(find.text(name), findsOneWidget);
      }
      expect(find.text('家具编辑'), findsOneWidget);
      // 当前房间选中态
      final chip = tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '客厅'));
      expect(chip.selected, isTrue);
      // 切房间
      await tester.tap(find.text('卧室'));
      expect(selected, 'bedroom');
      // 点编辑按钮
      await tester.tap(find.text('家具编辑'));
      expect(editTaps, 1);
    });

    testWidgets('编辑态编辑按钮高亮（edit_off 图标）', (tester) async {
      await tester.pumpWidget(_wrapChild(LifeHomeRoomTabBar(
        rooms: rooms,
        currentRoomId: 'living',
        editing: true,
        onSelectRoom: (_) {},
        onEditTap: () {},
      )));
      expect(find.byIcon(Icons.edit_off), findsOneWidget);
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
    });
  });

  group('LifeHomeWorldToolbar 世界模式顶部工具栏（v1.2 重构）', () {
    testWidgets('家具编辑 + 缩放按钮（+/−/复位）回调', (tester) async {
      var editTaps = 0, zi = 0, zo = 0, rz = 0;
      await tester.pumpWidget(_wrapChild(LifeHomeWorldToolbar(
        editing: false,
        onEditTap: () => editTaps++,
        onZoomIn: () => zi++,
        onZoomOut: () => zo++,
        onResetView: () => rz++,
      )));
      expect(find.text('家具编辑'), findsOneWidget);
      expect(find.byTooltip('放大'), findsOneWidget);
      expect(find.byTooltip('缩小'), findsOneWidget);
      expect(find.byTooltip('复位'), findsOneWidget);
      await tester.tap(find.text('家具编辑'));
      await tester.tap(find.byTooltip('放大'));
      await tester.tap(find.byTooltip('缩小'));
      await tester.tap(find.byTooltip('复位'));
      expect(editTaps, 1);
      expect(zi, 1);
      expect(zo, 1);
      expect(rz, 1);
    });

    testWidgets('编辑态编辑按钮高亮（edit_off 图标）', (tester) async {
      await tester.pumpWidget(_wrapChild(LifeHomeWorldToolbar(
        editing: true,
        onEditTap: () {},
      )));
      expect(find.byIcon(Icons.edit_off), findsOneWidget);
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
    });
  });

  group('LifeHomeEditHintBar / LifeHomeEditActionBar（v3.3 ②③）', () {
    testWidgets('编辑提示条：提示文案 + 完成回调', (tester) async {
      var done = 0;
      await tester.pumpWidget(_wrapChild(LifeHomeEditHintBar(onDone: () => done++)));
      expect(find.text('拖动或点选家具进行编辑'), findsOneWidget);
      await tester.tap(find.text('完成'));
      expect(done, 1);
    });

    testWidgets('被编辑操作栏：回退/旋转/确定 三按钮回调', (tester) async {
      var revert = 0, rotate = 0, confirm = 0;
      await tester.pumpWidget(_wrapChild(LifeHomeEditActionBar(
        onRevert: () => revert++,
        onRotate: () => rotate++,
        onConfirm: () => confirm++,
      )));
      expect(find.text('回退'), findsOneWidget);
      expect(find.text('旋转'), findsOneWidget);
      expect(find.text('确定'), findsOneWidget);
      await tester.tap(find.text('回退'));
      await tester.tap(find.text('旋转'));
      await tester.tap(find.text('确定'));
      expect(revert, 1);
      expect(rotate, 1);
      expect(confirm, 1);
    });
  });

  testWidgets('HomeVisualScreen 页面可构建（无后端 → 错误态 + 重试 + 侧抽屉按钮）', (tester) async {
    await tester.pumpWidget(_wrap());
    // 网络请求在测试环境失败 → 进入错误态，AppBar/重试按钮始终渲染
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(HomeVisualScreen), findsOneWidget);
    expect(find.text('小家'), findsOneWidget); // AppBar 标题（homeTitle）
    expect(find.byIcon(Icons.menu), findsOneWidget); // #68 ④ 侧抽屉按钮（与好友/朋友圈一致）
    expect(find.textContaining('加载小家失败'), findsOneWidget); // loadHomeFailed
    expect(find.text('重试'), findsOneWidget); // retry 按钮

    // 让 initState 里的 3s 拖动提示定时器走完，避免遗留 pending timer
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('Aurora P4 冒烟：mock state → 页面加载、AppBar 标题、状态栏渲染不崩', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = FakeApiAdapter();
    ApiClient().dio.httpClientAdapter = api;
    api.json('GET', '/api/v1/life-home/state', {
      'character_id': 1,
      'character_name': 'Alpha',
      'current_room': 'living',
      'rooms': [
        {
          'id': 'living',
          'name': 'Living',
          'furniture': [
            {'key': 'sofa', 'name': 'Sofa', 'gx': 2, 'gy': 6, 'gw': 3, 'gh': 1, 'rotation': 0, 'action': 'rest'},
          ],
        },
        {'id': 'bedroom', 'name': 'Bedroom', 'furniture': []},
        {'id': 'kitchen', 'name': 'Kitchen', 'furniture': []},
        {'id': 'bathroom', 'name': 'Bathroom', 'furniture': []},
      ],
      'player': {'stamina': 80, 'mood': 60, 'hunger': 70},
      'ai': {'name': 'Alpha', 'current_status': 'reading'},
      'pets': [],
      'world': null,
      'user': null,
    });

    await tester.pumpWidget(_wrap());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(seconds: 4)); // 拖动提示 3s 定时器走完

    // AppBar 标题 = character_name（user 为空时回退）
    expect(find.text('Alpha'), findsOneWidget);
    // 状态栏 AI 状态行渲染
    expect(find.textContaining('reading'), findsOneWidget);
    for (final (id, name) in [
      ('living', 'Living'), ('bedroom', 'Bedroom'),
      ('kitchen', 'Kitchen'), ('bathroom', 'Bathroom'),
    ]) {
      final door = find.byKey(ValueKey('home-door-$id'));
      await tester.ensureVisible(door);
      await tester.tap(door);
      await tester.pumpAndSettle();
      expect(find.text(name), findsOneWidget);
      // 新行为：进房间默认 3D 独立界面；测试环境无 WebView 时降级为家具列表，
      // 不再有 2D RoomPainter。切到「布局编辑」才回到 2D 画布。
      expect(find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter is RoomPainter,
      ), findsNothing);
      await tester.tap(find.byTooltip('切换布局编辑'));
      await tester.pumpAndSettle();
      final painter = tester.widget<CustomPaint>(find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter is RoomPainter,
      )).painter! as RoomPainter;
      expect(painter.roomId, id);
      expect(find.byType(LifeHomeRoomTabBar), findsNothing);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-door-living')), findsOneWidget);
    }
    // 无错误态
    expect(find.textContaining('加载小家失败'), findsNothing);
  });

  // Aurora P4 说明：家具 FloatingSheet 与波纹的端到端点击依赖画布 fit 坐标换算
  //（视图缩放/平移 + Expanded 区域偏移），测试成本高；FloatingSheet 组件本身已在
  // P1 朋友圈发布面板验证，波纹为页内私有组件（key=furnitureRipple），此处不重复覆盖。
}
