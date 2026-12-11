import 'package:flutter/material.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import '../theme/tokens.dart';
import 'scene_dialog.dart';

/// 日记日历面
class DiaryCalendarFace extends StatefulWidget {
  final int characterId;
  final bool inlineSelection;
  final Future<List<String>> Function(int characterId, String month) fetchDates;

  /// 点击日期的外部回调（可选）；日记正文默认以内置弹窗展示。
  final void Function(DateTime date, String? diaryContent)? onDateTap;
  final Future<String?> Function(int characterId, String date)?
      fetchDiaryContent;

  const DiaryCalendarFace({
    super.key,
    required this.characterId,
    required this.fetchDates,
    this.onDateTap,
    this.inlineSelection = false,
    this.fetchDiaryContent,
  });

  @override
  State<DiaryCalendarFace> createState() => _DiaryCalendarFaceState();
}

class _DiaryCalendarFaceState extends State<DiaryCalendarFace> {
  late DateTime _displayMonth;
  Set<String> _markedDates = {};
  String? _selectedDate;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _displayMonth = DateTime(now.year, now.month);
    _loadDates();
  }

  String get _monthKey =>
      '${_displayMonth.year}-${_displayMonth.month.toString().padLeft(2, '0')}';

  Future<void> _loadDates() async {
    final month = _monthKey;
    try {
      final dates = await widget.fetchDates(widget.characterId, month);
      if (mounted && month == _monthKey) setState(() => _markedDates = dates.toSet());
    } catch (_) {
      if (mounted && month == _monthKey) setState(() => _markedDates = {});
    }
  }

  void _prevMonth() {
    setState(() {
      _displayMonth = DateTime(_displayMonth.year, _displayMonth.month - 1);
      _selectedDate = null;
    });
    _loadDates();
  }

  void _nextMonth() {
    setState(() {
      _displayMonth = DateTime(_displayMonth.year, _displayMonth.month + 1);
      _selectedDate = null;
    });
    _loadDates();
  }

  Future<void> _onDayTap(DateTime date) async {
    final dateStr =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    setState(() => _selectedDate = dateStr);

    String? content;
    if (widget.fetchDiaryContent != null) {
      try {
        content =
            await widget.fetchDiaryContent!(widget.characterId, dateStr);
      } catch (_) {
        content = null;
      }
    }
    if (!mounted || (widget.inlineSelection && _selectedDate != dateStr)) return;
    widget.onDateTap?.call(date, content);
    if (!widget.inlineSelection) _showDiaryDialog(date, content);
  }

  void _showDiaryDialog(DateTime date, String? content) {
    final l10n = AppLocalizations.of(context)!;
    final title =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    showSceneDialog<void>(
      context: context,
      builder: (ctx) => SceneDialog(
        title: Text(title),
        content: Text(
          (content != null && content.isNotEmpty) ? content : l10n.diaryNoEntry,
          style: const TextStyle(height: 1.55),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.close),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    const hPad = 10.0; // 星期表头与日期网格使用相同水平内边距 → 列严格对齐
    return Container(
      decoration: widget.inlineSelection ? null : BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        boxShadow: AppShadow.light,
      ),
      child: Column(
        children: [
          // 月份导航
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left, size: 20),
                  onPressed: _prevMonth,
                  visualDensity: VisualDensity.compact,
                ),
                Expanded(
                  child: Text(
                    l10n.calendarTitle(_displayMonth.year, _displayMonth.month),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right, size: 20),
                  onPressed: _nextMonth,
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
          // 星期标题：7 等分，和下方网格列宽一致
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: hPad),
            child: Row(
              children: [
                l10n.weekday1,
                l10n.weekday2,
                l10n.weekday3,
                l10n.weekday4,
                l10n.weekday5,
                l10n.weekday6,
                l10n.weekday7,
              ]
                  .map((d) => Expanded(
                        child: Center(
                          child: Text(
                            d,
                            style: const TextStyle(
                              fontSize: 10,
                              color: AppColors.textTertiary,
                            ),
                          ),
                        ),
                      ))
                  .toList(),
            ),
          ),
          const SizedBox(height: 4),
          // 日期网格：等分列 + 固定尺寸圆，避免边缘数字贴边/占位不均
          Expanded(child: _buildGrid(scheme, hPad)),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  Widget _buildGrid(ColorScheme scheme, double hPad) {
    final firstDay = DateTime(_displayMonth.year, _displayMonth.month, 1);
    final leadingBlanks = firstDay.weekday - 1; // 周一为一周第一天
    final daysInMonth =
        DateTime(_displayMonth.year, _displayMonth.month + 1, 0).day;
    final total = leadingBlanks + daysInMonth;
    final rowCount = (total / 7).ceil();
    final today = DateTime.now();
    final isCurrentMonth = today.year == _displayMonth.year &&
        today.month == _displayMonth.month;

    Widget dayCell(int d, double size) {
      final date = DateTime(_displayMonth.year, _displayMonth.month, d);
      final dateStr =
          '${date.year}-${date.month.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
      final hasDiary = _markedDates.contains(dateStr);
      final isToday = isCurrentMonth && today.day == d;
      final isSelected = _selectedDate == dateStr;
      return Semantics(
        button: true,
        selected: isSelected,
        label: dateStr,
        child: GestureDetector(
        onTap: () => _onDayTap(date),
        child: Center(
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isSelected
                  ? scheme.primary
                  : isToday
                      ? scheme.primaryContainer
                      : null,
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Text(
                  '$d',
                  style: TextStyle(
                    fontSize: 12,
                    color: isSelected
                        ? scheme.onPrimary
                        : isToday
                            ? scheme.onPrimaryContainer
                            : scheme.onSurface.withValues(alpha: 0.7),
                    fontWeight: (isToday || isSelected)
                        ? FontWeight.w600
                        : FontWeight.normal,
                  ),
                ),
                if (hasDiary && !isSelected)
                  Positioned(
                    bottom: size * 0.10, // 比例定位，圆再小也不会被裁
                    child: Container(
                      width: 4,
                      height: 4,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: scheme.primary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        ),
      );
    }

    return LayoutBuilder(builder: (context, constraints) {
      final colW = (constraints.maxWidth - 2 * hPad) / 7;
      final rowH = constraints.maxHeight / rowCount;
      // 圆直径取列宽/行高的较小者 ×0.90 → 行间、列间留白均匀，底行不贴边
      final size = (colW < rowH ? colW : rowH) * 0.90;
      final rows = <Widget>[];
      var slot = 0;
      for (var r = 0; r < rowCount; r++) {
        final cells = <Widget>[];
        for (var c = 0; c < 7; c++) {
          if (slot < leadingBlanks || slot >= total) {
            cells.add(const Expanded(child: SizedBox.shrink()));
          } else {
            final d = slot - leadingBlanks + 1;
            cells.add(Expanded(child: dayCell(d, size)));
          }
          slot++;
        }
        rows.add(Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: cells,
          ),
        ));
      }
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: hPad),
        child: Column(children: rows),
      );
    });
  }
}
