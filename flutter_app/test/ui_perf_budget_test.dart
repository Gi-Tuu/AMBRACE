// 前端性能审计（2026-09-29，报告 output/AMBRACE_前端性能审计_20260929.md）落下来的两条预算锁。
//
// 这两条断言的都是"不许回潮"的口径，不是新功能：
//   1. 网络图必须按显示尺寸解码（全工程 28 处 Image.network 此前只有 1 处设了宽度上限）；
//   2. 未读快照没变就不许 notifyListeners（否则好友列表每 5 秒被无条件整页重建）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ai_companion/services/notification_service.dart';
import 'package:ai_companion/services/unread_engine.dart';
import 'package:ai_companion/widgets/moment_card.dart';
import 'package:ai_companion/widgets/ai_avatar.dart';
import 'package:ai_companion/widgets/display_size_image.dart';
import 'package:ai_companion/widgets/photo_stack.dart';
import 'package:ai_companion/features/character/pet_animated_pet.dart';
import 'package:ai_companion/models/pet.dart';

void main() {
  // 未读通知依赖 SharedPreferences，在测试中使用内存存储。
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('朋友圈头像与缩略图按显示尺寸与裁切比例解码', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(
          children: const [
            MomentAvatar(avatarUrl: '/uploads/a.png', name: 'X', radius: 22),
            MomentImageView(imageUrl: '/uploads/b.png'),
          ],
        ),
      ),
    ));
    await tester.pump();

    final images = tester.widgetList<Image>(find.byType(Image)).toList();
    expect(images, hasLength(2), reason: '两处图都没建出来，用例失效');
    final avatar = images[0].image as DisplaySizeImage;
    final expected = (44 * MediaQuery.devicePixelRatioOf(
        tester.element(find.byType(MomentAvatar)))).ceil();
    expect((avatar.width, avatar.height, avatar.fit),
        (expected, expected, BoxFit.cover));
    expect(images[1].image, isA<ResizeImage>());
    expect((images[1].image as ResizeImage).width, lessThanOrEqualTo(240 * 4));
  });

  testWidgets('角色头像与相纸照片按设备像素尺寸解码', (tester) async {
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
          body: Column(children: [
        AIAvatar(name: 'A', size: 40, imageUrl: '/uploads/a.png'),
        Polaroid(name: 'A', imageUrl: '/uploads/b.png', width: 100),
      ])),
    ));
    final images = tester.widgetList<Image>(find.byType(Image)).toList();
    expect(images, hasLength(2));
    final sizes = images.map((image) {
      expect(image.image, isA<DisplaySizeImage>());
      final provider = image.image as DisplaySizeImage;
      return (provider.width, provider.height);
    }).toList();
    expect(sizes, [(120, 120), (300, 300)]);
  });

  testWidgets('3D 小家宠物状态帧按 220 逻辑像素解码', (tester) async {
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: AnimatedPet(
          pet: Pet(
            id: 1,
            name: 'P',
            species: 'cat',
            speciesLabel: 'Cat',
            level: 1,
            exp: 0,
            hunger: 80,
            mood: 80,
            energy: 80,
            cleanliness: 80,
            statusText: '',
            needAttention: false,
            isSpecial: false,
            createdAt: '',
          ),
          actionSeq: 0,
        ),
      ),
    ));
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.image, isA<DisplaySizeImage>());
    final provider = image.image as DisplaySizeImage;
    expect((provider.width, provider.height, provider.fit),
        (660, 660, BoxFit.contain));
  });

  testWidgets('宠物待机帧动画复用图片子树', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: AnimatedPet(
          pet: Pet(
            id: 1,
            name: 'P',
            species: 'cat',
            speciesLabel: 'Cat',
            level: 1,
            exp: 0,
            hunger: 80,
            mood: 80,
            energy: 80,
            cleanliness: 80,
            statusText: '',
            needAttention: false,
            isSpecial: false,
            createdAt: '',
          ),
          actionSeq: 0,
        ),
      ),
    ));
    final image = tester.widget<Image>(find.byType(Image));
    await tester.pump(const Duration(milliseconds: 200));
    expect(identical(tester.widget<Image>(find.byType(Image)), image), isTrue);
  });

  testWidgets('未读快照没变时不通知；真变了必须通知（只通知一次）', (tester) async {
    SharedPreferences.setMockInitialValues({
      'unread_snapshot': NotifyPrefs.encodeSnapshot({7: 3})
    });
    final svc = NotificationService();
    svc.stopPolling(); // 单例：别让上一轮的定时器留着
    var notifies = 0;
    void count() => notifies++;
    svc.addListener(count);

    svc.startPolling();
    await tester.pump(); // 首轮 _refreshFromPrefs 的 await 落地
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    // 空 → {7:3} 是真变化（该通知）；之后两轮快照一模一样 ⇒ 不该再吵
    expect(notifies, 1, reason: '快照没变仍在 notify＝每 5 秒整页重建好友列表');

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        NotifyPrefs.snapshotKey, NotifyPrefs.encodeSnapshot({7: 4}));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(notifies, 2, reason: '红点变了却不通知＝未读角标不再刷新');

    svc.removeListener(count);
    svc.stopPolling();
  });
}
