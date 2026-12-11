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
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
          body: Center(
              child: SizedBox(
                  width: 320, height: 120,
                  child: LetterDraftBubble(
                    draft: draft,
                    active: true,
                    busy: false,
                    onEdit: () {},
                    onSend: () => sends++,
                    onChanged: () {},
                    onRemove: () {},
                  )))),
    ));
    await tester.pump();
    final tool = tester.getRect(find.byType(WritingToolTarget));
    final anchor = tester.getRect(find.byWidgetPredicate((w) =>
        w is OverlayPortal &&
        w.child is SizedBox &&
        (w.child as SizedBox).width == 46));
    await tester.tapAt(tool.topLeft + const Offset(2, 2));
    expect(sends, 0);
    final feather = [
      for (var y = 6.0; y < tool.height; y += 2)
        for (var x = 6.0; x < tool.width; x += 2)
          if (LetterWritingModel.contains(Offset(x, y), tool.size, false))
            tool.topLeft + Offset(x, y),
    ].firstWhere((p) => p.dx > anchor.right + 4);
    await tester.tapAt(feather);
    await tester.pumpAndSettle();
    expect(sends, 1);
  });
}
