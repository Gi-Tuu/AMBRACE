import 'dart:math' as math;

import 'package:ai_companion/features/character/friend_letter_actions.dart';
import 'package:ai_companion/features/chat/chat_letter_parts.dart';
import 'package:ai_companion/features/chat/letter_writing_model.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:ai_companion/widgets/paper_stickers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('paper stickers leave the unprinted margin open', (tester) async {
    for (final shape in PaperStickerShape.values) {
      var taps = 0;
      await tester.pumpWidget(MaterialApp(home: Center(child: PaperSticker(
        shape: shape, angle: -.06, onTap: () => taps++,
      ))));
      final box = tester.getRect(find.byType(PaperSticker));
      await tester.tapAt(box.topLeft + const Offset(1, 1));
      expect(taps, 0);
      await tester.tapAt(box.center);
      expect(taps, 1);
    }
  });

  testWidgets('paper tools accept their painted faces and leave holes open',
      (tester) async {
    for (final crane in [false, true]) {
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Center(child: SizedBox(
          width: 110, height: 80,
          child: FriendPaperProp(label: 'tool', crane: crane, onTap: () => taps++),
        )),
      ));
      final box = tester.getRect(find.byType(FriendPaperProp));
      await tester.tapAt(box.topLeft + const Offset(3, 3));
      if (!crane) {
        final handleCenter = box.topLeft + const Offset(56.1, 40) +
            Offset(-17 * math.cos(.58) + 9 * math.sin(.58),
                17 * math.sin(.58) + 9 * math.cos(.58));
        await tester.tapAt(handleCenter);
      }
      expect(taps, 0);
      await tester.tapAt(box.topLeft + (crane ? const Offset(54, 40) : const Offset(56, 40)));
      expect(taps, 1);
    }
  });

  testWidgets(
      'visible feather beyond the text margin sends; empty space does not',
      (tester) async {
    final draft = LetterDraft();
    addTearDown(draft.dispose);
    var sends = 0;
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
          body: Center(
              child: SizedBox(
                  width: 320, height: 120,
                  child: SingleChildScrollView(
                    child: LetterDraftBubble(
                    draft: draft,
                    active: true,
                    busy: false,
                    onEdit: () {},
                    onSend: () => sends++,
                    onChanged: () {},
                    onRemove: () {},
                  ))))),
    ));
    await tester.pump();
    final tool = tester.getRect(find.byType(WritingToolTarget));
    expect(tool.width, 120);
    final anchor = tester.getRect(find.byWidgetPredicate((w) =>
        w is OverlayPortal &&
        w.child is SizedBox &&
        (w.child as SizedBox).width == 46));
    await tester.tapAt(tool.topLeft + const Offset(2, 2));
    expect(sends, 0);
    final feather = tool.center + const Offset(9, -30);
    expect(feather.dx, greaterThan(anchor.right + 4));
    expect(feather.dy, lessThan(tester.getTopLeft(find.byType(SingleChildScrollView).first).dy));
    expect(LetterWritingModel.contains(feather - tool.topLeft, tool.size, false), isTrue);
    final field = tester.getRect(find.byType(TextField));
    await tester.tapAt(field.centerRight - const Offset(2, 0));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    expect(sends, 0);
    await tester.enterText(find.byType(TextField), 'typing a longer message');
    await tester.pump();
    expect(sends, 0);
    await tester.pumpAndSettle();
    final current = tester.getRect(find.byType(WritingToolTarget));
    await tester.tapAt(current.center + const Offset(-7, 22));
    await tester.pumpAndSettle();
    expect(sends, 1);
    final moved = tester.getRect(find.byType(WritingToolTarget));
    await tester.tapAt(moved.center + const Offset(9, -30));
    await tester.pumpAndSettle();
    expect(sends, 2);
  });
}
