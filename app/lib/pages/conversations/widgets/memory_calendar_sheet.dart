import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';

/// Result returned when the user confirms a choice inside [MemoryCalendarSheet].
typedef MemoryCalendarSelection = ({DateTime? date, bool clearFilter});

/// Maps a day's memory count to a 5-step GitHub-style intensity level (`0..4`).
int memoryCalendarLevel(int count) {
  if (count <= 0) return 0;
  if (count == 1) return 1;
  if (count == 2) return 2;
  if (count <= 4) return 3;
  return 4;
}

/// Counts consecutive lit days ending at [today] (or [today - 1 day] if today is not yet lit).
int memoryCalendarStreak(Map<DateTime, int> dailyCounts, DateTime today) {
  final normalized = <DateTime, int>{
    for (final entry in dailyCounts.entries)
      if (entry.value > 0) DateUtils.dateOnly(entry.key): entry.value,
  };
  final todayOnly = DateUtils.dateOnly(today);
  var cursor = normalized.containsKey(todayOnly)
      ? todayOnly
      : DateTime(todayOnly.year, todayOnly.month, todayOnly.day - 1);
  var streak = 0;
  while (normalized.containsKey(cursor)) {
    streak++;
    cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
  }
  return streak;
}

/// Counts how many days have at least one memory inside the trailing [weeks]-week window ending at [endDay].
int memoryCalendarLitDaysInWindow(
  Map<DateTime, int> dailyCounts, {
  required DateTime endDay,
  int weeks = 20,
}) {
  final endOnly = DateUtils.dateOnly(endDay);
  final endWeekMonday = DateTime(endOnly.year, endOnly.month, endOnly.day - (endOnly.weekday - 1));
  final start = DateTime(endWeekMonday.year, endWeekMonday.month, endWeekMonday.day - (weeks - 1) * 7);
  final seen = <DateTime>{};
  for (final entry in dailyCounts.entries) {
    if (entry.value <= 0) continue;
    final day = DateUtils.dateOnly(entry.key);
    if (!day.isBefore(start) && !day.isAfter(endOnly)) {
      seen.add(day);
    }
  }
  return seen.length;
}

/// Presents the GitHub-style contribution heatmap + monthly calendar picker sheet.
Future<MemoryCalendarSelection?> showMemoryCalendarSheet(
  BuildContext context, {
  required DateTime initialDate,
  required DateTime maxDate,
  DateTime? activeFilterDate,
  required Map<DateTime, int> dailyCounts,
  Map<DateTime, int> dailySeconds = const {},
  bool hasMoreHistory = false,
}) {
  return showModalBottomSheet<MemoryCalendarSelection>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => MemoryCalendarSheet(
      initialDate: initialDate,
      maxDate: maxDate,
      activeFilterDate: activeFilterDate,
      dailyCounts: dailyCounts,
      dailySeconds: dailySeconds,
      hasMoreHistory: hasMoreHistory,
      onConfirm: (selection) => Navigator.of(sheetContext).pop(selection),
    ),
  );
}

class MemoryCalendarSheet extends StatefulWidget {
  const MemoryCalendarSheet({
    super.key,
    required this.initialDate,
    required this.maxDate,
    this.activeFilterDate,
    required this.dailyCounts,
    this.dailySeconds = const {},
    this.hasMoreHistory = false,
    required this.onConfirm,
  });

  final DateTime initialDate;
  final DateTime maxDate;
  final DateTime? activeFilterDate;
  final Map<DateTime, int> dailyCounts;
  final Map<DateTime, int> dailySeconds;
  final bool hasMoreHistory;
  final ValueChanged<MemoryCalendarSelection> onConfirm;

  @override
  State<MemoryCalendarSheet> createState() => _MemoryCalendarSheetState();
}

class _MemoryCalendarSheetState extends State<MemoryCalendarSheet> {
  static const int _heatmapWeeks = 20;
  static const double _cellGap = 3.0;

  late final DateTime _maxDay;
  late DateTime _selectedDay;
  late DateTime _visibleMonth;
  late final Map<DateTime, int> _counts;
  late final Map<DateTime, int> _seconds;
  final ScrollController _heatmapScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _maxDay = DateUtils.dateOnly(widget.maxDate);
    final initial = DateUtils.dateOnly(widget.initialDate);
    _selectedDay = initial.isAfter(_maxDay) ? _maxDay : initial;
    _visibleMonth = DateTime(_selectedDay.year, _selectedDay.month);
    _counts = <DateTime, int>{};
    for (final entry in widget.dailyCounts.entries) {
      if (entry.value <= 0) continue;
      final key = DateUtils.dateOnly(entry.key);
      _counts[key] = (_counts[key] ?? 0) + entry.value;
    }
    _seconds = <DateTime, int>{};
    for (final entry in widget.dailySeconds.entries) {
      if (entry.value <= 0) continue;
      final key = DateUtils.dateOnly(entry.key);
      _seconds[key] = (_seconds[key] ?? 0) + entry.value;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_heatmapScrollController.hasClients) {
        _heatmapScrollController.jumpTo(_heatmapScrollController.position.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    _heatmapScrollController.dispose();
    super.dispose();
  }

  static Color _levelColor(int level, {required bool dark}) {
    if (dark) {
      return switch (level) {
        0 => const Color(0xFF1E232B),
        1 => const Color(0xFF0E4429),
        2 => const Color(0xFF006D32),
        3 => const Color(0xFF26A641),
        _ => const Color(0xFF39D353),
      };
    }
    return switch (level) {
      0 => const Color(0xFFEEF1F6),
      1 => const Color(0xFF9BE9A8),
      2 => const Color(0xFF40C463),
      3 => const Color(0xFF30A14E),
      _ => const Color(0xFF216E39),
    };
  }

  static String _weekdayShort(int weekday, {required bool zh}) {
    if (zh) {
      const names = ['一', '二', '三', '四', '五', '六', '日'];
      return names[weekday - 1];
    }
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return names[weekday - 1];
  }

  static String _monthShort(int month, {required bool zh}) {
    if (zh) return '$month月';
    const names = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return names[month - 1];
  }

  void _selectDay(DateTime day) {
    final normalized = DateUtils.dateOnly(day);
    if (normalized.isAfter(_maxDay)) return;
    HapticFeedback.selectionClick();
    setState(() {
      _selectedDay = normalized;
      _visibleMonth = DateTime(normalized.year, normalized.month);
    });
  }

  void _shiftMonth(int delta) {
    final target = DateTime(_visibleMonth.year, _visibleMonth.month + delta);
    final maxMonth = DateTime(_maxDay.year, _maxDay.month);
    if (target.isAfter(maxMonth)) return;
    HapticFeedback.selectionClick();
    setState(() => _visibleMonth = target);
  }

  bool get _canGoNextMonth {
    final next = DateTime(_visibleMonth.year, _visibleMonth.month + 1);
    final maxMonth = DateTime(_maxDay.year, _maxDay.month);
    return !next.isAfter(maxMonth);
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final dark = HmColors.isDark;
    final sheetBg = dark ? const Color(0xFF101218) : const Color(0xFFF7F8FC);
    final cardBg = dark ? HmColors.card : Colors.white;
    final cardBorder = dark ? HmColors.cardBorder : const Color(0x0E0B0C0F);
    final litDays = memoryCalendarLitDaysInWindow(_counts, endDay: _maxDay, weeks: _heatmapWeeks);
    final streak = memoryCalendarStreak(_counts, _maxDay);
    final selectedCount = _counts[_selectedDay] ?? 0;
    final selectedSeconds = _seconds[_selectedDay] ?? 0;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Container(
        decoration: BoxDecoration(
          color: sheetBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: dark ? const Color(0x40FFFFFF) : const Color(0x280B0C0F),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const SizedBox(width: 36),
                    Expanded(
                      child: Text(
                        zh ? '记忆日历' : 'Memory Calendar',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: HmColors.text,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: zh ? '关闭' : 'Close',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                      icon: Icon(Icons.close_rounded, size: 20, color: HmColors.textSecondary),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                _buildHeatmapCard(
                  context,
                  zh: zh,
                  dark: dark,
                  cardBg: cardBg,
                  cardBorder: cardBorder,
                  litDays: litDays,
                  streak: streak,
                ),
                const SizedBox(height: 10),
                _buildMonthCard(
                  context,
                  zh: zh,
                  dark: dark,
                  cardBg: cardBg,
                  cardBorder: cardBorder,
                ),
                const SizedBox(height: 10),
                _buildSelectedSummaryCard(
                  context,
                  zh: zh,
                  dark: dark,
                  count: selectedCount,
                  seconds: selectedSeconds,
                ),
                if (widget.activeFilterDate != null) ...[
                  const SizedBox(height: 6),
                  Center(
                    child: TextButton(
                      key: const Key('memory_calendar_clear'),
                      onPressed: () => widget.onConfirm((date: null, clearFilter: true)),
                      style: TextButton.styleFrom(
                        foregroundColor: HmColors.recordingLink,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                        minimumSize: const Size(0, 34),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        zh ? '恢复全部时间线' : 'Show full timeline',
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeatmapCard(
    BuildContext context, {
    required bool zh,
    required bool dark,
    required Color cardBg,
    required Color cardBorder,
    required int litDays,
    required int streak,
  }) {
    final endWeekMonday = DateTime(_maxDay.year, _maxDay.month, _maxDay.day - (_maxDay.weekday - 1));
    final startMonday = DateTime(endWeekMonday.year, endWeekMonday.month, endWeekMonday.day - (_heatmapWeeks - 1) * 7);
    final weeks = List<DateTime>.generate(
      _heatmapWeeks,
      (w) => DateTime(startMonday.year, startMonday.month, startMonday.day + w * 7),
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cardBorder, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  zh ? '近 $_heatmapWeeks 周点亮 $litDays 天' : '$litDays lit days · last $_heatmapWeeks weeks',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: HmColors.text,
                    fontFeatures: HmType.recordingDigits,
                  ),
                ),
              ),
              if (streak > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: dark ? const Color(0xFF0E4429) : const Color(0xFFE6F6EC),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    zh ? '连续 $streak 天' : '$streak-day streak',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: dark ? const Color(0xFF39D353) : const Color(0xFF216E39),
                      fontFeatures: HmType.recordingDigits,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              const labelColWidth = 18.0;
              final gridAvailWidth = (constraints.maxWidth - labelColWidth).clamp(120.0, double.infinity);
              final cellSize = ((gridAvailWidth - (_heatmapWeeks - 1) * _cellGap) / _heatmapWeeks).clamp(10.0, 14.5);
              final gridWidth = _heatmapWeeks * cellSize + (_heatmapWeeks - 1) * _cellGap;
              final needsScroll = gridWidth > gridAvailWidth + 0.5;

              final gridContent = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: List.generate(weeks.length, (w) {
                      final weekStart = weeks[w];
                      final prevMonth = w == 0 ? -1 : weeks[w - 1].month;
                      final showLabel = weekStart.month != prevMonth;
                      final isLast = w == weeks.length - 1;
                      return SizedBox(
                        width: cellSize + (isLast ? 0 : _cellGap),
                        height: 14,
                        child: showLabel
                            ? (isLast
                                ? Align(
                                    alignment: Alignment.centerRight,
                                    child: Text(
                                      _monthShort(weekStart.month, zh: zh),
                                      maxLines: 1,
                                      softWrap: false,
                                      style: const TextStyle(fontSize: 9, color: HmColors.textTertiary),
                                    ),
                                  )
                                : OverflowBox(
                                    alignment: Alignment.centerLeft,
                                    maxWidth: 34,
                                    child: Text(
                                      _monthShort(weekStart.month, zh: zh),
                                      maxLines: 1,
                                      softWrap: false,
                                      style: const TextStyle(fontSize: 9, color: HmColors.textTertiary),
                                    ),
                                  ))
                            : null,
                      );
                    }),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    key: const Key('memory_calendar_heatmap_grid'),
                    children: List.generate(weeks.length, (w) {
                      final weekStart = weeks[w];
                      return Padding(
                        padding: EdgeInsets.only(right: w < weeks.length - 1 ? _cellGap : 0),
                        child: Column(
                          children: List.generate(7, (d) {
                            final cellDay = DateTime(weekStart.year, weekStart.month, weekStart.day + d);
                            final isFuture = cellDay.isAfter(_maxDay);
                            final count = _counts[cellDay] ?? 0;
                            final level = memoryCalendarLevel(count);
                            final isSelected = DateUtils.isSameDay(cellDay, _selectedDay);
                            return Padding(
                              padding: EdgeInsets.only(bottom: d < 6 ? _cellGap : 0),
                              child: isFuture
                                  ? SizedBox(width: cellSize, height: cellSize)
                                  : GestureDetector(
                                      onTap: () => _selectDay(cellDay),
                                      child: Container(
                                        width: cellSize,
                                        height: cellSize,
                                        decoration: BoxDecoration(
                                          color: _levelColor(level, dark: dark),
                                          borderRadius: BorderRadius.circular(2.5),
                                          border: isSelected
                                              ? Border.all(color: HmColors.text, width: 1.5)
                                              : null,
                                        ),
                                      ),
                                    ),
                            );
                          }),
                        ),
                      );
                    }),
                  ),
                ],
              );

              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: labelColWidth,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 16, right: 5),
                      child: Column(
                        children: List.generate(7, (row) {
                          final show = row == 0 || row == 2 || row == 4;
                          return SizedBox(
                            height: cellSize + (row < 6 ? _cellGap : 0),
                            child: Align(
                              alignment: Alignment.topRight,
                              child: Text(
                                show ? _weekdayShort(row + 1, zh: zh) : '',
                                style: const TextStyle(fontSize: 9, height: 1.1, color: HmColors.textTertiary),
                              ),
                            ),
                          );
                        }),
                      ),
                    ),
                  ),
                  Expanded(
                    child: needsScroll
                        ? SingleChildScrollView(
                            controller: _heatmapScrollController,
                            scrollDirection: Axis.horizontal,
                            child: gridContent,
                          )
                        : Align(
                            alignment: Alignment.centerLeft,
                            child: gridContent,
                          ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              if (widget.hasMoreHistory)
                Expanded(
                  child: Text(
                    zh ? '基于已加载的记录' : 'Based on loaded memories',
                    style: const TextStyle(fontSize: 10, color: HmColors.textTertiary),
                  ),
                )
              else
                const Spacer(),
              Text(zh ? '少' : 'Less', style: const TextStyle(fontSize: 10, color: HmColors.textTertiary)),
              const SizedBox(width: 4),
              for (var level = 0; level <= 4; level++) ...[
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: _levelColor(level, dark: dark),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 3),
              ],
              const SizedBox(width: 1),
              Text(zh ? '多' : 'More', style: const TextStyle(fontSize: 10, color: HmColors.textTertiary)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMonthCard(
    BuildContext context, {
    required bool zh,
    required bool dark,
    required Color cardBg,
    required Color cardBorder,
  }) {
    final firstDay = DateTime(_visibleMonth.year, _visibleMonth.month, 1);
    final daysInMonth = DateUtils.getDaysInMonth(_visibleMonth.year, _visibleMonth.month);
    final leadingEmpty = firstDay.weekday - 1;
    final totalCells = ((leadingEmpty + daysInMonth + 6) ~/ 7) * 7;
    final monthLabel = zh
        ? '${_visibleMonth.year}年${_visibleMonth.month}月'
        : '${_monthShort(_visibleMonth.month, zh: false)} ${_visibleMonth.year}';

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cardBorder, width: 1),
      ),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                key: const Key('memory_calendar_prev_month'),
                tooltip: zh ? '上个月' : 'Previous month',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                icon: Icon(Icons.chevron_left_rounded, size: 22, color: HmColors.text),
                onPressed: () => _shiftMonth(-1),
              ),
              Expanded(
                child: Text(
                  monthLabel,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: HmColors.text,
                    fontFeatures: HmType.recordingDigits,
                  ),
                ),
              ),
              IconButton(
                key: const Key('memory_calendar_next_month'),
                tooltip: zh ? '下个月' : 'Next month',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                icon: Icon(
                  Icons.chevron_right_rounded,
                  size: 22,
                  color: _canGoNextMonth ? HmColors.text : HmColors.textTertiary.withValues(alpha: 0.4),
                ),
                onPressed: _canGoNextMonth ? () => _shiftMonth(1) : null,
              ),
            ],
          ),
          const SizedBox(height: 2),
          Row(
            children: List.generate(7, (i) {
              return Expanded(
                child: Center(
                  child: Text(
                    _weekdayShort(i + 1, zh: zh),
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: HmColors.textTertiary),
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 4),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: totalCells,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              childAspectRatio: 1.08,
            ),
            itemBuilder: (context, index) {
              final dayNumber = index - leadingEmpty + 1;
              if (dayNumber < 1 || dayNumber > daysInMonth) {
                return const SizedBox.shrink();
              }
              final cellDay = DateTime(_visibleMonth.year, _visibleMonth.month, dayNumber);
              final isFuture = cellDay.isAfter(_maxDay);
              final isToday = DateUtils.isSameDay(cellDay, _maxDay);
              final isSelected = DateUtils.isSameDay(cellDay, _selectedDay);
              final count = _counts[cellDay] ?? 0;
              final level = memoryCalendarLevel(count);

              return GestureDetector(
                key: Key('memory_calendar_day_${cellDay.year}_${cellDay.month}_${cellDay.day}'),
                behavior: HitTestBehavior.opaque,
                onTap: isFuture ? null : () => _selectDay(cellDay),
                child: Container(
                  margin: const EdgeInsets.all(1.5),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: isSelected ? Border.all(color: HmColors.text, width: 1.6) : null,
                    color: isSelected
                        ? (dark ? const Color(0x16FFFFFF) : const Color(0x0A0B0C0F))
                        : Colors.transparent,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '$dayNumber',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: isToday || isSelected ? FontWeight.w700 : FontWeight.w500,
                          color: isFuture
                              ? HmColors.textTertiary.withValues(alpha: 0.45)
                              : HmColors.text,
                          fontFeatures: HmType.recordingDigits,
                        ),
                      ),
                      const SizedBox(height: 2),
                      if (count > 0)
                        Container(
                          width: 18,
                          height: 18,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _levelColor(level, dark: dark),
                          ),
                          child: Text(
                            count > 99 ? '99' : '$count',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: level >= 2 ? Colors.white : (dark ? const Color(0xFF9BE9A8) : const Color(0xFF216E39)),
                              fontFeatures: HmType.recordingDigits,
                            ),
                          ),
                        )
                      else if (!isFuture)
                        Container(
                          width: 18,
                          height: 18,
                          alignment: Alignment.center,
                          child: Container(
                            width: isToday ? 5 : 3.5,
                            height: isToday ? 5 : 3.5,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: isToday
                                  ? HmColors.accent
                                  : (dark ? const Color(0xFF2B313C) : const Color(0xFFDDE2EB)),
                            ),
                          ),
                        )
                      else
                        const SizedBox(width: 18, height: 18),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedSummaryCard(
    BuildContext context, {
    required bool zh,
    required bool dark,
    required int count,
    required int seconds,
  }) {
    final isToday = DateUtils.isSameDay(_selectedDay, _maxDay);
    final weekday = zh ? '周${_weekdayShort(_selectedDay.weekday, zh: true)}' : _weekdayShort(_selectedDay.weekday, zh: false);
    final dateTitle = zh
        ? (isToday
            ? '今天 · ${_selectedDay.month}月${_selectedDay.day}日'
            : '${_selectedDay.month}月${_selectedDay.day}日 $weekday')
        : (isToday
            ? 'Today · ${_monthShort(_selectedDay.month, zh: false)} ${_selectedDay.day}'
            : '$weekday, ${_monthShort(_selectedDay.month, zh: false)} ${_selectedDay.day}');
    final durationLabel = seconds > 0 ? OmiDuration.compact(seconds, context.l10n) : '';
    final subtitle = count > 0
        ? (zh
            ? '$count 条记忆${durationLabel.isNotEmpty ? ' · $durationLabel' : ''}'
            : '$count ${count == 1 ? 'memory' : 'memories'}${durationLabel.isNotEmpty ? ' · $durationLabel' : ''}')
        : (zh ? '尚未点亮 · 戴上手环记录今天的灵感吧' : 'Not lit yet · Wear your band to capture today');
    final level = memoryCalendarLevel(count);

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 11, 10, 11),
      decoration: BoxDecoration(
        color: dark ? HmColors.card : const Color(0xFF14161D),
        borderRadius: BorderRadius.circular(20),
        border: dark ? Border.all(color: HmColors.cardBorder, width: 1) : null,
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: count > 0 ? _levelColor(level, dark: true) : const Color(0xFF262A35),
            ),
            child: Icon(
              count > 0 ? Icons.auto_awesome_rounded : Icons.watch_outlined,
              size: 17,
              color: count > 0 ? Colors.white : const Color(0xFF9EA5B5),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  dateTitle,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFFB5BCCB),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('memory_calendar_confirm'),
            onPressed: () => widget.onConfirm((date: _selectedDay, clearFilter: false)),
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: const Color(0xFF14161D),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              minimumSize: const Size(0, 34),
              shape: const StadiumBorder(),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              zh ? '查看当天' : 'View day',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
