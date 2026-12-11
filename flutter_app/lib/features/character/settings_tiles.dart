// 深拆（F7-c-7，2026-09-01）自 features/character/character_settings_screen.dart 迁入；
// 通用行构件（纯展示，状态经回调上抛），逻辑逐字节保持。
// 2026-12-08：角色设置页改「档案卡盒」——分组是硬索引卡，行压印在卡面上，
// 开关是卡面铜扣，二级项是夹在卡里的便签。
import 'package:flutter/material.dart';

import '../../widgets/index_card.dart';

// sections 文件只 import 本文件：档案卡三件（CardBox / CardRuling / CardSlip）由此转出。
export '../../widgets/index_card.dart';

/// 纸页上的一组设置行。
Widget sheetGroup({required List<Widget> children}) {
  return Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Column(children: children),
  );
}

/// 卡面行图标：一枚压印的小圆章（直径 32，1px 淡墨环 + 墨线图标）。
Widget settingsRowIcon(BuildContext context, IconData icon, {required bool active}) {
  return Container(
    width: 32,
    height: 32,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: CardBox.ink.withValues(alpha: active ? 0.07 : 0.03),
      border: Border.all(
        color: CardBox.ink.withValues(alpha: active ? 0.34 : 0.16),
        width: 1,
      ),
    ),
    child: Icon(
      icon,
      size: 17,
      color: CardBox.ink.withValues(alpha: active ? 0.84 : 0.48),
    ),
  );
}

/// 普通开关行
class GroupSwitchTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const GroupSwitchTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
        child: Row(
          children: [
            settingsRowIcon(context, icon, active: value),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.2,
                          color: CardBox.ink)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: const TextStyle(
                          fontSize: 11, height: 1.35, color: CardBox.inkSoft)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            BrassSnap(value: value, onChanged: onChanged, size: 28),
          ],
        ),
      ),
    );
  }
}

/// 子开关行（父开关关闭时 onChanged 为 null：整行淡下去）
class ChildSwitch extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  const ChildSwitch({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: CardBox.ink
                            .withValues(alpha: enabled ? 1 : 0.38))),
                const SizedBox(height: 1),
                Text(subtitle,
                    style: const TextStyle(
                        fontSize: 11, height: 1.3, color: CardBox.inkSoft)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          BrassSnap(value: value, onChanged: onChanged, size: 24),
        ],
      ),
    );
  }
}

/// 可展开的父开关（点击开关切换、点击行展开子项）。
/// [expanded]/[onExpansionToggle] 由屏幕 State 持有（key=标题）。
/// 子项夹在一张浅黄便签里，从卡里滑出。
class ExpansionSwitch extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool expanded;
  final void Function(String title, bool expanded) onExpansionToggle;
  final List<Widget> children;

  const ExpansionSwitch({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    required this.expanded,
    required this.onExpansionToggle,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final isOpen = expanded;
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        leading: settingsRowIcon(context, icon, active: value),
        title: Text(title,
            style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.2,
                color: CardBox.ink)),
        subtitle: Text(subtitle,
            style: const TextStyle(
                fontSize: 11, height: 1.35, color: CardBox.inkSoft)),
        childrenPadding: EdgeInsets.zero,
        tilePadding: const EdgeInsets.fromLTRB(14, 3, 14, 3),
        shape: const Border(),
        collapsedShape: const Border(),
        onExpansionChanged: (v) => onExpansionToggle(title, v),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(isOpen ? Icons.expand_less : Icons.expand_more,
                size: 20, color: CardBox.inkFaint),
            const SizedBox(width: 4),
            BrassSnap(value: value, onChanged: onChanged, size: 28),
          ],
        ),
        children: [CardSlip(child: Column(children: children))],
      ),
    );
  }
}

/// 卡面三档：三个小纸签，选中压一块深墨底、字转卡纸色。
ButtonStyle paperSegmentStyle() {
  WidgetStateProperty<T> pick<T>(T on, T off) => WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.selected) ? on : off);
  return ButtonStyle(
    backgroundColor: pick(CardBox.ink, const Color(0x144d3c2c)),
    foregroundColor: pick(const Color(0xfffbf6e8), CardBox.inkSoft),
    side: const WidgetStatePropertyAll(
        BorderSide(color: CardBox.ruling, width: 0.8)),
    shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(5))),
    padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 12, vertical: 6)),
    visualDensity: VisualDensity.compact,
    textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 13)),
  );
}

/// 免打扰时段行：点击弹出时间选择（选择器在屏幕 State 的 onPickTime 中）
class TimeRow extends StatelessWidget {
  final String label;
  final String value;
  final String field;
  final Future<void> Function(String current, String field) onPickTime;

  const TimeRow({
    super.key,
    required this.label,
    required this.value,
    required this.field,
    required this.onPickTime,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => onPickTime(value, field),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Row(
          children: [
            Text(label,
                style: const TextStyle(fontSize: 14, color: CardBox.inkSoft)),
            const Spacer(),
            Text(value,
                style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: CardBox.ink)),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right, size: 18, color: CardBox.inkFaint),
          ],
        ),
      ),
    );
  }
}
