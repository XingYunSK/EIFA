import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/pages/conversation_detail/page.dart';
import 'package:omi/pages/workshop/workshop_api.dart';
import 'package:omi/pages/workshop/workshop_library.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/other/temp.dart';

Future<void> openWorkshopRecording(
  BuildContext context,
  String id,
  List<String> segmentIds,
  String excerpt, {
  WorkshopSkillSelection? skill,
}) async {
  await routeToPage(
      context,
      Scaffold(
        body: WorkshopPage(
          active: true,
          recording: (conversationId: id, segmentIds: segmentIds, excerpt: excerpt),
          initialSkill: skill,
        ),
      ));
}

Future<void> openWorkshopDraft(
  BuildContext context,
  WorkshopApi api,
  WorkshopJson topic,
  WorkshopJson draft, {
  bool edit = false,
}) async {
  var currentDraft = draft;
  if (draft['added_to_schedule'] == true) {
    final content = await api.scheduledContent(draft['id'] as String);
    if (content == null) throw const WorkshopFailure(404, null);
    currentDraft = {
      ...draft,
      'status': content['status'],
      'scheduled_at': content['scheduled_at'],
      'published_at': content['published_at'],
    };
  }
  if (!context.mounted) return;
  await routeToPage(context, WorkshopDraftPage(api: api, topic: topic, draft: currentDraft, edit: edit));
}

class RecordingDraftButton extends StatefulWidget {
  const RecordingDraftButton({
    super.key,
    required this.conversationId,
    required this.segmentId,
    required this.excerpt,
    this.showCover = false,
    this.buttonStyle,
    this.buttonIcon,
  });

  final String conversationId;
  final String segmentId;
  final String excerpt;
  final bool showCover;
  final ButtonStyle? buttonStyle;
  final Widget? buttonIcon;

  @override
  State<RecordingDraftButton> createState() => _RecordingDraftButtonState();
}

class _RecordingDraftButtonState extends State<RecordingDraftButton> {
  late Future<WorkshopRecordingDraft?> _lookup = _find();
  bool _opening = false;

  WorkshopApi _account() => WorkshopApi(SharedPreferencesUtil().uid);

  Future<WorkshopRecordingDraft?> _find() async {
    final api = _account();
    try {
      if (!await api.hasCredentials()) return null;
      return await api.findRecordingDraft(widget.conversationId, [widget.segmentId]);
    } finally {
      api.close();
    }
  }

  Future<void> _open(WorkshopRecordingDraft? result) async {
    if (_opening) return;
    setState(() => _opening = true);
    final api = _account();
    try {
      if (result == null) {
        await openWorkshopRecording(context, widget.conversationId, [widget.segmentId], widget.excerpt);
      } else {
        final day = await api.day(date: result.date);
        final match = api.recordingDraft(day, widget.conversationId, [widget.segmentId], draftId: result.id);
        if (mounted && match != null) {
          await openWorkshopDraft(context, api, match.topic, match.draft);
        } else if (mounted) {
          OmiFeedback.error(context, context.l10n.failedTryAgain);
        }
      }
    } catch (failure) {
      if (mounted) OmiFeedback.error(context, workshopError(context, failure));
    } finally {
      api.close();
      if (mounted) {
        setState(() {
          _opening = false;
          _lookup = _find();
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant RecordingDraftButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.conversationId != widget.conversationId || oldWidget.segmentId != widget.segmentId) {
      _lookup = _find();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _lookup,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Padding(
              padding: EdgeInsets.all(12),
              child: OmiSpinner(size: OmiSpinnerSize.small),
            );
          }
          if (snapshot.hasError) {
            return TextButton(
              onPressed: () => setState(() => _lookup = _find()),
              child: Text(workshopLabel(context, '重试查询图文', 'Retry draft lookup')),
            );
          }
          final match = snapshot.data;
          final label = Text(match == null
              ? workshopLabel(context, '去写图文', 'Write a draft')
              : workshopLabel(context, '查看图文', 'Open draft'));
          final action = widget.buttonIcon == null
              ? TextButton(
                  onPressed: _opening ? null : () => _open(match),
                  style: widget.buttonStyle,
                  child: label,
                )
              : TextButton.icon(
                  onPressed: _opening ? null : () => _open(match),
                  style: widget.buttonStyle,
                  icon: widget.buttonIcon!,
                  label: label,
                );
          return widget.showCover && match?.coverUrl != null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: OmiRadius.mdAll,
                      child: WorkshopCover(topic: const {}, selected: match!.coverUrl),
                    ),
                    action,
                  ],
                )
              : action;
        },
      );
}

class WorkshopPage extends StatefulWidget {
  const WorkshopPage({super.key, required this.active, this.recording, this.onOpenProfile, this.initialSkill});

  final bool active;
  final VoidCallback? onOpenProfile;
  final WorkshopSkillSelection? initialSkill;
  final ({String conversationId, List<String> segmentIds, String excerpt})? recording;

  @override
  State<WorkshopPage> createState() => _WorkshopPageState();
}

class _WorkshopPageState extends State<WorkshopPage> {
  final _api = WorkshopApi(SharedPreferencesUtil().uid);
  WorkshopLink? _link;
  WorkshopJson? _day;
  String? _loadedDate;
  int? _scheduledCount;
  Object? _dayError;
  Object? _scheduleError;
  bool _connected = false;
  bool _busy = false;
  Timer? _poll;
  String? _recordingDate;
  String? _draftDate;
  String? _recordingDraftId;
  late WorkshopSkillSelection? _selectedSkill = widget.initialSkill;
  int _dayRequest = 0;
  int _scheduleRequest = 0;

  ({WorkshopJson topic, WorkshopJson draft})? _matchingDraft(WorkshopJson? day) {
    final recording = widget.recording;
    if (day == null || recording == null) return null;
    return _api.recordingDraft(day, recording.conversationId, recording.segmentIds, draftId: _recordingDraftId);
  }

  Future<void> _createFromRecording() async {
    final recording = widget.recording;
    if (recording == null || _busy) return;
    setState(() => _busy = true);
    try {
      final date = WorkshopApi.businessDate();
      final result = await _api.createFromRecording(
        conversationId: recording.conversationId,
        segmentIds: recording.segmentIds,
        date: date,
        skillId: _selectedSkill?.reference,
      );
      if (!mounted) return;
      setState(() {
        _recordingDate = date;
        _recordingDraftId = result['draft_id'] as String?;
      });
      await _loadDay();
    } catch (failure) {
      if (mounted) OmiFeedback.error(context, workshopError(context, failure));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  @override
  void didUpdateWidget(covariant WorkshopPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active && _connected) unawaited(_reload());
    if (!widget.active) _poll?.cancel();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _api.close();
    super.dispose();
  }

  Future<void> _restore() async {
    try {
      final connected = await _api.hasCredentials();
      if (!mounted) return;
      setState(() => _connected = connected);
      if (connected) await _reload();
    } on Exception catch (failure) {
      if (mounted) OmiFeedback.error(context, workshopError(context, failure));
    }
  }

  Future<void> _connect() async {
    if (_busy) return;
    if (_link == null || _link!.expired) {
      setState(() => _link = WorkshopLink());
      return;
    }
    final url = _link!.url;
    try {
      if (url.scheme != 'https' || !await launchUrl(url, mode: LaunchMode.externalApplication)) {
        if (mounted) OmiFeedback.error(context, context.l10n.failedTryAgain);
      }
    } on Exception catch (failure) {
      if (mounted) OmiFeedback.error(context, workshopError(context, failure));
    }
  }

  Future<void> _finishConnection() async {
    final link = _link;
    if (link == null || _busy) return;
    setState(() => _busy = true);
    try {
      await _api.exchange(link);
      if (!mounted) return;
      setState(() {
        _connected = true;
        _link = null;
      });
      await _reload();
    } on Exception catch (failure) {
      if (!mounted) return;
      if (failure is WorkshopFailure && (failure.status == 410 || failure.status == 403)) {
        setState(() => _link = null);
      }
      OmiFeedback.error(context, workshopError(context, failure));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyDesktopAuthorization(Uri desktopOrigin) async {
    var link = _link;
    if (link == null || link.expired) {
      link = WorkshopLink();
      setState(() => _link = link);
    }
    await OmiClipboard.copy(
      context,
      link.urlFor(desktopOrigin).toString(),
      what: workshopLabel(context, '授权链接', 'Authorization link'),
    );
  }

  Future<void> _disconnect() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _api.disconnect();
      if (!mounted) return;
      _poll?.cancel();
      _dayRequest++;
      _scheduleRequest++;
      setState(() {
        _connected = false;
        _day = null;
        _loadedDate = null;
        _scheduledCount = null;
        _dayError = null;
        _scheduleError = null;
        _link = null;
        _recordingDate = null;
        _draftDate = null;
        _recordingDraftId = null;
        _selectedSkill = null;
      });
    } on Exception catch (failure) {
      if (mounted) OmiFeedback.error(context, workshopError(context, failure));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reload() => Future.wait([_loadDay(), _loadSchedule()]);

  Future<void> _loadDay({bool generate = false}) async {
    _poll?.cancel();
    final request = ++_dayRequest;
    bool isCurrent() => mounted && _connected && request == _dayRequest;
    final draftDate = _draftDate;
    try {
      final recording = widget.recording;
      if (recording != null && !generate && _recordingDraftId == null && _recordingDate == null) {
        final match = await _api.findRecordingDraft(recording.conversationId, recording.segmentIds);
        if (!isCurrent()) return;
        _recordingDate = match?.date;
        _recordingDraftId = match?.id;
      }
      final date = draftDate ?? (generate ? null : _recordingDate) ?? WorkshopApi.businessDate();
      final day = await _api.day(generate: generate, date: date);
      if (!isCurrent()) return;
      setState(() {
        _day = day;
        _loadedDate = date;
        _dayError = null;
      });
      final topics = workshopRows(day['topics']);
      const activeStatuses = {'pending', 'processing', 'running', 'queued'};
      final active = activeStatuses.contains(day['status']) ||
          topics.any((topic) => activeStatuses.contains((topic['cover'] as WorkshopJson?)?['status']));
      if (active && widget.active) _poll = Timer(const Duration(seconds: 8), _loadDay);
    } catch (failure) {
      if (isCurrent()) setState(() => _dayError = failure);
    }
  }

  Future<void> _pickDraftDate() async {
    final today = DateTime.parse(WorkshopApi.businessDate());
    final selected = await showDatePicker(
      context: context,
      initialDate: _draftDate == null ? today : DateTime.parse(_draftDate!),
      firstDate: DateTime(2020),
      lastDate: today,
    );
    if (!mounted || selected == null) return;
    final date = DateUtils.isSameDay(today, selected) ? null : selected.toIso8601String().split('T').first;
    if (date == _draftDate && _loadedDate == (date ?? WorkshopApi.businessDate())) return;
    setState(() {
      _draftDate = date;
      _day = null;
      _loadedDate = null;
      _dayError = null;
    });
    await _loadDay();
  }

  Future<void> _loadSchedule() async {
    final request = ++_scheduleRequest;
    try {
      final count = await _api.countScheduledContents();
      if (!mounted || !_connected || request != _scheduleRequest) return;
      setState(() {
        _scheduledCount = count;
        _scheduleError = null;
      });
    } catch (failure) {
      if (mounted && _connected && request == _scheduleRequest) setState(() => _scheduleError = failure);
    }
  }

  Future<void> _editSettings() async {
    final disconnect = await routeToPage(context, WorkshopSettingsPage(api: _api));
    if (!mounted) return;
    if (disconnect == true) {
      await _disconnect();
    } else {
      await _loadDay();
    }
  }

  Future<void> _openSchedule() async {
    await routeToPage(context, WorkshopSchedulePage(api: _api));
    if (mounted) await _reload();
  }

  Future<void> _openDraft(WorkshopJson topic, WorkshopJson draft, {bool edit = false}) async {
    try {
      await openWorkshopDraft(context, _api, topic, draft, edit: edit);
    } catch (failure) {
      if (mounted) OmiFeedback.error(context, workshopError(context, failure));
    }
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    String label(String zh, String en) => workshopLabel(context, zh, en);
    final link = _link;
    final day = _day;
    final today = WorkshopApi.businessDate();
    final shownDate = _loadedDate ?? _draftDate ?? _recordingDate ?? today;
    final viewingPastDrafts = shownDate != today;
    final topics = day == null
        ? const <WorkshopJson>[]
        : [...workshopRows(day['topics']), if (viewingPastDrafts) ...workshopRows(day['previous_topics'])];
    final draftHeading =
        viewingPastDrafts ? label('历史自动成稿', 'Past automatic drafts') : label('今日自动成稿', 'Today’s automatic drafts');
    final draftCount = topics.fold(0, (count, topic) => count + workshopRows(topic['drafts']).length);
    final draftTotal = topics.length == draftCount
        ? label('$draftCount 篇', '$draftCount')
        : label('${topics.length} 个选题 · $draftCount 篇稿件', '${topics.length} topics · $draftCount drafts');
    final recording = widget.recording;
    final draftMatch = _matchingDraft(day);
    final generating = const {'pending', 'queued', 'processing', 'running'}.contains(day?['status']);
    final scheduled = _scheduledCount;
    final desktopOrigin = WorkshopApi.localWebOrigin;
    return HmBackground(
      child: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _connected ? _reload : _restore,
          child: ListView(
            padding: const EdgeInsets.all(OmiSpacing.md),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (recording != null) const OmiBackButton(),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(OmiDateFormat.of(context).weekdayDate(DateTime.parse(today)), style: HmType.caption),
                        const SizedBox(height: 2),
                        Semantics(
                          header: true,
                          child: Text(
                            label('灵感工坊', 'Inspiration Workshop'),
                            style: HmType.pageTitle.copyWith(fontSize: 28),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_connected)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        backgroundColor: HmColors.card,
                        foregroundColor: HmColors.recordingLink,
                        padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.sm),
                      ),
                      onPressed: _editSettings,
                      icon: const Icon(Icons.tune_rounded, size: 15),
                      label: Text(label('每日 3 篇', '3 per day')),
                    ),
                  if (widget.onOpenProfile != null)
                    OmiIconButton(
                      icon: const Icon(Icons.account_circle_outlined, size: 23),
                      label: context.l10n.settings,
                      onPressed: widget.onOpenProfile,
                      color: HmColors.recordingLink,
                    ),
                ],
              ),
              const SizedBox(height: OmiSpacing.sm),
              if (!_connected && _api.usesMainSession) ...[
                HmCard(
                    child: Text(label('账号连接尚未完成，请重试或在个人设置中重新登录。',
                        'Account connection is incomplete. Retry or sign in from settings.'))),
                TextButton(onPressed: _restore, child: Text(context.l10n.retry)),
              ] else if (!_connected) ...[
                HmCard(
                  child: HmRow(
                    icon: Icons.calendar_today_outlined,
                    title: label('内容排期', 'Content schedule'),
                    subtitle: label('连接 HollaMuse 后查看', 'Connect HollaMuse to see your schedule'),
                  ),
                ),
                const SizedBox(height: OmiSpacing.md),
                HmCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(label('连接 HollaMuse', 'Connect HollaMuse'), style: HmType.cardTitle),
                      const SizedBox(height: OmiSpacing.xs),
                      Text(
                        label(
                          '使用网页上的 HollaMuse 账号访问自动成稿、排期、运营 Skill 和热榜。',
                          'Use your HollaMuse web account to access drafts, schedules, skills, and trends.',
                        ),
                        style: HmType.secondary,
                      ),
                      if (link != null) ...[
                        const SizedBox(height: OmiSpacing.md),
                        Text(label('网页授权确认码', 'Browser confirmation code'), style: HmType.caption),
                        SelectableText(link.confirmation, style: HmType.display),
                      ],
                      const SizedBox(height: OmiSpacing.md),
                      HmPrimaryButton(
                        label: link == null
                            ? label('开始授权', 'Start authorization')
                            : label('打开网页授权', 'Authorize in browser'),
                        onPressed: _busy ? null : _connect,
                      ),
                      if (link != null)
                        TextButton(
                          onPressed: _busy ? null : _finishConnection,
                          child: Text(label('完成连接', 'Finish connecting')),
                        ),
                      if (link != null && desktopOrigin != null)
                        TextButton(
                          onPressed: _busy ? null : () => _copyDesktopAuthorization(desktopOrigin),
                          child: Text(label('复制电脑授权链接', 'Copy desktop authorization link')),
                        ),
                    ],
                  ),
                ),
              ] else ...[
                if (recording != null)
                  HmCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(label('所选录音片段', 'Selected recording excerpt'), style: HmType.cardTitle),
                        const SizedBox(height: OmiSpacing.xs),
                        Text(recording.excerpt, style: HmType.secondary),
                        if (draftMatch == null)
                          TextButton(
                            onPressed: _busy || generating || day == null || _dayError != null
                                ? null
                                : () async {
                                    final selected =
                                        await routeToPage(context, WorkshopSkillsPage(api: _api, selecting: true));
                                    if (mounted && selected is WorkshopSkillSelection) {
                                      setState(() => _selectedSkill = selected);
                                    }
                                  },
                            child: Text(label('选择运营 Skill', 'Choose a publishing skill')),
                          ),
                        if (_selectedSkill case final skill? when draftMatch == null)
                          HmRow(
                            icon: Icons.auto_stories_outlined,
                            title: skill.title,
                            trailing: IconButton(
                              tooltip: context.l10n.clear,
                              onPressed: _busy || generating ? null : () => setState(() => _selectedSkill = null),
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ),
                        HmPrimaryButton(
                          label: draftMatch != null
                              ? label('查看图文', 'Open draft')
                              : generating
                                  ? context.l10n.inProgress
                                  : recording.segmentIds.length == 1
                                      ? label('用这段原声成稿', 'Write a draft from this excerpt')
                                      : label('用所选原声成稿', 'Write a draft from selected excerpts'),
                          onPressed: draftMatch != null
                              ? () => _openDraft(draftMatch.topic, draftMatch.draft)
                              : _busy || generating || day == null || _dayError != null
                                  ? null
                                  : _createFromRecording,
                        ),
                      ],
                    ),
                  ),
                HmCard(
                  padding: EdgeInsets.zero,
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _WorkshopPortal(
                            icon: Icons.calendar_today_outlined,
                            title: label('内容排期', 'Schedule'),
                            subtitle: scheduled == null
                                ? _scheduleError == null
                                    ? label('正在读取', 'Loading')
                                    : label('读取失败', 'Could not load')
                                : label('$scheduled 篇排期', '$scheduled scheduled'),
                            tint: HmColors.primaryFill,
                            foreground: HmColors.recordingLink,
                            onTap: _openSchedule,
                          ),
                        ),
                        VerticalDivider(width: 1, thickness: .5, color: HmColors.divider),
                        Expanded(
                          child: _WorkshopPortal(
                            icon: Icons.menu_book_rounded,
                            title: label('方法论', 'Methodology'),
                            subtitle: label('运营 Skill', 'Publishing skills'),
                            tint: HmColors.mint,
                            foreground: HmColors.methodologyInk,
                            onTap: () => routeToPage(context, WorkshopSkillsPage(api: _api)),
                          ),
                        ),
                        VerticalDivider(width: 1, thickness: .5, color: HmColors.divider),
                        Expanded(
                          child: _WorkshopPortal(
                            icon: Icons.local_fire_department_rounded,
                            title: label('全域热榜', 'Trending'),
                            tint: HmColors.scheduleSelected,
                            foreground: HmColors.recordingPeak,
                            onTap: () => routeToPage(context, WorkshopTrendsPage(api: _api)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_scheduleError case final error?) WorkshopError(error: error, onRetry: _loadSchedule),
                HmSectionTitle(
                  day == null ? draftHeading : '$draftHeading · $draftTotal',
                  trailing: recording == null
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            OmiIconButton(
                              onPressed: _busy ? null : _pickDraftDate,
                              icon: const Icon(Icons.calendar_today_outlined, size: 16),
                              label: label('选择成稿日期', 'Choose draft date'),
                              color: viewingPastDrafts ? HmColors.recordingLink : HmColors.textSecondary,
                            ),
                            if (_draftDate == null)
                              OmiButton.tertiary(
                                label: label('生成', 'Generate'),
                                size: OmiButtonSize.compact,
                                onPressed: _busy || generating
                                    ? null
                                    : () async {
                                        setState(() => _busy = true);
                                        await _loadDay(generate: true);
                                        if (mounted) setState(() => _busy = false);
                                      },
                              ),
                          ],
                        )
                      : null,
                ),
                if (recording == null && viewingPastDrafts)
                  Text(OmiDateFormat.of(context).date(DateTime.parse(shownDate)), style: HmType.caption),
                if (_dayError case final error?)
                  WorkshopError(
                    error: error,
                    onRetry: _loadDay,
                    reconnect: error is WorkshopFailure && error.status == 401 ? _connect : null,
                  ),
                if (_connected && _link != null)
                  HmCard(
                    child: Column(
                      children: [
                        Text(_link!.confirmation, style: HmType.display),
                        TextButton(onPressed: _connect, child: Text(label('打开网页授权', 'Authorize in browser'))),
                        if (desktopOrigin != null)
                          TextButton(
                            onPressed: _busy ? null : () => _copyDesktopAuthorization(desktopOrigin),
                            child: Text(label('复制电脑授权链接', 'Copy desktop authorization link')),
                          ),
                        TextButton(onPressed: _finishConnection, child: Text(label('完成连接', 'Finish connecting'))),
                      ],
                    ),
                  ),
                if (day == null && _dayError == null) const LinearProgressIndicator(),
                if (day != null) ...[
                  if (recording != null) Text(shownDate, style: HmType.caption),
                  if (day['error'] case final String error when error.isNotEmpty) Text(error, style: HmType.secondary),
                  if (topics.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: OmiSpacing.sm),
                      child: Text(
                        {'pending', 'queued', 'processing', 'running'}.contains(day['status'])
                            ? context.l10n.inProgress
                            : label('当天暂无成稿', 'No drafts for this day'),
                        style: HmType.secondary,
                      ),
                    ),
                  for (final topic in topics)
                    for (final draft in workshopRows(topic['drafts']))
                      _WorkshopDraftCard(
                        key: ValueKey(draft['id']),
                        topic: topic,
                        draft: draft,
                        api: _api,
                        onOpen: () => _openDraft(topic, draft),
                        onEdit: () => _openDraft(topic, draft, edit: true),
                        onOpenSchedule: _openSchedule,
                      ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkshopPortal extends StatelessWidget {
  const _WorkshopPortal({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.tint,
    required this.foreground,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Color tint;
  final Color foreground;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(OmiSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(color: tint.withValues(alpha: .24), borderRadius: OmiRadius.smAll),
                    child: Icon(icon, color: foreground, size: 16),
                  ),
                  const ExcludeSemantics(
                    child: Icon(Icons.chevron_right_rounded, size: 16, color: HmColors.textTertiary),
                  ),
                ],
              ),
              const SizedBox(height: OmiSpacing.xs),
              Text(title, style: HmType.cardTitle.copyWith(fontSize: 13)),
              if (subtitle != null)
                Text(subtitle!, style: HmType.caption.copyWith(color: foreground, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      );
}

List<String> _draftPages(WorkshopJson draft) => switch ((draft['pages'] as List?)?.cast<String>()) {
      final List<String> pages when pages.isNotEmpty => pages,
      _ => [draft['body'] as String],
    };

class _WorkshopDraftCard extends StatefulWidget {
  const _WorkshopDraftCard({
    super.key,
    required this.topic,
    required this.draft,
    required this.api,
    required this.onOpen,
    required this.onEdit,
    required this.onOpenSchedule,
  });

  final WorkshopJson topic;
  final WorkshopJson draft;
  final WorkshopApi api;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onOpenSchedule;

  @override
  State<_WorkshopDraftCard> createState() => _WorkshopDraftCardState();
}

class _WorkshopDraftCardState extends State<_WorkshopDraftCard> {
  int _page = 0;
  late Future<WorkshopJson?>? _schedule = _readSchedule();

  Future<WorkshopJson?>? _readSchedule() =>
      widget.draft['added_to_schedule'] == true ? widget.api.scheduledContent(widget.draft['id'] as String) : null;

  Widget _buildActions(BuildContext context, AsyncSnapshot<WorkshopJson?> snapshot, DateTime? date) {
    String label(String zh, String en) => workshopLabel(context, zh, en);
    if (snapshot.connectionState == ConnectionState.waiting) {
      return const SizedBox(
        height: 48,
        child: Align(alignment: AlignmentDirectional.centerStart, child: OmiSpinner(size: OmiSpinnerSize.small)),
      );
    }
    if (_schedule != null && (snapshot.hasError || !snapshot.hasData)) {
      return WorkshopError(
        error: snapshot.error ?? const WorkshopFailure(404, null),
        onRetry: () => setState(() => _schedule = _readSchedule()),
      );
    }
    final published = _schedule != null && snapshot.data?['status'] == 'published';
    final (status, fill, ink) = published
        ? (label('已发布', 'Published'), HmColors.mint, HmColors.methodologyInk)
        : date != null
            ? (label('已排期', 'Scheduled'), HmColors.primaryFill, HmColors.recordingLink)
            : (label('草稿', 'Draft'), HmColors.scheduleSelected, HmColors.recordingPeak);
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OmiButton(
          label: date == null ? status : '$status · ${OmiDateFormat.of(context).dateTime(date)}',
          onPressed: widget.onOpenSchedule,
          size: OmiButtonSize.compact,
          colors: OmiButtonColors(background: fill.withValues(alpha: .24), foreground: ink),
          maxLines: 2,
        ),
        OmiButton(
          label: published ? label('查看', 'View') : label('编辑', 'Edit'),
          onPressed: published ? widget.onOpen : widget.onEdit,
          size: OmiButtonSize.compact,
          colors: const OmiButtonColors(background: HmColors.primaryFill, foreground: HmColors.primaryInk),
        ),
      ],
    );
  }

  @override
  void didUpdateWidget(covariant _WorkshopDraftCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.draft, widget.draft) || oldWidget.api != widget.api) _schedule = _readSchedule();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<WorkshopJson?>(
        future: _schedule,
        builder: (context, snapshot) {
          final content = _schedule != null && snapshot.connectionState == ConnectionState.done ? snapshot.data : null;
          final date = content == null
              ? null
              : workshopScheduleDate(content['status'] == 'published' ? {...content, 'scheduled_at': null} : content);
          return _buildCard(context, snapshot, date);
        },
      );

  Widget _buildCard(BuildContext context, AsyncSnapshot<WorkshopJson?> snapshot, DateTime? date) {
    String label(String zh, String en) => workshopLabel(context, zh, en);
    final draft = widget.draft;
    final pages = _draftPages(draft);
    final page = math.min(_page, pages.length - 1);
    return HmCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: widget.onOpen,
            child: _DraftPoster(topic: widget.topic, draft: draft, date: date),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (pages.length > 1)
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        label('分页速览 · P${page + 1}/${pages.length}', 'Preview · P${page + 1}/${pages.length}'),
                        style: HmType.caption,
                      ),
                      if (pages.length <= 5)
                        Wrap(
                          children: [
                            for (var index = 0; index < pages.length; index++)
                              Semantics(
                                selected: index == page,
                                child: OmiIconButton(
                                  icon: Container(
                                    width: index == page ? 16 : 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: index == page ? HmColors.primaryFill : HmColors.textTertiary,
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ),
                                  label: label('速览第 ${index + 1} 页', 'Preview page ${index + 1}'),
                                  onPressed: () => setState(() => _page = index),
                                ),
                              ),
                          ],
                        )
                      else
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            OmiIconButton(
                              icon: const Icon(Icons.chevron_left_rounded),
                              label: MaterialLocalizations.of(context).previousPageTooltip,
                              onPressed: page == 0 ? null : () => setState(() => _page = page - 1),
                            ),
                            OmiIconButton(
                              icon: const Icon(Icons.chevron_right_rounded),
                              label: MaterialLocalizations.of(context).nextPageTooltip,
                              onPressed: page + 1 == pages.length ? null : () => setState(() => _page = page + 1),
                            ),
                          ],
                        ),
                    ],
                  ),
                Padding(
                  padding: EdgeInsets.only(top: pages.length > 1 ? 0 : OmiSpacing.sm),
                  child: InkWell(
                    onTap: pages.length > 1 ? () => setState(() => _page = (page + 1) % pages.length) : null,
                    child: Text(pages[page],
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: HmType.unit.copyWith(height: 1.45)),
                  ),
                ),
                const SizedBox(height: OmiSpacing.sm),
                Divider(height: 1, thickness: .5, color: HmColors.divider),
                _buildActions(context, snapshot, date),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DraftPoster extends StatelessWidget {
  const _DraftPoster({required this.topic, required this.draft, required this.date});

  final WorkshopJson topic;
  final WorkshopJson draft;
  final DateTime? date;

  @override
  Widget build(BuildContext context) {
    final source = workshopRows(draft['sources'])
        .map((source) => source['title'])
        .whereType<String>()
        .where((title) => title.trim().isNotEmpty)
        .firstOrNull;
    final fontScale = MediaQuery.textScalerOf(context).scale(18) / 18;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: ColoredBox(
            color: HmColors.posterBackground,
            child: WorkshopCover(topic: topic, selected: draft['cover_url'] as String?, poster: true),
          ),
        ),
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: HmColors.posterGradient,
              ),
            ),
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: math.max(188, 145 * fontScale)),
          child: Padding(
            padding: const EdgeInsets.all(OmiSpacing.md),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: OmiSpacing.sm,
                  runSpacing: OmiSpacing.xxs,
                  children: [
                    Text(workshopPlatform(draft['platform'] as String), style: HmType.posterMetadata),
                    if (date case final time?)
                      Text(OmiDateFormat.of(context).dateTime(time), style: HmType.posterMetadata),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: OmiSpacing.lg),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (source != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: OmiSpacing.xs),
                          child: DecoratedBox(
                            decoration: const BoxDecoration(color: Colors.black54, borderRadius: OmiRadius.pillAll),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.sm, vertical: OmiSpacing.xxs),
                              child: Text(source,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: HmType.posterMetadata.copyWith(color: HmColors.mint)),
                            ),
                          ),
                        ),
                      Text(draft['title'] as String, style: HmType.posterTitle),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class WorkshopCover extends StatelessWidget {
  const WorkshopCover({super.key, required this.topic, this.selected, this.poster = false});

  final WorkshopJson topic;
  final String? selected;
  final bool poster;

  @override
  Widget build(BuildContext context) {
    final raw = selected?.isNotEmpty == true ? selected : (topic['cover'] as WorkshopJson?)?['url'];
    if (raw is! String || raw.isEmpty) return const SizedBox.shrink();
    final url = WorkshopApi.origin.resolve(raw);
    if (url.scheme != 'https') return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) => Image.network(
        url.toString(),
        height: poster ? constraints.maxHeight : math.min(270, constraints.maxWidth * .66),
        width: constraints.maxWidth,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) =>
            poster ? const SizedBox.shrink() : Text(context.l10n.failedTryAgain, style: HmType.caption),
      ),
    );
  }
}

class WorkshopDraftPage extends StatefulWidget {
  const WorkshopDraftPage({super.key, required this.api, required this.topic, required this.draft, this.edit = false});

  final WorkshopApi api;
  final WorkshopJson topic;
  final WorkshopJson draft;
  final bool edit;

  @override
  State<WorkshopDraftPage> createState() => _WorkshopDraftPageState();
}

class _WorkshopDraftPageState extends State<WorkshopDraftPage> {
  late final _title = TextEditingController(text: widget.draft['title'] as String);
  late final _pages = _draftPages(widget.draft).map((text) => TextEditingController(text: text)).toList();
  late final _tags = TextEditingController(text: (widget.draft['tags'] as List?)?.join('，'));
  late WorkshopJson _topic = widget.topic;
  late String? _cover = widget.draft['cover_url'] as String?;
  int? _coverTaskId;
  int _page = 0;
  late bool _editing = widget.edit;
  late DateTime? _scheduledAt = workshopScheduleDate(widget.draft);
  late String? _scheduleStatus = widget.draft['status'] as String?;
  Object? _error;
  bool _scheduleFailedAfterSave = false;
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    for (final page in _pages) {
      page.dispose();
    }
    _tags.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _scheduleFailedAfterSave = false;
    });
    try {
      await action();
    } catch (failure) {
      if (mounted) setState(() => _error = failure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _playRecording(WorkshopJson source) async {
    if (source['system'] != 'omi' ||
        source['owner_id'] != widget.api.owner ||
        SharedPreferencesUtil().uid != widget.api.owner) {
      return;
    }
    final id = source['conversation_id'] as String;
    final result = await getConversationByIdResult(id);
    if (!mounted || SharedPreferencesUtil().uid != widget.api.owner) return;
    final conversation = result.item;
    if (conversation == null || conversation.isLocked || !conversation.hasAudio()) {
      OmiFeedback.error(context, context.l10n.failedTryAgain);
      return;
    }
    await routeToPage(
        context,
        ConversationDetailPage(
          conversation: conversation,
          initialSeekStart: (source['start_seconds'] as num).toDouble(),
          initialSeekEnd: (source['end_seconds'] as num).toDouble(),
          stopAtInitialSeekEnd: true,
        ));
  }

  Future<void> _save({DateTime? scheduledAt}) async {
    if (_scheduleStatus == 'published') {
      throw WorkshopFailure(409, workshopLabel(context, '已发布的内容不能再修改。', 'Published content can no longer be edited.'));
    }
    final pages = _pages.map((page) => page.text.trim()).toList();
    final body = pages.join('\n\n');
    final tags = _tags.text.split(RegExp('[,，\n]')).map((tag) => tag.trim()).where((tag) => tag.isNotEmpty).toSet();
    if (pages.any((page) => page.isEmpty) || body.length > 12000 || _title.text.trim().isEmpty) {
      throw WorkshopFailure(
          422,
          workshopLabel(context, '请填写标题和每一页正文，正文总长度最多 12000 字。',
              'Add a title and text on every page, up to 12,000 characters total.'));
    }
    if (tags.length > 12 || tags.any((tag) => tag.length > 40)) {
      throw WorkshopFailure(
          422, workshopLabel(context, '最多 12 个标签，每个标签最多 40 字。', 'Use up to 12 tags, with up to 40 characters each.'));
    }
    final result = await widget.api.saveDraft(
      widget.draft['id'] as String,
      _title.text.trim(),
      body,
      pages: pages,
      tags: tags.toList(),
      coverTaskId: _coverTaskId,
    );
    if (mounted) {
      setState(() {
        _cover = result['cover_url'] as String?;
        _coverTaskId = null;
      });
    }
    if (scheduledAt != null) {
      final WorkshopJson schedule;
      try {
        schedule = await widget.api.scheduleDraft(widget.draft['id'] as String, scheduledAt);
      } catch (_) {
        if (mounted) setState(() => _scheduleFailedAfterSave = true);
        rethrow;
      }
      if (mounted) {
        setState(() {
          _scheduledAt = workshopScheduleDate(schedule);
          _scheduleStatus = schedule['status'] as String?;
        });
      }
    }
    if (mounted) {
      setState(() => _editing = false);
      OmiFeedback.confirm(context, context.l10n.saved);
    }
  }

  Future<void> _chooseCover() async {
    final options = await widget.api.coverOptions();
    if (!mounted) return;
    final selection = await showOmiSheet<WorkshopJson>(
      context: context,
      title: workshopLabel(context, '选择封面', 'Choose a cover'),
      builder: (sheetContext) => options.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(OmiSpacing.lg),
              child: Text(workshopLabel(context, '图片库暂无可用封面', 'No covers available in your image library')),
            )
          : GridView.count(
              padding: const EdgeInsets.all(OmiSpacing.md),
              crossAxisCount: 3,
              crossAxisSpacing: OmiSpacing.sm,
              mainAxisSpacing: OmiSpacing.sm,
              childAspectRatio: .75,
              children: [
                for (final option in options)
                  InkWell(
                    onTap: () => Navigator.of(sheetContext).pop(option),
                    child: WorkshopCover(topic: const {}, selected: option['url'] as String),
                  ),
              ],
            ),
    );
    if (mounted && selection != null) {
      setState(() {
        _coverTaskId = selection['id'] as int;
        _cover = selection['url'] as String;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final topicId = _topic['id'] as String;
    final platform = widget.draft['platform'] as String;
    final published = _scheduleStatus == 'published';
    final editing = _editing && !published;
    return WorkshopScaffold(
      title: workshopPlatform(platform),
      children: [
        if (!published)
          CupertinoSlidingSegmentedControl<bool>(
            groupValue: editing,
            backgroundColor: HmColors.track,
            thumbColor: HmColors.card,
            onValueChanged: (value) {
              if (value != null) setState(() => _editing = value);
            },
            children: {
              false: Padding(
                padding: const EdgeInsets.all(OmiSpacing.sm),
                child: Text(workshopLabel(context, '预览', 'Preview'), style: HmType.unit),
              ),
              true: Padding(
                padding: const EdgeInsets.all(OmiSpacing.sm),
                child: Text(workshopLabel(context, '编辑', 'Edit'), style: HmType.unit),
              ),
            },
          ),
        WorkshopCover(topic: _topic, selected: _cover),
        if (editing)
          TextField(
              controller: _title,
              maxLength: 400,
              decoration: InputDecoration(
                labelText: workshopLabel(context, '标题', 'Title'),
              ))
        else
          Semantics(header: true, child: Text(_title.text, style: HmType.section)),
        Row(
          children: [
            IconButton(
              tooltip: MaterialLocalizations.of(context).previousPageTooltip,
              icon: const Icon(Icons.chevron_left_rounded),
              onPressed: _page == 0 ? null : () => setState(() => _page--),
            ),
            Text('${_page + 1} / ${_pages.length}', style: HmType.caption),
            IconButton(
              tooltip: MaterialLocalizations.of(context).nextPageTooltip,
              icon: const Icon(Icons.chevron_right_rounded),
              onPressed: _page + 1 == _pages.length ? null : () => setState(() => _page++),
            ),
            const Spacer(),
            if (editing)
              IconButton(
                tooltip: workshopLabel(context, '添加一页', 'Add page'),
                icon: const Icon(Icons.add_rounded),
                onPressed: published || _pages.length >= 12
                    ? null
                    : () => setState(() {
                          _pages.add(TextEditingController());
                          _page = _pages.length - 1;
                        }),
              ),
            if (editing)
              IconButton(
                tooltip: workshopLabel(context, '合并到邻页', 'Merge into adjacent page'),
                icon: const Icon(Icons.merge_type_rounded),
                onPressed: published || _pages.length < 2
                    ? null
                    : () {
                        final previous = _page == 0 ? 1 : _page - 1;
                        final first = math.min(previous, _page);
                        final second = math.max(previous, _page);
                        _pages[first].text = [
                          for (final i in [first, second])
                            if (_pages[i].text.isNotEmpty) _pages[i].text
                        ].join('\n\n');
                        final removed = _pages.removeAt(second);
                        setState(() => _page = first);
                        WidgetsBinding.instance.addPostFrameCallback((_) => removed.dispose());
                      },
              ),
          ],
        ),
        if (editing) ...[
          TextField(
              key: ObjectKey(_pages[_page]), controller: _pages[_page], maxLength: 12000, minLines: 8, maxLines: null),
          TextField(
            controller: _tags,
            decoration: InputDecoration(labelText: workshopLabel(context, '标签，用逗号分隔', 'Tags, separated by commas')),
          ),
        ] else
          HmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: OmiSpacing.sm,
              children: [
                SelectableText(_pages[_page].text, style: HmType.body),
                if (_tags.text.trim().isNotEmpty) Text(_tags.text, style: HmType.secondary),
              ],
            ),
          ),
        if (_scheduleFailedAfterSave)
          Text(workshopLabel(context, '草稿已保存，排期失败。', 'Draft saved. Scheduling failed.'),
              style: TextStyle(color: OmiColors.danger)),
        if (_error case final error?) Text(workshopError(context, error), style: TextStyle(color: OmiColors.danger)),
        Wrap(
          spacing: OmiSpacing.xs,
          children: [
            if (editing) TextButton(onPressed: _busy ? null : () => _run(_save), child: Text(l10n.save)),
            TextButton(
              onPressed: () => OmiClipboard.copy(
                context,
                [_title.text, ..._pages.map((page) => page.text), if (_tags.text.isNotEmpty) _tags.text].join('\n\n'),
                what: workshopLabel(context, '成稿', 'Draft'),
              ),
              child: Text(l10n.copy),
            ),
            if (editing)
              TextButton(
                onPressed: _busy ? null : () => _run(_chooseCover),
                child: Text(workshopLabel(context, '选封面', 'Choose cover')),
              ),
            if (editing && topicId != 'legacy' && (_topic['cover'] as WorkshopJson?)?['url'] == null)
              TextButton(
                onPressed: _busy || published
                    ? null
                    : () => _run(() async {
                          final cover = await widget.api.createCover(topicId);
                          if (mounted) setState(() => _topic = {..._topic, 'cover': cover});
                        }),
                child: Text(workshopLabel(context, '生成封面', 'Generate cover')),
              ),
            if (_scheduleStatus == 'published')
              Text(workshopLabel(context, '已发布', 'Published'), style: HmType.caption)
            else
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                          final date = await pickWorkshopDateTime(context, initial: _scheduledAt);
                          if (date == null || !mounted) return;
                          await _save(scheduledAt: date);
                        }),
                child: Text(_scheduledAt != null
                    ? workshopLabel(context, '调整排期', 'Reschedule')
                    : workshopLabel(context, '加入排期', 'Add to schedule')),
              ),
          ],
        ),
        for (final source in workshopRows(widget.draft['sources']))
          HmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (source['title'] case final String title when title.isNotEmpty) Text(title, style: HmType.cardTitle),
                if (source['time'] case final String time when time.isNotEmpty) Text(time, style: HmType.caption),
                if (source['excerpt'] case final String excerpt when excerpt.isNotEmpty)
                  Text(excerpt, style: HmType.secondary),
                if (source['system'] == 'omi' && source['owner_id'] == widget.api.owner)
                  TextButton.icon(
                    onPressed: _busy ? null : () => _run(() => _playRecording(source)),
                    icon: const Icon(Icons.play_circle_outline_rounded),
                    label: Text(workshopLabel(context, '听原声', 'Play the original recording')),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
