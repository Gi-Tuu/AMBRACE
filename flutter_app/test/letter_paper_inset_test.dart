import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:ai_companion/utils/letter_paper_inset.dart';

void main() {
  group('LetterPaperInset.resolve', () {
    test('没有上报时用默认边距', () {
      final inset = LetterPaperInset.resolve(null, 400, fallback: 8);
      expect(inset.left, 8);
      expect(inset.right, 8);
    });

    test('按纸的左右边收进来（纸比屏窄）', () {
      // 屏 400 宽，纸在 36..364 之间。
      final inset = LetterPaperInset.resolve(
        const Rect.fromLTWH(36, 100, 328, 600),
        400,
        fallback: 8,
      );
      expect(inset.left, 36 + LetterPaperInset.pad);
      expect(inset.right, 400 - 364 + LetterPaperInset.pad);
    });

    test('纸比屏宽时不小于默认边距、也不超过半屏', () {
      final inset = LetterPaperInset.resolve(
        const Rect.fromLTWH(-80, 0, 560, 800),
        400,
        fallback: 8,
      );
      expect(inset.left, 8);
      expect(inset.right, 8);
    });

    test('纸偏移离谱时夹到半屏', () {
      final inset = LetterPaperInset.resolve(
        const Rect.fromLTWH(380, 0, 20, 800),
        400,
        fallback: 8,
      );
      expect(inset.left, 200); // 纸几乎贴着右边 → 左侧让出半屏
      expect(inset.right, LetterPaperInset.pad); // 纸右缘还在屏内，右侧只留书写边距
    });

    test('宽度为 0 的脏数据退回默认边距', () {
      final inset = LetterPaperInset.resolve(
        const Rect.fromLTWH(0, 0, 0, 800),
        400,
        fallback: 8,
      );
      expect(inset.left, 8);
      expect(inset.right, 8);
    });
  });
}
