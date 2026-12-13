import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/backend/http/api/messages.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/transcript_segment.dart';
import 'package:omi/branding/app_brand.dart';
import 'package:omi/pages/chat/page.dart';
import 'package:omi/pages/chat/widgets/chat_recording_picker.dart';
import 'package:omi/pages/workshop/workshop_api.dart';
import 'package:omi/pages/workshop/workshop_page.dart' show openWorkshopRecording;
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/other/temp.dart';

String workshopLabel(BuildContext context, String chinese, String english) =>
    Localizations.localeOf(context).languageCode == 'zh' ? chinese : english;

void _openWorkshopChat(
  BuildContext context,
  String title,
  String draft, {
  Future<bool> Function(BuildContext context, String text)? onSaveGeneratedDraft,
}) {
  routeToPage(
    context,
    ChatPage(
      standalone: true,
      standaloneTitle: AppBrand.name,
      initialDraft: draft,
      onSaveGeneratedDraft: onSaveGeneratedDraft,
      initialChatContext: ChatPageContext(type: 'recap', title: title, mode: ChatRequestMode.personalIp),
    ),
  );
}

String workshopError(BuildContext context, Object error) {
  if (error is WorkshopFailure) {
    if (error.status == 401) {
      return workshopLabel(context, '请先连接 ${WorkshopApi.origin.host} 账号后再试', 'Please connect ${WorkshopApi.origin.host} first');
    }
    if (error.message != null) return error.message!;
  }
  return context.l10n.failedTryAgain;
}

String workshopPlatform(String id) =>
    const {
      'xiaohongshu': '小红书',
      'wechat': '公众号',
      'douyin': '抖音',
      'weibo': '微博',
      'bilibili': 'B站',
      'general': '通用',
      'baidu': '百度',
      'zhihu': '知乎',
      'toutiao': '头条',
    }[id] ??
    id;

DateTime? workshopScheduleDate(WorkshopJson item) {
  final value = item['scheduled_at'];
  if (value is! String) return null;
  final date = DateTime.tryParse(value.replaceAll('/', '-'))?.toLocal();
  return date != null && date.year >= 2000 && date.year <= 2100 ? date : null;
}

Future<DateTime?> pickWorkshopDateTime(BuildContext context, {DateTime? initial}) {
  final current = initial ?? DateTime.now();
  return showHmDateTimePickerSheet(
    context,
    initialDateTime: current,
    minimumDate: DateTime(2000),
    maximumDate: DateTime(2100, 12, 31),
  );
}

class WorkshopError extends StatelessWidget {
  const WorkshopError({super.key, required this.error, required this.onRetry, this.reconnect});

  final Object error;
  final VoidCallback onRetry;
  final VoidCallback? reconnect;

  @override
  Widget build(BuildContext context) => HmCard(
        child: OmiErrorState(
          message: workshopError(context, error),
          onRetry: reconnect ?? onRetry,
          retryLabel: reconnect == null ? null : workshopLabel(context, '重新连接', 'Reconnect'),
        ),
      );
}

class WorkshopScaffold extends StatelessWidget {
  const WorkshopScaffold({
    super.key,
    required this.title,
    required this.children,
    this.actions,
    this.onRefresh,
    this.backToWorkshop = false,
    this.embedded = false,
    this.rowCount = 0,
    this.rowBuilder,
  });

  final String title;
  final List<Widget> children;
  final List<Widget>? actions;
  final Future<void> Function()? onRefresh;
  final bool backToWorkshop;
  final bool embedded;
  final int rowCount;
  final IndexedWidgetBuilder? rowBuilder;

  @override
  Widget build(BuildContext context) {
    final inlineActions = embedded && (actions?.isNotEmpty ?? false);
    final headerCount = children.length + (inlineActions ? 1 : 0);
    final viewPadding = MediaQuery.paddingOf(context);
    final listPadding = embedded
        ? const EdgeInsets.all(OmiSpacing.md)
        : EdgeInsets.fromLTRB(
            OmiSpacing.md,
            viewPadding.top + kToolbarHeight + OmiSpacing.sm,
            OmiSpacing.md,
            viewPadding.bottom + OmiSpacing.xl,
          );
    final list = ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: listPadding,
      itemCount: headerCount + rowCount,
      itemBuilder: (context, index) {
        if (inlineActions && index == 0) return Row(mainAxisAlignment: MainAxisAlignment.end, children: actions!);
        if (index < headerCount) return children[index - (inlineActions ? 1 : 0)];
        return rowBuilder!(context, index - headerCount);
      },
    );
    final content = onRefresh == null ? list : RefreshIndicator(onRefresh: onRefresh!, child: list);
    if (embedded) return content;
    return Scaffold(
      backgroundColor: HmColors.page,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        flexibleSpace: const HmNavGlass(bottomBorder: false),
        centerTitle: true,
        leadingWidth: 60,
        leading: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Center(
            child: OmiBackButton.circled(
              color: HmColors.text,
              fillColor: HmColors.isDark ? HmColors.tabBarGlass : HmColors.glassStrong,
              border: Border.all(
                color: HmColors.isDark ? HmColors.tabBarBorder : HmColors.glassBorder,
                width: 1.0,
              ),
              boxShadow: HmColors.cardShadowForTheme,
            ),
          ),
        ),
        title: Text(title, style: HmType.section),
        actions: actions,
      ),
      body: HmBackground(
        child: content,
      ),
    );
  }
}

class WorkshopSettingsPage extends StatefulWidget {
  const WorkshopSettingsPage({super.key, required this.api});
  final WorkshopApi api;

  @override
  State<WorkshopSettingsPage> createState() => _WorkshopSettingsPageState();
}

class _WorkshopSettingsPageState extends State<WorkshopSettingsPage> {
  final _instructions = TextEditingController();
  WorkshopJson? _settings;
  Object? _error;
  bool _saving = false;
  bool _initialEnabled = false;
  bool _initialAutoCover = false;
  String _initialGenerateTime = '';
  String _initialInstructions = '';

  bool get _isDirty {
    final settings = _settings;
    if (settings == null) return false;
    return (settings['enabled'] as bool) != _initialEnabled ||
        (settings['auto_cover'] as bool) != _initialAutoCover ||
        (settings['generate_time'] as String) != _initialGenerateTime ||
        _instructions.text.trim() != _initialInstructions.trim();
  }

  void _onInstructionsChanged() => setState(() {});

  @override
  void initState() {
    super.initState();
    _instructions.addListener(_onInstructionsChanged);
    _load();
  }

  @override
  void dispose() {
    _instructions.removeListener(_onInstructionsChanged);
    _instructions.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final settings = (await widget.api.settings())['settings'] as WorkshopJson;
      if (!mounted) return;
      final instructions = settings['instructions'] as String;
      _instructions.text = instructions;
      setState(() {
        _settings = settings;
        _initialEnabled = settings['enabled'] as bool;
        _initialAutoCover = settings['auto_cover'] as bool;
        _initialGenerateTime = settings['generate_time'] as String;
        _initialInstructions = instructions;
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  Future<void> _save() async {
    if (_saving || _settings == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final settings = await widget.api.saveSettings({..._settings!, 'instructions': _instructions.text.trim()});
      if (!mounted) return;
      final savedInstructions = settings['instructions'] as String;
      _instructions.text = savedInstructions;
      setState(() {
        _settings = settings;
        _initialEnabled = settings['enabled'] as bool;
        _initialAutoCover = settings['auto_cover'] as bool;
        _initialGenerateTime = settings['generate_time'] as String;
        _initialInstructions = savedInstructions;
      });
      OmiFeedback.confirm(context, context.l10n.saved);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    String label(String zh, String en) => workshopLabel(context, zh, en);
    return PopScope<Object?>(
      canPop: !_isDirty || _saving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        if (await confirmDiscardChanges(context) && mounted) {
          navigator.pop();
        }
      },
      child: WorkshopScaffold(
        title: label('自动成稿设置', 'Automatic draft settings'),
        children: [
          if (_error case final error?) WorkshopError(error: error, onRetry: settings == null ? _load : _save),
          if (settings == null && _error == null)
            const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: OmiSpacing.md),
                child: OmiSpinner(size: OmiSpinnerSize.small),
              ),
            ),
          if (settings != null) ...[
            HmSectionTitle(label('自动创作', 'Automation')),
            HmCard(
              padding: EdgeInsets.zero,
              corners: HmCard.radiusLg,
              margin: EdgeInsets.zero,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OmiSettingsRow.toggle(
                    leading: HmIconBadge(
                      icon: Icons.auto_awesome_outlined,
                      color: HmColors.primary,
                      size: 34,
                      roundedSquare: true,
                    ),
                    title: label('自动生成草稿', 'Generate drafts automatically'),
                    subtitle: label('每日结合录音与图谱自动撰写灵感草稿', 'Draft daily notes from your recordings'),
                    value: settings['enabled'] as bool,
                    onChanged: _saving ? null : (value) => setState(() => settings['enabled'] = value),
                  ),
                  Divider(height: 1, thickness: 1, indent: 64, color: HmColors.divider),
                  OmiSettingsRow.toggle(
                    leading: const HmIconBadge(
                      icon: Icons.image_outlined,
                      color: HmColors.calories,
                      size: 34,
                      roundedSquare: true,
                    ),
                    title: label('自动生成封面', 'Generate covers automatically'),
                    subtitle: label('为生成的每日草稿自动匹配封面图', 'Create matching cover images for drafts'),
                    value: settings['auto_cover'] as bool,
                    onChanged: _saving ? null : (value) => setState(() => settings['auto_cover'] = value),
                  ),
                ],
              ),
            ),
            const SizedBox(height: OmiSpacing.md),
            HmGroup(
              children: [
                HmRow(
                  icon: Icons.schedule_rounded,
                  color: HmColors.mood,
                  roundedIcon: true,
                  title: label('每日生成时间', 'Daily generation time'),
                  subtitle: label('北京时间 · 24 小时制', 'Beijing time · 24-hour'),
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: HmColors.chipBg,
                      borderRadius: OmiRadius.pillAll,
                    ),
                    child: Text(
                      settings['generate_time'] as String,
                      style: HmType.unit.copyWith(
                        color: HmColors.text,
                        fontWeight: FontWeight.w600,
                        fontFeatures: HmType.recordingDigits,
                      ),
                    ),
                  ),
                  onTap: _saving
                      ? null
                      : () async {
                          final parts = (settings['generate_time'] as String).split(':');
                          final time = await showHmTimePickerSheet(
                            context,
                            initialTime: TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])),
                            use24HourFormat: true,
                          );
                          if (time == null || !mounted) return;
                          setState(() => settings['generate_time'] =
                              '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}');
                        },
                ),
              ],
            ),
            const SizedBox(height: OmiSpacing.md),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: HmSectionTitle(label('成稿要求', 'Writing instructions'))),
                Text(
                  '${_instructions.text.length} / 2000',
                  style: HmType.caption.copyWith(fontFeatures: HmType.recordingDigits),
                ),
              ],
            ),
            HmCard(
              corners: HmCard.radiusLg,
              padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xs, OmiSpacing.md, OmiSpacing.sm),
              margin: EdgeInsets.zero,
              child: TextField(
                controller: _instructions,
                enabled: !_saving,
                maxLength: 2000,
                minLines: 4,
                maxLines: 6,
                style: HmType.body.copyWith(height: 1.5),
                decoration: InputDecoration(
                  hintText: label(
                    '例如：保持第一人称口播感与真实细节，少用空洞总结，控制篇幅在 500 字左右…',
                    'e.g. Keep a conversational tone with concrete examples and concise structure...',
                  ),
                  hintStyle: HmType.secondary.copyWith(color: HmColors.textTertiary, height: 1.45),
                  border: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: OmiSpacing.xs),
                ),
                buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
              ),
            ),
            const SizedBox(height: OmiSpacing.lg),
            HmPrimaryButton(
              color: HmColors.text,
              foregroundColor: HmColors.card,
              label: _saving ? label('保存中…', 'Saving...') : context.l10n.save,
              onPressed: _saving ? null : _save,
            ),
          ],
          if (!widget.api.usesMainSession) ...[
            const SizedBox(height: OmiSpacing.md),
            HmGroup(
              children: [
                HmRow(
                  icon: Icons.link_off_rounded,
                  roundedIcon: true,
                  destructive: true,
                  title: label('解除账号连接', 'Disconnect account'),
                  subtitle: WorkshopApi.origin.host,
                  showChevron: false,
                  onTap: _saving ? null : () => Navigator.pop(context, true),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

enum _ScheduleView { month, week, list }

typedef _ScheduleEntry = ({WorkshopJson item, DateTime date});

class WorkshopSchedulePage extends StatefulWidget {
  const WorkshopSchedulePage({super.key, required this.api, this.embedded = false, this.onScheduleChanged});
  final WorkshopApi api;
  final bool embedded;
  final Future<void> Function()? onScheduleChanged;

  @override
  State<WorkshopSchedulePage> createState() => _WorkshopSchedulePageState();
}

class _WorkshopSchedulePageState extends State<WorkshopSchedulePage> {
  List<WorkshopJson>? _items;
  Object? _error;
  DateTime _day = DateUtils.dateOnly(DateTime.now());
  bool _daySelected = false;
  late _ScheduleView _view = widget.embedded ? _ScheduleView.week : _ScheduleView.month;
  late _ScheduleView _calendarView = _view;
  bool _saving = false;
  int _loadRevision = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final revision = ++_loadRevision;
    try {
      final items = await widget.api.contents();
      if (!mounted || revision != _loadRevision) return;
      setState(() {
        _items = items;
        _error = null;
      });
    } catch (error) {
      if (mounted && revision == _loadRevision) setState(() => _error = error);
    }
  }

  Future<void> _edit([WorkshopJson? item]) async {
    if (_saving) return;
    final originalTitle = item?['title'] as String? ?? '';
    final originalAccount = item?['account_name'] as String? ?? '';
    final originalPlatform = item?['platform'] as String? ?? 'xiaohongshu';
    final originalDate = workshopScheduleDate(item ?? const {}) ?? DateTime(_day.year, _day.month, _day.day, 9);
    var title = originalTitle;
    var account = originalAccount;
    var platform = originalPlatform;
    var date = originalDate;
    var dateAnchor = originalDate;
    var editingDetails = item == null || originalTitle.trim().isEmpty;
    final category = (item?['category'] as String?)?.trim();
    const slots = [(9, 0), (12, 30), (18, 0), (20, 0), (21, 30)];
    final form = GlobalKey<FormState>();
    final platforms = {'xiaohongshu', 'wechat', 'weibo', 'douyin', 'bilibili', 'general', platform};
    final edit = await showOmiEditSheet<({String title, String account, String platform, DateTime date})>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          InputDecoration field(String label) => InputDecoration(
                labelText: label,
                filled: true,
                fillColor: HmColors.track,
                border: const OutlineInputBorder(borderRadius: OmiRadius.mdAll, borderSide: BorderSide.none),
              );
          String? requiredField(String? value) =>
              value == null || value.trim().isEmpty ? workshopLabel(context, '请填写此项', 'Required') : null;
          final formats = OmiDateFormat.of(context);
          final days = [
            for (var offset = -2; offset <= 2; offset++)
              DateTime(dateAnchor.year, dateAnchor.month, dateAnchor.day + offset),
          ].where((day) => day.year >= 2000 && day.year <= 2100);
          final subtitle =
              [workshopPlatform(platform), if (category != null && category.isNotEmpty) category].join(' · ');
          return OmiEditSheet(
            title: item == null ? workshopLabel(context, '新增排期', 'New schedule') : subtitle,
            actions: [
              if (item != null && !editingDetails)
                OmiIconButton(
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: context.l10n.edit,
                  color: HmColors.recordingLink,
                  onPressed: () => setSheetState(() => editingDetails = true),
                ),
            ],
            isDirty: title != originalTitle ||
                account != originalAccount ||
                platform != originalPlatform ||
                date != originalDate,
            child: SingleChildScrollView(
              child: Form(
                key: form,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (item != null && !editingDetails) ...[
                      Text(title, style: HmType.section.copyWith(height: 1.4)),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: HmStatusPill(
                          label: _scheduleStatusLabel(item['status']),
                          color: _scheduleStatusColor(item['status']),
                        ),
                      ),
                    ] else ...[
                      TextFormField(
                        initialValue: originalTitle,
                        maxLines: null,
                        decoration: field(workshopLabel(context, '标题', 'Title')),
                        onChanged: (value) => setSheetState(() => title = value),
                        validator: requiredField,
                      ),
                      const SizedBox(height: OmiSpacing.sm),
                      TextFormField(
                        initialValue: originalAccount,
                        decoration: field(workshopLabel(context, '发布账号', 'Publishing account')),
                        onChanged: (value) => setSheetState(() => account = value),
                        validator: item == null ? requiredField : null,
                      ),
                      const SizedBox(height: OmiSpacing.sm),
                      Text(workshopLabel(context, '发布平台', 'Platform'), style: HmType.unit),
                      Wrap(
                        spacing: OmiSpacing.xs,
                        children: [
                          for (final id in platforms)
                            OmiFilterChip(
                              label: workshopPlatform(id),
                              selected: platform == id,
                              selectedFill: HmColors.primaryFill,
                              selectedInk: HmColors.primaryInk,
                              idleFill: HmColors.track,
                              idleInk: HmColors.textSecondary,
                              borderRadius: OmiRadius.mdAll,
                              onSelected: () => setSheetState(() => platform = id),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: OmiSpacing.xs),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: OmiSpacing.xs,
                        children: [
                          Text(context.l10n.date, style: HmType.unit),
                          Text('${formats.date(date)} · ${formats.time(date)}',
                              style: HmType.unit.copyWith(color: HmColors.recordingLink)),
                        ],
                      ),
                      trailing: Icon(Icons.chevron_right_rounded, color: HmColors.recordingLink, size: 18),
                      onTap: () async {
                        FocusScope.of(context).unfocus();
                        final next = await pickWorkshopDateTime(context, initial: date);
                        if (context.mounted && next != null) setSheetState(() => dateAnchor = date = next);
                      },
                    ),
                    _quickChoices([
                      for (final day in days)
                        OmiFilterChip(
                          label: MaterialLocalizations.of(context).formatShortMonthDay(day),
                          semanticsLabel: formats.date(day),
                          selected: DateUtils.isSameDay(date, day),
                          selectedFill: HmColors.primaryFill,
                          selectedInk: HmColors.primaryInk,
                          idleFill: HmColors.page,
                          idleInk: HmColors.textSecondary,
                          borderRadius: OmiRadius.mdAll,
                          onSelected: () => setSheetState(() {
                            date = DateTime(day.year, day.month, day.day, date.hour, date.minute);
                          }),
                        ),
                    ]),
                    const SizedBox(height: OmiSpacing.sm),
                    Row(children: [
                      Icon(Icons.access_time_rounded, size: 14, color: HmColors.textSecondary),
                      const SizedBox(width: OmiSpacing.xxs),
                      Text(context.l10n.time, style: HmType.unit),
                    ]),
                    _quickChoices([
                      for (final (hour, minute) in slots)
                        OmiFilterChip(
                          label: formats.time(DateTime(date.year, date.month, date.day, hour, minute)),
                          selected: date.hour == hour && date.minute == minute,
                          selectedFill: HmColors.mint,
                          selectedInk: HmColors.mintInk,
                          idleFill: HmColors.page,
                          idleInk: HmColors.textSecondary,
                          borderRadius: OmiRadius.mdAll,
                          onSelected: () => setSheetState(() {
                            date = DateTime(date.year, date.month, date.day, hour, minute);
                          }),
                        ),
                    ]),
                    const SizedBox(height: OmiSpacing.sm),
                    SizedBox(
                      width: double.infinity,
                      child: HmPrimaryButton(
                        label: item == null ? workshopLabel(context, '加入日历', 'Add to calendar') : context.l10n.done,
                        onPressed: () {
                          if (form.currentState?.validate() != true) return;
                          Navigator.pop(sheetContext,
                              (title: title.trim(), account: account.trim(), platform: platform, date: date));
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (edit == null || !mounted) return;
    if (!editingDetails && item != null && workshopScheduleDate(item) != null) {
      if (edit.date != originalDate) {
        await _write(() => widget.api.rescheduleContent(item['id'] as String, edit.date), showDate: edit.date);
      }
      return;
    }
    await _write(
      () => widget.api.saveContent(
        id: item?['id'] as String?,
        title: edit.title,
        account: edit.account,
        platform: edit.platform,
        date: edit.date,
        assignSchedule: item != null && workshopScheduleDate(item) == null && item['status'] != 'published',
      ),
      showDate: edit.date,
    );
  }

  Future<void> _postpone(WorkshopJson item) async {
    final previous = workshopScheduleDate(item);
    if (previous == null || _saving) return;
    final next = await pickWorkshopDateTime(context, initial: previous);
    if (!mounted || next == null) return;
    if (!next.isAfter(previous)) {
      OmiFeedback.error(context, workshopLabel(context, '请选择晚于原排期的时间。', 'Choose a time after the original schedule.'));
      return;
    }
    await _write(() => widget.api.rescheduleContent(item['id'] as String, next), showDate: next);
  }

  Future<void> _write(Future<Object?> Function() action, {DateTime? showDate}) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await action();
      if (mounted) {
        if (showDate != null) {
          setState(() {
            _day = DateUtils.dateOnly(showDate);
            _daySelected = true;
          });
        }
        await Future.wait([_load(), if (widget.onScheduleChanged case final changed?) changed()]);
      }
    } catch (error) {
      if (mounted) OmiFeedback.error(context, workshopError(context, error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _move(int offset) => setState(() {
        _daySelected = false;
        if (_view == _ScheduleView.week) {
          _day = DateTime(_day.year, _day.month, _day.day + offset * 7);
          return;
        }
        final targetMonth = DateTime(_day.year, _day.month + offset);
        final lastDay = DateTime(targetMonth.year, targetMonth.month + 1, 0).day;
        _day = DateTime(targetMonth.year, targetMonth.month, _day.day.clamp(1, lastDay).toInt());
      });

  Color _scheduleStatusColor(Object? status) => switch (status) {
        'published' => HmColors.methodologyInk,
        'scheduled' => HmColors.recordingLink,
        'draft' || 'reviewing' => HmColors.recordingPeak,
        'rejected' => HmColors.danger,
        _ => HmColors.textTertiary,
      };

  Color _scheduleMarkerColor(Object? status) => switch (status) {
        'published' => HmColors.mint,
        'scheduled' => HmColors.primaryFill,
        'draft' || 'reviewing' => HmColors.scheduleSelected,
        _ => _scheduleStatusColor(status),
      };

  Widget _quickChoices(List<Widget> choices) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(spacing: OmiSpacing.xxs, children: choices),
      );

  String _scheduleStatusLabel(Object? value) => switch (value) {
        'draft' => workshopLabel(context, '草稿', 'Draft'),
        'reviewing' => workshopLabel(context, '审核中', 'In review'),
        'scheduled' => workshopLabel(context, '已排期', 'Scheduled'),
        'published' => workshopLabel(context, '已发布', 'Published'),
        'rejected' => workshopLabel(context, '已拒绝', 'Rejected'),
        final String status => status,
        _ => workshopLabel(context, '状态未知', 'Unknown status'),
      };

  Widget _scheduleEntry(_ScheduleEntry entry) {
    final item = entry.item;
    final date = entry.date;
    final color = _scheduleStatusColor(item['status']);
    final label = _scheduleStatusLabel(item['status']);
    final canEdit = !_saving && item['status'] != 'published';
    final category = (item['category'] as String?)?.trim();
    final platform = workshopPlatform(item['platform'] as String);
    final subtitle = category == null || category.isEmpty ? platform : '$platform · $category';
    final statusText = Text(label, style: HmType.caption.copyWith(color: color, fontWeight: FontWeight.w600));
    return InkWell(
      onTap: canEdit ? () => _edit(item) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md, vertical: OmiSpacing.sm),
        child: Row(
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48),
              child: Text(
                OmiDateFormat.of(context).time(date),
                style: HmType.unit.copyWith(
                  color: HmColors.text,
                  fontWeight: FontWeight.w600,
                  fontFeatures: HmType.recordingDigits,
                ),
              ),
            ),
            Container(
              width: 4,
              height: 28,
              decoration: BoxDecoration(color: _scheduleMarkerColor(item['status']), borderRadius: OmiRadius.pillAll),
            ),
            const SizedBox(width: OmiSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item['title'] as String, style: HmType.cardTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(subtitle, style: HmType.caption, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            const SizedBox(width: OmiSpacing.xxs),
            if (item['status'] != 'published')
              PopupMenuButton<String>(
                tooltip: '$label · ${workshopLabel(context, '排期操作', 'Schedule actions')}',
                enabled: !_saving,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.xxs),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        statusText,
                        const SizedBox(width: OmiSpacing.sm),
                        const Icon(Icons.chevron_right_rounded, size: 16, color: HmColors.textTertiary),
                      ],
                    ),
                  ),
                ),
                onSelected: (action) {
                  switch (action) {
                    case 'edit':
                      _edit(item);
                    case 'postpone':
                      _postpone(item);
                    case 'publish':
                      _write(() => widget.api.markPublished(item['id'] as String));
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'edit', child: Text(workshopLabel(context, '调整排期', 'Reschedule'))),
                  PopupMenuItem(value: 'postpone', child: Text(workshopLabel(context, '延期', 'Postpone'))),
                  PopupMenuItem(value: 'publish', child: Text(workshopLabel(context, '标记已发布', 'Mark as published'))),
                ],
              )
            else
              statusText,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dates = MaterialLocalizations.of(context);
    String label(String zh, String en) => workshopLabel(context, zh, en);
    final month = DateTime(_day.year, _day.month);
    final week = DateTime(_day.year, _day.month, _day.day - (_day.weekday - 1));
    final first =
        _view == _ScheduleView.month ? DateTime(month.year, month.month, month.day - (month.weekday - 1)) : week;
    final monthDays = DateUtils.getDaysInMonth(month.year, month.month);
    final days = _view == _ScheduleView.month ? ((month.weekday - 1 + monthDays + 6) ~/ 7) * 7 : 7;
    final weekEnd = DateTime(week.year, week.month, week.day + 6);
    final periodTitle = _view == _ScheduleView.week
        ? '${dates.formatShortMonthDay(week)} – ${dates.formatShortMonthDay(weekEnd)}'
        : dates.formatMonthYear(_day);
    final items = _items ?? const <WorkshopJson>[];
    final unscheduled = <WorkshopJson>[];
    final entries = <_ScheduleEntry>[
      for (final item in items)
        if (workshopScheduleDate(item) case final date?) (item: item, date: date),
    ]..sort((a, b) => a.date.compareTo(b.date));
    for (final item in items) {
      if (workshopScheduleDate(item) == null) unscheduled.add(item);
    }
    final byDay = <DateTime, List<_ScheduleEntry>>{};
    final monthCounts = <Object?, int>{};
    for (final entry in entries) {
      byDay.putIfAbsent(DateUtils.dateOnly(entry.date), () => []).add(entry);
      if (entry.date.year == month.year && entry.date.month == month.month) {
        monthCounts.update(entry.item['status'], (count) => count + 1, ifAbsent: () => 1);
      }
    }
    final groups = _view == _ScheduleView.list || (!_daySelected && _view == _ScheduleView.month)
        ? byDay.entries.where((entry) => entry.key.year == month.year && entry.key.month == month.month)
        : !_daySelected
            ? byDay.entries.where((entry) => !entry.key.isBefore(week) && !entry.key.isAfter(weekEnd))
            : [MapEntry(_day, byDay[_day] ?? const <_ScheduleEntry>[])];
    final today = DateUtils.dateOnly(DateTime.now());
    final weekdays = label('一二三四五六日', '');
    final periodNavigation = Row(children: [
      IconButton(
        onPressed: () => _move(-1),
        icon: const Icon(Icons.chevron_left_rounded, size: 20),
        color: HmColors.textSecondary,
        tooltip: dates.previousPageTooltip,
      ),
      Flexible(
        fit: _view == _ScheduleView.list ? FlexFit.tight : FlexFit.loose,
        child: Text(periodTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: HmType.secondary.copyWith(
              color: HmColors.text,
              fontWeight: FontWeight.w600,
              fontFeatures: HmType.recordingDigits,
            )),
      ),
      IconButton(
        onPressed: () => _move(1),
        icon: const Icon(Icons.chevron_right_rounded, size: 20),
        color: HmColors.textSecondary,
        tooltip: dates.nextPageTooltip,
      ),
    ]);
    final periodControls = Row(children: [
      Expanded(child: periodNavigation),
      if (_view != _ScheduleView.list)
        _scheduleSwitch<_ScheduleView>(
          value: _view,
          labels: {_ScheduleView.week: label('周', 'Week'), _ScheduleView.month: label('月', 'Month')},
          onChanged: (view) => setState(() => _view = _calendarView = view),
        ),
    ]);
    return WorkshopScaffold(
      title: label('内容排期', 'Content schedule'),
      backToWorkshop: true,
      embedded: widget.embedded,
      onRefresh: _load,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: OmiSpacing.xxs,
          runSpacing: OmiSpacing.xs,
          children: [
            if (_items != null)
              Wrap(spacing: OmiSpacing.sm, children: [
                _scheduleStat(label('已发', 'Published'), monthCounts['published'] ?? 0, HmColors.methodologyInk),
                _scheduleStat(label('排期', 'Scheduled'), monthCounts['scheduled'] ?? 0, HmColors.recordingLink),
                _scheduleStat(label('待定', 'Pending'), unscheduled.length, HmColors.recordingPeak),
              ]),
            FilledButton.icon(
              onPressed: _saving ? null : _edit,
              style: FilledButton.styleFrom(
                backgroundColor: HmColors.text,
                foregroundColor: HmColors.card,
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.sm),
                shape: const StadiumBorder(),
                textStyle: HmType.unit.copyWith(fontWeight: FontWeight.w600),
              ),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: Text(label('新增', 'Add')),
            ),
            _scheduleSwitch<bool>(
              value: _view == _ScheduleView.list,
              labels: {false: label('日历', 'Calendar'), true: label('清单', 'List')},
              icons: const {false: Icons.calendar_today_outlined, true: Icons.format_list_bulleted_rounded},
              onChanged: (list) => setState(() => _view = list ? _ScheduleView.list : _calendarView),
            ),
          ],
        ),
        const SizedBox(height: OmiSpacing.sm),
        if (_view == _ScheduleView.list)
          periodControls
        else
          HmCard(
            corners: HmCard.radiusMd,
            padding: const EdgeInsets.fromLTRB(OmiSpacing.sm, OmiSpacing.sm, OmiSpacing.sm, OmiSpacing.md),
            child: Column(children: [
              periodControls,
              const SizedBox(height: OmiSpacing.sm),
              Row(
                children: [
                  for (var column = 0; column < 7; column++)
                    Expanded(
                      child: Text(weekdays.isEmpty ? dates.narrowWeekdays[(column + 1) % 7] : weekdays[column],
                          textAlign: TextAlign.center, style: HmType.caption.copyWith(fontWeight: FontWeight.w600)),
                    ),
                ],
              ),
              const SizedBox(height: OmiSpacing.xs),
              for (var row = 0; row < days ~/ 7; row++)
                Row(
                  children: List.generate(7, (column) {
                    final date = DateTime(first.year, first.month, first.day + row * 7 + column);
                    return Expanded(child: _dayButton(date, byDay[date] ?? const [], today: date == today));
                  }),
                ),
            ]),
          ),
        if (_error case final error?) WorkshopError(error: error, onRetry: _load),
        if (_items == null && _error == null)
          const Center(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: OmiSpacing.md),
              child: OmiSpinner(size: OmiSpinnerSize.small),
            ),
          ),
        if (_items != null && groups.isEmpty)
          _scheduleEmpty(
            label('当前日期范围内暂无排期', 'No schedules in this date range'),
            otherDate: entries.isEmpty
                ? null
                : entries.firstWhere((entry) => !entry.date.isBefore(today), orElse: () => entries.last).date,
          )
        else if (_items != null)
          for (final group in groups) _scheduleGroup(group, today),
        if (unscheduled.isNotEmpty) ...[
          HmSectionTitle(label('未排期', 'Unscheduled')),
          HmCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final item in unscheduled)
                  ListTile(
                    title: Text(item['title'] as String, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text(workshopPlatform(item['platform'] as String)),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: _saving ? null : () => _edit(item),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _scheduleGroup(MapEntry<DateTime, List<_ScheduleEntry>> group, DateTime today) {
    final date = OmiDateFormat.of(context).weekdayDate(group.key);
    final title = group.key == today ? '$date · ${context.l10n.today}' : date;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(OmiSpacing.xxs, OmiSpacing.xs, OmiSpacing.xxs, OmiSpacing.xs),
        child: Row(
          children: [
            Expanded(
              child:
                  Semantics(header: true, child: Text(title, style: HmType.unit.copyWith(fontWeight: FontWeight.w600))),
            ),
            if (_daySelected && group.key != today)
              TextButton(
                onPressed: () => setState(() => _day = today),
                child: Text(context.l10n.today, style: HmType.unit.copyWith(color: HmColors.recordingPeak)),
              ),
          ],
        ),
      ),
      if (group.value.isEmpty)
        _scheduleEmpty(workshopLabel(context, '当日暂无排期', 'No schedules for this day'))
      else
        HmCard(
          corners: HmCard.radiusSm,
          padding: EdgeInsets.zero,
          child: Column(children: [
            for (final (index, entry) in group.value.indexed) ...[
              if (index > 0) Divider(height: 1, thickness: .5, color: HmColors.divider),
              _scheduleEntry(entry),
            ],
          ]),
        ),
    ]);
  }

  Widget _scheduleEmpty(String message, {DateTime? otherDate}) => HmCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(message, style: HmType.secondary, textAlign: TextAlign.center),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: OmiSpacing.xs,
              children: [
                TextButton.icon(
                  onPressed: _saving ? null : _edit,
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: Text(workshopLabel(context, '新建排期', 'New schedule')),
                ),
                if (otherDate != null)
                  TextButton(
                    onPressed: () => setState(() {
                      _day = DateUtils.dateOnly(otherDate);
                      _daySelected = false;
                    }),
                    child: Text(workshopLabel(context, '查看有排期的日期', 'View scheduled dates')),
                  ),
              ],
            ),
          ],
        ),
      );

  Widget _scheduleSwitch<T extends Object>({
    required T value,
    required Map<T, String> labels,
    required ValueChanged<T> onChanged,
    Map<T, IconData>? icons,
  }) =>
      CupertinoSlidingSegmentedControl<T>(
        groupValue: value,
        backgroundColor: HmColors.segmentedTrack,
        thumbColor: HmColors.segmentedThumb,
        onValueChanged: (selection) {
          if (selection != null) onChanged(selection);
        },
        children: {
          for (final entry in labels.entries)
            entry.key: Padding(
              padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.xs),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 32),
                child: Center(
                  widthFactor: 1,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (icons?[entry.key] case final icon?) ...[
                      Icon(icon, size: 13, color: entry.key == value ? HmColors.text : HmColors.textSecondary),
                      const SizedBox(width: OmiSpacing.xxs),
                    ],
                    Text(entry.value,
                        style: HmType.caption.copyWith(
                          color: entry.key == value ? HmColors.text : HmColors.textSecondary,
                          fontWeight: FontWeight.w600,
                        )),
                  ]),
                ),
              ),
            ),
        },
      );

  Widget _scheduleStat(String title, int count, Color color) => Text.rich(
        TextSpan(text: '$title  ', children: [
          TextSpan(text: '$count', style: TextStyle(color: color, fontWeight: FontWeight.w700)),
        ]),
        style: HmType.caption.copyWith(fontFeatures: HmType.recordingDigits),
      );

  Widget _dayButton(DateTime date, List<_ScheduleEntry> entries, {required bool today}) {
    final selected = DateUtils.isSameDay(date, _day);
    final inPeriod = _view == _ScheduleView.week || date.month == _day.month;
    final foreground = selected
        ? HmColors.card
        : today
            ? HmColors.accent
            : inPeriod
                ? HmColors.text
                : HmColors.textTertiary;
    return Semantics(
      label: MaterialLocalizations.of(context).formatFullDate(date),
      selected: selected,
      child: TextButton(
        style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          minimumSize: Size(0, _view == _ScheduleView.week ? 52 : 46),
          foregroundColor: foreground,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        onPressed: () => setState(() {
          _daySelected = !_daySelected || _day != date;
          _day = date;
        }),
        child: Container(
          constraints: const BoxConstraints(minHeight: 42),
          width: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: selected ? HmColors.text : (today ? HmColors.chipBg : null),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${date.day}',
                  style: HmType.unit.copyWith(
                    color: foreground,
                    fontFeatures: HmType.recordingDigits,
                    fontWeight: selected || today ? FontWeight.w600 : FontWeight.w400,
                  )),
              const SizedBox(height: 2),
              SizedBox(
                height: 6,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final _ in entries.take(3))
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1),
                        child: Icon(Icons.circle,
                            size: 5,
                            color: selected ? HmColors.card : HmColors.accent),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

typedef WorkshopSkillSelection = ({String reference, String title});

class WorkshopSkillsPage extends StatefulWidget {
  const WorkshopSkillsPage({super.key, required this.api, this.selecting = false, this.embedded = false});
  final bool selecting;
  final WorkshopApi api;
  final bool embedded;

  @override
  State<WorkshopSkillsPage> createState() => _WorkshopSkillsPageState();
}

class _WorkshopSkillsPageState extends State<WorkshopSkillsPage> {
  late Future<WorkshopJson> _settings = widget.api.skillOptions();
  bool _mine = false;
  String? _category;
  String? _source;
  String? _expandedReference;
  bool _expandFirst = true;
  String _query = '';
  bool _showFilters = false;
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _sourceKey(WorkshopJson skill) {
    if (skill['source'] == 'package') {
      final provider = skill['provider'];
      return provider is String && provider.isNotEmpty ? 'platform' : 'package';
    }
    return skill['is_official'] == true ? 'builtin' : 'community';
  }

  Future<void> _reload() async {
    final request = widget.api.skillOptions();
    setState(() => _settings = request);
    try {
      await request;
    } catch (_) {
      // The FutureBuilder displays the request error and retry action.
    }
  }

  @override
  Widget build(BuildContext context) {
    String label(String zh, String en) => workshopLabel(context, zh, en);
    return FutureBuilder(
      future: _settings,
      builder: (context, snapshot) {
        final options = snapshot.data;
        final mine = options == null ? const <WorkshopJson>[] : workshopRows(options['my_skills']);
        final items = options == null ? const <WorkshopJson>[] : workshopRows(options['shared_skills']);
        final categories = options == null ? const <WorkshopJson>[] : workshopRows(options['categories']);
        final sources = options == null ? const <WorkshopJson>[] : workshopRows(options['sources']);
        final category = categories.any((item) => item['key'] == _category) ? _category : null;
        final source = sources.any((item) => item['key'] == _source) ? _source : null;
        final sourceLabels = {for (final item in sources) item['key']: item['label'] as String};
        final categoryLabels = {for (final item in categories) item['key']: item['label'] as String};
        final visible = (_mine ? mine : items).where((skill) {
          if (category != null && skill['category'] != category) return false;
          if (source != null && _sourceKey(skill) != source) return false;
          if (_query.isEmpty) return true;
          final searchable = [
            skill['title'],
            skill['label'],
            skill['description'],
            skill['desc'],
            skill['external_skill_id'],
            ...(skill['tags'] as List? ?? const []),
          ].whereType<String>().join(' ').toLowerCase();
          return searchable.contains(_query);
        }).toList(growable: false);
        final expanded = _expandFirst && !widget.selecting && _query.isEmpty && source == null && visible.isNotEmpty
            ? visible.first['ref_id'] as String
            : _expandedReference;
        return WorkshopScaffold(
          title: label('运营方法论', 'Methodology'),
          backToWorkshop: true,
          embedded: widget.embedded,
          onRefresh: _reload,
          rowCount: visible.length,
          rowBuilder: (context, index) {
            final skill = visible[index];
            final reference = skill['ref_id'] as String;
            return HmCard(
              key: ValueKey(reference),
              corners: HmCard.radiusMd,
              padding: EdgeInsets.zero,
              margin: const EdgeInsets.only(bottom: OmiSpacing.sm),
              child: _skillCard(skill, categoryLabels[skill['category']], sourceLabels[_sourceKey(skill)],
                  expanded: expanded == reference),
            );
          },
          actions: [
            if (options != null)
              OmiIconButton(
                icon: Icon(_showFilters ? Icons.close_rounded : Icons.tune_rounded, size: 20),
                label: _showFilters ? label('收起搜索和来源', 'Hide search and source') : label('搜索和来源', 'Search and source'),
                color: HmColors.textSecondary,
                onPressed: () => setState(() => _showFilters = !_showFilters),
              ),
          ],
          children: [
            CupertinoSlidingSegmentedControl<bool>(
              groupValue: _mine,
              backgroundColor: HmColors.segmentedTrack,
              thumbColor: HmColors.segmentedThumb,
              children: {
                false: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.sm, vertical: OmiSpacing.xs),
                  child: Text(label('运营 Skill', 'Publishing skills'), textAlign: TextAlign.center, style: HmType.unit),
                ),
                true: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.sm, vertical: OmiSpacing.xs),
                  child: Text(label('我的运营 Skill', 'My skills'), textAlign: TextAlign.center, style: HmType.unit),
                ),
              },
              onValueChanged: (selection) {
                if (selection == null) return;
                setState(() {
                  _mine = selection;
                  _category = null;
                  _expandedReference = null;
                  _expandFirst = true;
                });
              },
            ),
            if (snapshot.hasError) WorkshopError(error: snapshot.error!, onRetry: _reload),
            if (snapshot.connectionState == ConnectionState.waiting)
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: OmiSpacing.md),
                  child: OmiSpinner(size: OmiSpinnerSize.small),
                ),
              ),
            if (categories.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: OmiSpacing.xs),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    spacing: OmiSpacing.xs,
                    children: [
                      _categoryChip(context.l10n.all, category == null, null),
                      for (final entry in categoryLabels.entries)
                        _categoryChip(entry.value, category == entry.key, entry.key as String),
                    ],
                  ),
                ),
              ),
            if (_showFilters && options != null) ...[
              OmiSearchField(
                controller: _searchController,
                placeholder: label('搜索运营 Skill', 'Search publishing skills'),
                onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
              ),
              if (sources.isNotEmpty)
                DropdownButton<String>(
                  isExpanded: true,
                  value: source ?? '',
                  items: [
                    DropdownMenuItem(value: '', child: Text(label('全部来源', 'All sources'))),
                    for (final item in sources)
                      DropdownMenuItem(value: item['key'] as String, child: Text(item['label'] as String)),
                  ],
                  onChanged: (value) => setState(() => _source = value == '' ? null : value),
                ),
            ] else if (_query.isNotEmpty || source != null)
              Align(
                alignment: Alignment.centerLeft,
                child: OmiButton.tertiary(
                  label: label('清除搜索和来源筛选', 'Clear search and source filters'),
                  onPressed: () => setState(() {
                    _searchController.clear();
                    _query = '';
                    _source = null;
                  }),
                ),
              ),
            if (snapshot.connectionState == ConnectionState.done && options != null && visible.isEmpty)
              OmiEmptyState(
                icon: Icons.auto_stories_outlined,
                title: label('没有符合条件的运营 Skill', 'No matching publishing skills'),
              ),
          ],
        );
      },
    );
  }

  Widget _categoryChip(String label, bool selected, String? value) => OmiFilterChip(
        label: label,
        selected: selected,
        onSelected: () => setState(() {
          _category = value;
          _expandedReference = null;
          _expandFirst = true;
        }),
        selectedFill: HmColors.text,
        selectedInk: HmColors.card,
        idleFill: HmColors.isDark ? HmColors.card : HmColors.glassStrong,
        idleInk: HmColors.textSecondary,
        borderRadius: OmiRadius.pillAll,
      );

  Widget _skillCard(WorkshopJson skill, String? category, String? sourceLabel, {required bool expanded}) {
    final reference = skill['ref_id'] as String;
    final title = (skill['title'] ?? skill['label']) as String;
    final source =
        skill['source_display_label'] ?? (_sourceKey(skill) == 'community' ? skill['username'] : null) ?? sourceLabel;
    final hasCategory = category != null && category.isNotEmpty;
    final sourceName = source is String ? source.trim() : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: expanded,
          child: InkWell(
            onTap: () => setState(() {
              _expandFirst = false;
              _expandedReference = expanded ? null : reference;
            }),
            child: Padding(
              padding: const EdgeInsets.all(OmiSpacing.md),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (hasCategory || sourceName.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: OmiSpacing.xxs),
                            child: Text.rich(
                              TextSpan(children: [
                                if (hasCategory)
                                  TextSpan(
                                      text: category,
                                      style: TextStyle(color: HmColors.methodologyInk, fontWeight: FontWeight.w600)),
                                if (sourceName.isNotEmpty) TextSpan(text: hasCategory ? ' · $sourceName' : sourceName),
                              ]),
                              style: HmType.caption,
                            ),
                          ),
                        Text(title, style: HmType.cardTitle.copyWith(height: 1.3)),
                      ],
                    ),
                  ),
                  const SizedBox(width: OmiSpacing.sm),
                  ExcludeSemantics(
                    child: Padding(
                      padding: const EdgeInsets.only(top: OmiSpacing.xxs),
                      child: Icon(expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                          color: HmColors.textTertiary, size: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (expanded) ...[
          Divider(height: 1, thickness: .5, color: HmColors.divider),
          Padding(
            padding: const EdgeInsets.all(OmiSpacing.md),
            child: _WorkshopSkillDetail(
                key: ValueKey((reference, _settings)), api: widget.api, skill: skill, selecting: widget.selecting),
          ),
        ],
      ],
    );
  }
}

class _WorkshopSkillDetail extends StatefulWidget {
  const _WorkshopSkillDetail({super.key, required this.api, required this.skill, required this.selecting});
  final bool selecting;
  final WorkshopApi api;
  final WorkshopJson skill;

  @override
  State<_WorkshopSkillDetail> createState() => _WorkshopSkillDetailState();
}

class _WorkshopSkillDetailState extends State<_WorkshopSkillDetail> {
  String get _reference => widget.skill['ref_id'] as String;
  WorkshopSkillSelection get _selection =>
      (reference: _reference, title: (widget.skill['title'] ?? widget.skill['label']) as String);
  late Future<WorkshopJson> _detail = widget.api.skill(_reference);
  bool _saving = false;
  bool _choosingRecording = false;

  Future<void> _chooseRecording() async {
    if (_choosingRecording) return;
    setState(() => _choosingRecording = true);
    final owner = SharedPreferencesUtil().uid;
    final selection = _selection;
    try {
      final recording = await showOmiSheet<ServerConversation>(
        context: context,
        title: context.l10n.recordings,
        builder: (_) => const ChatRecordingPicker(),
      );
      if (!mounted || recording == null || owner != SharedPreferencesUtil().uid) return;
      final result = await getConversationByIdResult(recording.id);
      if (!mounted || owner != SharedPreferencesUtil().uid) return;
      final conversation = result.item;
      if (!result.ok || conversation == null || conversation.isLocked || conversation.isHiddenFromDefaultList) {
        OmiFeedback.error(context, context.l10n.failedTryAgain);
        return;
      }
      final clips = conversation.transcriptSegments
          .where((clip) =>
              clip.text.trim().isNotEmpty &&
              clip.start.isFinite &&
              clip.end.isFinite &&
              clip.start >= 0 &&
              clip.end > clip.start)
          .toList();
      if (clips.isEmpty) {
        OmiFeedback.info(context, workshopLabel(context, '这条录音暂无可用逐字稿', 'This recording has no usable transcript'));
        return;
      }
      final clip = await showOmiSheet<TranscriptSegment>(
        context: context,
        title: workshopLabel(context, '选择成稿片段', 'Choose an excerpt'),
        builder: (sheetContext) => FractionallySizedBox(
          heightFactor: .75,
          child: ListView.builder(
            itemCount: clips.length,
            itemBuilder: (context, index) {
              final clip = clips[index];
              return HmRow(
                title: clip.text.trim(),
                subtitle: OmiDuration.compact(clip.start.floor(), context.l10n),
                onTap: () => Navigator.pop(sheetContext, clip),
              );
            },
          ),
        ),
      );
      if (!mounted || clip == null || owner != SharedPreferencesUtil().uid) return;
      await openWorkshopRecording(context, conversation.id, [clip.id], clip.text, skill: selection);
    } catch (error) {
      if (mounted && owner == SharedPreferencesUtil().uid) OmiFeedback.error(context, workshopError(context, error));
    } finally {
      if (mounted) setState(() => _choosingRecording = false);
    }
  }

  Future<void> _enable() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final settings = (await widget.api.settings())['settings'] as WorkshopJson;
      final ids = List<String>.from(settings['skill_ids'] as List).toSet()..add(_reference);
      await widget.api.saveSettings({...settings, 'skill_ids': ids.toList()});
      if (mounted) OmiFeedback.confirm(context, context.l10n.saved);
    } catch (error) {
      if (mounted) OmiFeedback.error(context, workshopError(context, error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _detail,
        builder: (context, snapshot) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: OmiSpacing.sm,
          children: [
            if (snapshot.hasError)
              WorkshopError(
                  error: snapshot.error!, onRetry: () => setState(() => _detail = widget.api.skill(_reference)))
            else if (snapshot.hasData) ...[
              MarkdownBody(
                data: snapshot.data!['content'] as String,
                selectable: true,
                styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
                  p: HmType.unit.copyWith(fontWeight: FontWeight.w400, height: 1.5),
                  h1: HmType.section,
                  h2: HmType.cardTitle.copyWith(height: 1.25),
                  h3: HmType.unit.copyWith(color: HmColors.text, fontWeight: FontWeight.w600),
                  h2Padding: const EdgeInsets.only(top: OmiSpacing.xxs),
                  h3Padding: const EdgeInsets.only(top: OmiSpacing.xxs),
                  blockSpacing: OmiSpacing.sm,
                  listBullet: HmType.secondary,
                  strong: TextStyle(color: HmColors.text, fontWeight: FontWeight.w600),
                ),
              ),
              OmiButton(
                expand: true,
                colors: OmiButtonColors(background: HmColors.text, foreground: HmColors.card),
                label: widget.selecting
                    ? workshopLabel(context, '用于本次成稿', 'Use for this draft')
                    : workshopLabel(context, '按此方法生成草稿', 'Create a draft with this skill'),
                onPressed: widget.selecting
                    ? () => Navigator.pop(context, _selection)
                    : (_choosingRecording ? null : _chooseRecording),
              ),
              if (!widget.selecting)
                Wrap(
                  spacing: OmiSpacing.xs,
                  children: [
                    TextButton(
                      onPressed: _saving ? null : _enable,
                      child: Text(workshopLabel(context, '用于自动成稿', 'Use for automatic drafts')),
                    ),
                    TextButton(
                      onPressed: () {
                        final title = _selection.title;
                        final content = snapshot.data!['content'] as String;
                        final excerpt = String.fromCharCodes(content.runes.take(1800));
                        _openWorkshopChat(
                          context,
                          title,
                          workshopLabel(context, '请用「$title」帮我策划内容。\n\n$excerpt',
                              'Help me plan content using “$title”.\n\n$excerpt'),
                        );
                      },
                      child: Text(workshopLabel(context, '问问 Hollamuse', 'Ask Hollamuse')),
                    ),
                  ],
                ),
            ] else
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: OmiSpacing.sm),
                  child: OmiSpinner(size: OmiSpinnerSize.small),
                ),
              ),
          ],
        ),
      );
}

String? _trendSnapshotLabel(BuildContext context, WorkshopJson item) {
  final peak = item['peakAt'];
  final raw = peak ?? item['lastSeenAt'];
  final date = raw is String ? DateTime.tryParse(raw)?.toLocal() : null;
  if (date == null) return null;
  final time = OmiDateFormat.of(context).timestamp(date);
  return peak == null
      ? workshopLabel(context, '最近快照 $time', 'Last snapshot $time')
      : workshopLabel(context, '峰值快照 $time', 'Peak snapshot $time');
}

class WorkshopTrendsPage extends StatefulWidget {
  const WorkshopTrendsPage({super.key, required this.api, this.embedded = false});
  final WorkshopApi api;
  final bool embedded;

  @override
  State<WorkshopTrendsPage> createState() => _WorkshopTrendsPageState();
}

class _WorkshopTrendsPageState extends State<WorkshopTrendsPage> {
  List<String>? _platforms;
  String? _platform;
  Future<WorkshopJson>? _hot;
  Future<WorkshopJson>? _live;
  bool _previous = false;
  Object? _error;
  (String?, String, String, Object?)? _expandedTrendKey;
  bool _expandFirst = true;
  int _loadRevision = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final revision = ++_loadRevision;
    try {
      final platforms = await widget.api.hotPlatforms();
      if (!mounted || revision != _loadRevision) return;
      setState(() {
        _platforms = platforms;
        _error = null;
      });
      _select(platforms.contains(_platform) ? _platform : null, refresh: true);
    } catch (error) {
      if (mounted && revision == _loadRevision) setState(() => _error = error);
      return;
    }
    try {
      await _hot;
    } catch (_) {
      // The list displays the snapshot error and its retry control.
    }
  }

  void _select(String? platform, {bool refresh = false}) => setState(() {
        if (_platform != platform) {
          _expandedTrendKey = null;
          _expandFirst = true;
        }
        _platform = platform;
        if (refresh) _live = null;
        _hot = _platforms?.isEmpty != false
            ? null
            : !_previous
                ? (_live ??= _loadLive())
                : platform == null
                    ? _loadAllHistory()
                    : _loadHistory(platform);
      });

  void _toggleHistory() {
    _previous = !_previous;
    _expandedTrendKey = null;
    _expandFirst = true;
    _select(_platform);
  }

  Future<WorkshopJson> _loadLive() async {
    final response = await widget.api.hot(_platforms!);
    if (response['success'] != true) throw WorkshopFailure(502, response['error'] as String?);
    return response;
  }

  Future<WorkshopJson> _loadHistory(String platform) async {
    final response = await widget.api.hotHistory(platform);
    if (response['success'] != true) throw WorkshopFailure(502, response['error'] as String?);
    if ((response['data'] as WorkshopJson)['platform'] != platform) {
      throw const FormatException('Historical trend response platform mismatch');
    }
    return response;
  }

  Future<WorkshopJson> _loadAllHistory() async {
    final results = await Future.wait([
      for (final platform in _platforms!)
        _loadHistory(platform).then<Object>((response) => {'platform': platform, 'response': response}).catchError(
              (Object error) => {'platform': platform, 'error': error},
            ),
    ]);
    final items = <WorkshopJson>[];
    final errors = <String, String>{};
    for (final result in results) {
      final row = result as Map<String, Object>;
      final platform = row['platform'] as String;
      if (row['error'] case final error?) {
        errors[platform] =
            error is WorkshopFailure && error.message != null ? error.message! : 'Historical trend request failed';
        continue;
      }
      final response = row['response'] as WorkshopJson;
      final data = response['data'] as WorkshopJson;
      items.addAll(workshopRows(data['items']));
    }
    return {
      'data': {'items': items},
      'platform_errors': errors,
      'fetched_at': DateTime.now().toIso8601String(),
    };
  }

  List<WorkshopJson> _sortByOpportunity(List<WorkshopJson> items) {
    num score(WorkshopJson item) {
      final raw = _previous ? item['peakScore'] : item['opportunityScore'] ?? item['opportunity_score'];
      final score = num.tryParse('$raw');
      return score == null || !score.isFinite ? 0 : score;
    }

    final ranked = items.indexed.map((entry) => (index: entry.$1, item: entry.$2, score: score(entry.$2))).toList()
      ..sort((left, right) {
        final difference = right.score.compareTo(left.score);
        return difference == 0 ? left.index.compareTo(right.index) : difference;
      });
    return [for (final row in ranked) row.item];
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _hot,
        builder: (context, snapshot) {
          final response = snapshot.connectionState == ConnectionState.done ? snapshot.data : null;
          final data = response?['data'] as WorkshopJson?;
          final Object? rows;
          if (_previous) {
            rows = data?['items'];
          } else if (_platform == null) {
            rows = data;
          } else {
            rows = data?[_platform];
          }
          final List<WorkshopJson> suppliedItems;
          if (rows == null) {
            suppliedItems = const [];
          } else if (rows is List) {
            suppliedItems = workshopRows(rows);
          } else if (rows is WorkshopJson) {
            suppliedItems = [
              for (final entry in rows.entries)
                for (final item in workshopRows(entry.value)) {...item, 'platform': item['platform'] ?? entry.key},
            ];
          } else {
            throw const FormatException('Unexpected hot trend collection');
          }
          final items = _sortByOpportunity(suppliedItems);
          final platformErrors = response?['platform_errors'] as WorkshopJson? ?? const <String, dynamic>{};
          final sourceError = _platform == null ? null : platformErrors[_platform] as String?;
          final fetchedAt = DateTime.tryParse(response?['fetched_at'] as String? ?? '')?.toLocal();
          final showFooter = fetchedAt != null && items.isNotEmpty;
          return WorkshopScaffold(
            title: workshopLabel(context, '全域热榜', 'Trending topics'),
            backToWorkshop: true,
            embedded: widget.embedded,
            onRefresh: _load,
            actions: [
              if (_platforms?.isNotEmpty == true)
                OmiIconButton(
                  icon: Icon(_previous ? Icons.bolt_rounded : Icons.history_rounded, size: 20),
                  color: HmColors.textSecondary,
                  label: _previous
                      ? workshopLabel(context, '返回实时热榜', 'Return to live trends')
                      : workshopLabel(context, '查看近 7 天快照', 'View snapshots from the last 7 days'),
                  onPressed: _toggleHistory,
                ),
            ],
            rowCount: items.length + (showFooter ? 1 : 0),
            rowBuilder: (context, index) {
              if (index < items.length) return _trendRow(context, items[index], index, items.length);
              final time = OmiDateFormat.of(context).timestamp(fetchedAt!);
              return Padding(
                padding: const EdgeInsets.only(top: OmiSpacing.sm),
                child: Text(workshopLabel(context, '读取于 $time', 'Retrieved $time'), style: HmType.caption),
              );
            },
            children: [
              if (_platforms case final platforms? when platforms.isNotEmpty)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    spacing: 6,
                    children: [
                      for (final platform in [null, ...platforms])
                        OmiFilterChip(
                          label: platform == null ? context.l10n.all : workshopPlatform(platform),
                          selected: _platform == platform,
                          onSelected: () => _select(platform),
                          selectedFill: HmColors.text,
                          selectedInk: HmColors.card,
                          idleFill: HmColors.isDark ? HmColors.card : HmColors.glassStrong,
                          idleInk: HmColors.textSecondary,
                          borderRadius: OmiRadius.pillAll,
                        ),
                    ],
                  ),
                ),
              if (_error case final error?) WorkshopError(error: error, onRetry: _load),
              if (_previous)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: OmiSpacing.xs),
                  child:
                      Text(workshopLabel(context, '近 7 天快照', 'Snapshots from the last 7 days'), style: HmType.caption),
                ),
              if (_platforms?.isEmpty == true)
                Text(workshopLabel(context, '网页账号未启用热榜来源', 'No trend sources enabled on your account')),
              if ((_platforms == null && _error == null) || snapshot.connectionState == ConnectionState.waiting)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: OmiSpacing.md),
                    child: OmiSpinner(size: OmiSpinnerSize.small),
                  ),
                ),
              if (snapshot.connectionState == ConnectionState.done && snapshot.hasError)
                WorkshopError(
                  error: snapshot.error!,
                  onRetry: () => _select(_platform, refresh: true),
                ),
              if (sourceError != null)
                WorkshopError(
                  error: WorkshopFailure(502, sourceError),
                  onRetry: () => _select(_platform, refresh: true),
                )
              else if (_platform == null && platformErrors.isNotEmpty)
                for (final entry in platformErrors.entries)
                  WorkshopError(
                    error: WorkshopFailure(502, '${workshopPlatform(entry.key)} · ${entry.value}'),
                    onRetry: () => _select(null, refresh: true),
                  )
              else if (response != null && items.isEmpty)
                OmiErrorState(
                  message: _previous
                      ? workshopLabel(context, '近 7 天暂无快照', 'No snapshots in the last 7 days')
                      : workshopLabel(context, '暂未返回热榜', 'No rankings available'),
                  onRetry: () => _select(_platform, refresh: true),
                ),
              if (items.isNotEmpty) const SizedBox(height: OmiSpacing.xs),
            ],
          );
        },
      );

  Widget _trendRow(BuildContext context, WorkshopJson item, int index, int count) {
    final platform = item['platform'] as String? ?? _platform;
    final title = item['title'] as String;
    final sourceUrl = item['url'] as String? ?? '';
    final sourceRank = item[_previous ? 'peakRank' : 'rank'];
    final displayedRank = _platform == null ? index + 1 : sourceRank;
    final key = (platform, title, sourceUrl, sourceRank);
    final expanded = _expandedTrendKey == key || (_expandFirst && index == 0);
    final rankedTop = displayedRank is int && displayedRank >= 1 && displayedRank <= 2;
    final heat = item[_previous ? 'peakHotDisplay' : 'hotDisplay'];
    final metadata = [
      if (platform != null) workshopPlatform(platform),
      if (heat != null && heat.toString().trim().isNotEmpty) heat.toString(),
      if (_previous)
        if (_trendSnapshotLabel(context, item) case final timestamp?) timestamp,
    ].join(' · ');
    const padding = 13.0;
    const badgeWidth = 22.0;
    const gap = 10.0;
    final rankLabel = '${displayedRank ?? '—'}';
    return HmCard(
      corners: HmCard.radiusSm,
      padding: EdgeInsets.zero,
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: expanded,
            child: InkWell(
              onTap: () => setState(() {
                _expandFirst = false;
                _expandedTrendKey = expanded ? null : key;
              }),
              child: Padding(
                padding: const EdgeInsets.all(padding),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: gap,
                  children: [
                    SizedBox(
                      width: badgeWidth,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Text(
                          rankLabel,
                          textAlign: TextAlign.center,
                          style: HmType.caption.copyWith(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            fontFeatures: HmType.recordingDigits,
                            color: rankedTop ? HmColors.accent : HmColors.textTertiary,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 4,
                        children: [
                          Text(
                            title,
                            style: OmiType.subhead.copyWith(
                              fontSize: 13.5,
                              color: HmColors.text,
                              fontWeight: FontWeight.w600,
                              height: 1.32,
                            ),
                          ),
                          if (metadata.isNotEmpty)
                            Text(metadata, style: HmType.caption.copyWith(fontFeatures: HmType.recordingDigits)),
                        ],
                      ),
                    ),
                    ExcludeSemantics(
                      child: Padding(
                        padding: const EdgeInsets.only(top: OmiSpacing.xxs),
                        child: Icon(expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                            color: HmColors.textTertiary, size: 16),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(padding + badgeWidth + gap, 0, padding, padding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: OmiSpacing.xs,
                children: [
                  if ((item['desc'] as String?) case final description? when description.trim().isNotEmpty)
                    Text(
                      description,
                      style: OmiType.footnote.copyWith(color: HmColors.textSecondary, height: 1.5),
                    ),
                  Wrap(
                    alignment: platform == null ? WrapAlignment.end : WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: OmiSpacing.xs,
                    runSpacing: OmiSpacing.xxs,
                    children: [
                      if (platform != null)
                        TextButton.icon(
                          onPressed: () => routeToPage(
                            context,
                            _WorkshopTrendDetail(item: item, api: widget.api, platform: platform),
                          ),
                          style: TextButton.styleFrom(
                            foregroundColor: HmColors.accent,
                            minimumSize: const Size(44, 40),
                            padding: EdgeInsets.zero,
                          ),
                          iconAlignment: IconAlignment.end,
                          icon: const Icon(Icons.north_east_rounded, size: 14),
                          label: Text(workshopLabel(context, '热点详情', 'Trend details')),
                        ),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: HmColors.text,
                          foregroundColor: HmColors.card,
                          minimumSize: const Size(44, 38),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          shape: const StadiumBorder(),
                        ),
                        onPressed:
                            platform == null ? null : () => _openTrendComposer(context, widget.api, item, platform),
                        icon: const Icon(Icons.event_available_outlined, size: 15),
                        label: Text(workshopLabel(context, '借势成稿', 'Write from trend')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

Future<bool> _saveTrendDraft(
  BuildContext context,
  WorkshopApi api,
  WorkshopJson item,
  String platform, {
  String initialBody = '',
}) async {
  const platforms = ['general', 'xiaohongshu', 'wechat', 'douyin', 'weibo', 'bilibili'];
  var target = platforms.contains(platform) ? platform : platforms.first;
  var body = initialBody;
  final entry = await showDialog<({String body, String target})>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => OmiDialogCard(
        title: workshopLabel(context, '保存草稿', 'Save draft'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              initialValue: target,
              decoration: InputDecoration(labelText: workshopLabel(context, '目标平台', 'Target platform')),
              items: [
                for (final id in platforms) DropdownMenuItem(value: id, child: Text(workshopPlatform(id))),
              ],
              onChanged: (value) {
                if (value != null) update(() => target = value);
              },
            ),
            TextFormField(
              initialValue: initialBody,
              minLines: 3,
              maxLines: 7,
              onChanged: (value) => update(() => body = value),
              decoration: InputDecoration(hintText: workshopLabel(context, '输入正文', 'Enter the draft')),
            ),
          ],
        ),
        actions: [
          OmiDialogAction(label: context.l10n.cancel, onPressed: () => Navigator.pop(context)),
          OmiDialogAction(
            label: context.l10n.save,
            isDefault: true,
            onPressed: body.trim().isEmpty ? null : () => Navigator.pop(context, (body: body.trim(), target: target)),
          ),
        ],
      ),
    ),
  );
  if (entry == null || !context.mounted) return false;
  try {
    await api.createTrendDraft(
      title: item['title'] as String,
      description: item['desc'] as String? ?? '',
      content: entry.body,
      platform: entry.target,
      source: workshopPlatform(platform),
      url: item['url'] as String? ?? '',
    );
    if (context.mounted) {
      OmiFeedback.confirm(context, workshopLabel(context, '已保存到文章库', 'Saved to the article library'));
    }
    return true;
  } catch (error) {
    if (context.mounted) OmiFeedback.error(context, workshopError(context, error));
    return false;
  }
}

void _openTrendComposer(BuildContext context, WorkshopApi api, WorkshopJson item, String platform) {
  final title = item['title'] as String;
  final description = item['desc'] as String? ?? '';
  final sourceUrl = item['url'] as String? ?? '';
  final snapshotLabel = _trendSnapshotLabel(context, item);
  final details = [
    workshopPlatform(platform),
    title,
    description,
    if ((item['peakHotDisplay'] ?? item['hotDisplay']) case final Object heat)
      workshopLabel(context, '热度 $heat', 'Heat $heat'),
    if (snapshotLabel != null) snapshotLabel,
    sourceUrl,
  ].where((value) => value.trim().isNotEmpty).join('\n');
  _openWorkshopChat(
    context,
    title,
    workshopLabel(
      context,
      '请根据以下热点，选出适合的发布平台并写一份可编辑的完整初稿。给出备选标题、开头、正文或口播稿、配图建议、标签和发布前待核实的信息。\n\n$details',
      'Use this trend to choose a publishing platform and write a complete editable draft. Include title options, a hook, the body or script, visual suggestions, tags, and facts to verify before publishing.\n\n$details',
    ),
    onSaveGeneratedDraft: (chatContext, body) => _saveTrendDraft(chatContext, api, item, platform, initialBody: body),
  );
}

class _WorkshopTrendDetail extends StatelessWidget {
  const _WorkshopTrendDetail({required this.item, required this.api, required this.platform});
  final WorkshopJson item;
  final WorkshopApi api;
  final String platform;

  @override
  Widget build(BuildContext context) {
    final title = item['title'] as String;
    final description = item['desc'] as String? ?? '';
    final url = Uri.tryParse(item['url'] as String? ?? '');
    final snapshotLabel = _trendSnapshotLabel(context, item);
    final sourceRank = item['peakRank'] ?? item['rank'];
    return WorkshopScaffold(
      title: title,
      children: [
        Text(workshopPlatform(platform), style: HmType.caption),
        if (sourceRank is int)
          Text(
            item['peakRank'] != null
                ? workshopLabel(context, '平台峰值第 $sourceRank', 'Platform peak #$sourceRank')
                : workshopLabel(context, '平台第 $sourceRank', 'Platform #$sourceRank'),
            style: HmType.caption,
          ),
        if (snapshotLabel != null) Text(snapshotLabel, style: HmType.caption),
        if (description.isNotEmpty) SelectableText(description, style: HmType.body),
        HmPrimaryButton(
          label: workshopLabel(context, '从热点写稿', 'Write from this trend'),
          onPressed: () => _openTrendComposer(context, api, item, platform),
        ),
        TextButton(
          onPressed: () => _saveTrendDraft(context, api, item, platform),
          child: Text(workshopLabel(context, '手动保存草稿', 'Save a draft manually')),
        ),
        TextButton(
          onPressed: () => OmiClipboard.copy(context, item['title'] as String),
          child: Text(context.l10n.copy),
        ),
        if (url != null && (url.scheme == 'https' || url.scheme == 'http') && url.host.isNotEmpty)
          TextButton(
            onPressed: () async {
              final opened = await launchUrl(url, mode: LaunchMode.externalApplication);
              if (!opened && context.mounted) OmiFeedback.error(context, context.l10n.failedTryAgain);
            },
            child: Text(context.l10n.open),
          ),
      ],
    );
  }
}
