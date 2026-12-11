import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ai_companion/features/character/relationship_screen.dart';
import 'package:ai_companion/services/api_client.dart';
import 'package:ai_companion/widgets/photo_stack.dart';

import 'fake_api_adapter.dart';

/// 关系网「相片叠」：每个角色一张拍立得，对象那张绕红线盖朱砂印；
/// 点一张翻到背面写关系，盖火漆章保存。
void main() {
  late FakeApiAdapter api;
  Map<String, dynamic>? putBody;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    putBody = null;
    api = FakeApiAdapter();
    ApiClient().dio.httpClientAdapter = api;
    ApiClient().configure(baseUrl: 'http://127.0.0.1:9', token: 'test-token');
    api.handle('PUT', '/api/v1/relationships/2', (options) {
      putBody = Map<String, dynamic>.from(options.data as Map);
      return FakeApiAdapter.body({'ok': true});
    });
  });

  Widget app() => MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          ...AppLocalizations.localizationsDelegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: const RelationshipScreen(),
      );

  AppLocalizations l10nOf(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(RelationshipScreen)))!;

  /// 手机竖屏画布：绳子浮层按这个尺寸排。
  void usePhoneCanvas(WidgetTester tester) {
    tester.view.physicalSize = const Size(455, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  List<Map<String, dynamic>> people(int count) => [
        for (var i = 1; i <= count; i++)
          {
            'character_id': i,
            'name': '角色$i',
            'avatar_url': null,
            'relation_type': '朋友',
            'is_partner': i == 1,
            'relationship_summary': '',
          },
      ];

  Future<void> pumpLoaded(WidgetTester tester) async {
    await tester.pumpWidget(app());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('挂绳：每个角色一张，对象那张盖朱砂印', (tester) async {
    api.json('GET', '/api/v1/relationships', {
      'relationships': [
        {
          'character_id': 1,
          'name': '林间',
          'avatar_url': null,
          'relation_type': '对象/伴侣',
          'is_partner': true,
          'relationship_summary': '互称老公',
        },
        {
          'character_id': 2,
          'name': '阿鹿',
          'avatar_url': null,
          'relation_type': '闺蜜',
          'is_partner': false,
          'relationship_summary': '',
        },
        {
          'character_id': 3,
          'name': '小满',
          'avatar_url': null,
          'relation_type': '死党',
          'is_partner': false,
          'relationship_summary': '一起打球',
        },
      ],
    });
    await pumpLoaded(tester);
    final l10n = l10nOf(tester);

    expect(find.byType(Polaroid), findsNWidgets(3));
    expect(find.byType(SealMark), findsOneWidget, reason: '只有对象那张盖印');
    expect(find.text(l10n.ppLocNotSet), findsNothing, reason: '已有对象，不摆空白相纸');
    expect(find.text('互称老公'), findsOneWidget);
  });

  testWidgets('挂绳：没设对象时放一张空白相纸', (tester) async {
    api.json('GET', '/api/v1/relationships', {
      'relationships': [
        {
          'character_id': 2,
          'name': '阿鹿',
          'avatar_url': null,
          'relation_type': '闺蜜',
          'is_partner': false,
          'relationship_summary': '',
        },
      ],
    });
    await pumpLoaded(tester);
    final l10n = l10nOf(tester);

    expect(find.byType(Polaroid), findsNWidgets(2));
    expect(find.byType(SealMark), findsNothing);
    expect(find.text(l10n.ppLocNotSet), findsAtLeastNWidgets(1));
    expect(find.text(l10n.relationMyPartner), findsOneWidget);
  });

  testWidgets('绳子浮层：照片用木夹挂在绳上，点一张飞到中间翻面保存', (tester) async {
    usePhoneCanvas(tester);
    api.json('GET', '/api/v1/relationships', {'relationships': people(3)});
    await tester.pumpWidget(app());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final l10n = l10nOf(tester);

    expect(find.byType(RopeArc), findsOneWidget, reason: '三个人挂一条绳');
    expect(find.byType(Clothespin), findsNWidgets(3));
    expect(find.byType(Polaroid), findsNWidgets(3));
    expect(find.text(l10n.relationDragHint), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('relation-photo:2')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(WaxSealButton), findsOneWidget, reason: '落位后翻到背面');
    expect(find.text(l10n.relationSetTitle('角色2')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('relation-type:闺蜜')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('relation-partner')));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '绳子上写的');
    await tester.pump();
    await tester.tap(find.byType(WaxSealButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 100));

    expect(putBody, isNotNull);
    expect(putBody!['relation_type'], '闺蜜');
    expect(putBody!['is_partner'], true);
    expect(putBody!['relationship_summary'], '绳子上写的');
    expect(find.byType(WaxSealButton), findsNothing, reason: '保存后飞回绳子上');
  });

  testWidgets('绳子浮层：点绳子以外的空白处收起整层', (tester) async {
    usePhoneCanvas(tester);
    api.json('GET', '/api/v1/relationships', {'relationships': people(2)});
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        ...AppLocalizations.localizationsDelegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => const RelationshipScreen(),
          )),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(RopeArc), findsOneWidget);

    await tester.tapAt(const Offset(200, 700));
    await tester.pumpAndSettle();
    expect(find.byType(RopeArc), findsNothing, reason: '点空白收起整层');
  });

  testWidgets('绳子浮层：照片多了沿绳子拖，绳子自己不动', (tester) async {
    usePhoneCanvas(tester);
    api.json('GET', '/api/v1/relationships', {'relationships': people(13)});
    await tester.pumpWidget(app());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(RopeArc), findsNWidgets(3), reason: '十三个人挂三条绳');
    final photo = find.byKey(const ValueKey('relation-photo:1'));
    final rope = find.byType(RopeArc).first;
    final beforePhoto = tester.getCenter(photo);
    final beforeRope = tester.getTopLeft(rope);

    final gesture = await tester.startGesture(const Offset(400, 200));
    await tester.pump();
    await gesture.moveBy(const Offset(-40, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-80, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(tester.getCenter(photo).dx, lessThan(beforePhoto.dx - 60),
        reason: '照片沿绳子往左滑');
    expect(tester.getTopLeft(rope), beforeRope, reason: '绳子固定不动');
  });
}
