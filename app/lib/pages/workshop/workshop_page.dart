import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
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

String _outputLabel(BuildContext context, String format) => switch (format) {
      'spoken' => workshopLabel(context, '口播脚本', 'Spoken script'),
      'xiaohongshu' => workshopLabel(context, '小红书图文', 'Xiaohongshu'),
      'journal' => workshopLabel(context, '情绪手记', 'Mood journal'),
      'quote' => workshopLabel(context, '金句卡片', 'Quote card'),
      _ => workshopPlatform(format),
    };

String _outputMeta(BuildContext context, String format) => switch (format) {
      'spoken' => workshopLabel(context, '60s 短视频 · 钩子+反转', '60s short video · hook + twist'),
      'xiaohongshu' => workshopLabel(context, '封面标题 + 5页滑屏结构', 'Cover hook + 5-slide outline'),
      'journal' => workshopLabel(context, '结合 ES100 心率曲线', 'Paired with ES100 heart rhythm'),
      'quote' => workshopLabel(context, '美术馆极简长图', 'Minimal gallery quote card'),
      _ => '',
    };

String _draftFormatLabel(BuildContext context, WorkshopJson draft) {
  final format = draft['output_format'] as String?;
  return format == null ? workshopPlatform(draft['platform'] as String) : _outputLabel(context, format);
}

List<WorkshopJson> _dayTopics(WorkshopJson day) =>
    [...workshopRows(day['topics']), ...workshopRows(day['previous_topics']).reversed];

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

Future<void> openWorkshopAnalysis(BuildContext context, String id, String analysisKey, String content) async {
  final excerpt = content.trim();
  if (excerpt.runes.length > 20000) {
    OmiFeedback.error(
        context, workshopLabel(context, '分析内容超过 20000 字，请选择较短的分析', 'Choose an analysis under 20,000 characters.'));
    return;
  }
  await routeToPage(
    context,
    Scaffold(
      body: WorkshopPage(
        active: true,
        recording: (conversationId: id, segmentIds: const [], excerpt: excerpt),
        analysisKey: analysisKey,
      ),
    ),
  );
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
    required this.segmentIds,
    required this.excerpt,
    this.buttonStyle,
    this.buttonIcon,
  });

  final String conversationId;
  final List<String> segmentIds;
  final String excerpt;
  final ButtonStyle? buttonStyle;
  final Widget? buttonIcon;

  @override
  State<RecordingDraftButton> createState() => _RecordingDraftButtonState();
}

class _RecordingDraftButtonState extends State<RecordingDraftButton> {
  bool _opening = false;

  Future<void> _open() async {
    if (_opening) return;
    if (widget.segmentIds.length == 1 && widget.excerpt.trim().runes.length > 8000) {
      OmiFeedback.error(
        context,
        workshopLabel(context, '单个片段不能超过 8000 字，请选择较短的原文', 'Choose an excerpt under 8,000 characters.'),
      );
      return;
    }
    final conversationId = widget.conversationId;
    final segmentIds = List<String>.unmodifiable(widget.segmentIds);
    final excerpt = widget.excerpt;
    setState(() => _opening = true);
    final api = WorkshopApi(SharedPreferencesUtil().uid);
    try {
      final existing = await api.hasCredentials() ? await api.findRecordingDraft(conversationId, segmentIds) : null;
      if (!mounted) return;
      if (existing != null) {
        final openExisting = await showOmiSheet<bool>(
          context: context,
          title: workshopLabel(context, '用所选原声创作', 'Create from selected excerpts'),
          builder: (sheetContext) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OmiButton(
                label: workshopLabel(sheetContext, '去创作选格式', 'Choose a format'),
                onPressed: () => Navigator.pop(sheetContext, false),
              ),
              const SizedBox(height: OmiSpacing.xs),
              OmiButton.secondary(
                label: workshopLabel(sheetContext, '查看已有草稿', 'Open existing draft'),
                onPressed: () => Navigator.pop(sheetContext, true),
              ),
            ],
          ),
        );
        if (!mounted || openExisting == null) return;
        if (openExisting) {
          final day = await api.day(date: existing.date);
          final match = api.recordingDraft(day, conversationId, segmentIds, draftId: existing.id);
          if (mounted && match != null) {
            await openWorkshopDraft(context, api, match.topic, match.draft);
          } else if (mounted) {
            OmiFeedback.error(context, context.l10n.failedTryAgain);
          }
          return;
        }
      }
      await openWorkshopRecording(context, conversationId, segmentIds, excerpt);
    } catch (failure) {
      if (mounted) OmiFeedback.error(context, workshopError(context, failure));
    } finally {
      api.close();
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = Text(workshopLabel(context, '去创作', 'Create'));
    final onPressed = _opening ? null : _open;
    final icon = widget.buttonIcon;
    return icon == null
        ? TextButton(onPressed: onPressed, style: widget.buttonStyle, child: label)
        : TextButton.icon(onPressed: onPressed, style: widget.buttonStyle, icon: icon, label: label);
  }
}

enum _WorkshopCoverStyle { magazine, editorial, nocturnal }

enum _WorkshopSection { daily, schedule, skills, trends }

class WorkshopPage extends StatefulWidget {
  const WorkshopPage(
      {super.key,
      required this.active,
      this.recording,
      this.analysisKey,
      this.onOpenProfile,
      this.initialSkill,
      this.emptyDraftBuilder});

  final WidgetBuilder? emptyDraftBuilder;
  final bool active;
  final VoidCallback? onOpenProfile;
  final WorkshopSkillSelection? initialSkill;
  final String? analysisKey;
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
  bool _waitingForRecording = false;
  late WorkshopSkillSelection? _selectedSkill = widget.initialSkill;
  int _creatorFormatIndex = 0;
  static const _creatorFormats = ['spoken', 'xiaohongshu', 'journal', 'quote'];
  String get _creatorFormat => _creatorFormats[_creatorFormatIndex];
  String? get _analysisHash => widget.analysisKey == null || widget.recording == null
      ? null
      : sha256.convert(utf8.encode(widget.recording!.excerpt)).toString();
  _WorkshopSection _section = _WorkshopSection.daily;
  String? _previewDraftId;
  final _dailyScroll = ScrollController();
  int _dayRequest = 0;
  int _scheduleRequest = 0;
  _WorkshopCoverStyle _coverStyle = _WorkshopCoverStyle.magazine;

  String _coverStyleLabel(BuildContext context, _WorkshopCoverStyle style) => switch (style) {
        _WorkshopCoverStyle.magazine => workshopLabel(context, '实景杂志风', 'Magazine'),
        _WorkshopCoverStyle.editorial => workshopLabel(context, '极简大字报', 'Editorial'),
        _WorkshopCoverStyle.nocturnal => workshopLabel(context, '暗夜质感', 'Nocturnal'),
      };

  ({WorkshopJson topic, WorkshopJson draft})? _matchingDraft(WorkshopJson? day) {
    final recording = widget.recording;
    if (day == null || recording == null) return null;
    final analysisKey = widget.analysisKey;
    return analysisKey == null
        ? _api.recordingDraft(day, recording.conversationId, recording.segmentIds,
            draftId: _recordingDraftId, outputFormat: _creatorFormat)
        : _api.analysisDraft(day, recording.conversationId, analysisKey, _analysisHash!,
            draftId: _recordingDraftId, outputFormat: _creatorFormat);
  }

  void _selectCreatorFormat(int index) {
    if (_busy || (index == _creatorFormatIndex && _previewDraftId == null)) return;
    setState(() {
      _creatorFormatIndex = index;
      _previewDraftId = null;
      _waitingForRecording = false;
      if (widget.recording != null) {
        _recordingDate = null;
        _recordingDraftId = null;
        _day = null;
        _loadedDate = null;
        _dayError = null;
      }
    });
    if (widget.recording != null && _connected) unawaited(_loadDay());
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
        outputFormat: _creatorFormat,
        analysisKey: widget.analysisKey,
        analysisContent: widget.analysisKey == null ? null : recording.excerpt,
      );
      if (!mounted) return;
      setState(() {
        _recordingDate = date;
        _recordingDraftId = result['draft_id'] as String?;
        _waitingForRecording = _recordingDraftId == null && result['status'] != 'completed';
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
    _dailyScroll.dispose();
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
    final link = (_link == null || _link!.expired) ? WorkshopLink() : _link!;
    if (!identical(link, _link)) {
      setState(() => _link = link);
    }
    final url = link.url;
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
        _waitingForRecording = false;
        _selectedSkill = null;
        _section = _WorkshopSection.daily;
        _previewDraftId = null;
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
      if (recording != null &&
          !generate &&
          _recordingDraftId == null &&
          (_recordingDate == null || _waitingForRecording)) {
        final analysisKey = widget.analysisKey;
        final match = analysisKey == null
            ? await _api.findRecordingDraft(recording.conversationId, recording.segmentIds,
                outputFormat: _creatorFormat)
            : await _api.findAnalysisDraft(recording.conversationId, analysisKey, _analysisHash!,
                outputFormat: _creatorFormat);
        if (!isCurrent()) return;
        if (match != null) {
          _recordingDate = match.date;
          _recordingDraftId = match.id;
          _waitingForRecording = false;
        }
      }
      final date = draftDate ?? (generate ? null : _recordingDate) ?? WorkshopApi.businessDate();
      final day = await _api.day(generate: generate, date: date, outputFormat: generate ? _creatorFormat : null);
      if (!isCurrent()) return;
      setState(() {
        _day = day;
        _loadedDate = date;
        _dayError = null;
        if (_waitingForRecording && !const {'pending', 'queued', 'processing', 'running'}.contains(day['status'])) {
          _waitingForRecording = false;
        }
      });
      final topics = _dayTopics(day);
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
    final selected = await showHmDatePickerSheet(
      context,
      initialDate: _draftDate == null ? today : DateTime.parse(_draftDate!),
      minimumDate: DateTime(2020),
      maximumDate: today,
    );
    if (!mounted || selected == null) return;
    final date = DateUtils.isSameDay(today, selected) ? null : selected.toIso8601String().split('T').first;
    if (date == _draftDate && _loadedDate == (date ?? WorkshopApi.businessDate())) return;
    setState(() {
      _draftDate = date;
      _day = null;
      _loadedDate = null;
      _dayError = null;
      _previewDraftId = null;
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
    if (widget.recording == null) {
      setState(() => _section = _WorkshopSection.schedule);
      return;
    }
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

  Future<void> _generateDaily() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _previewDraftId = null;
    });
    try {
      await _loadDay(generate: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showDraftPreview(WorkshopJson draft) {
    final formatIndex = _creatorFormats.indexOf(draft['output_format'] as String? ?? '');
    setState(() {
      _previewDraftId = draft['id'] as String;
      if (formatIndex >= 0) _creatorFormatIndex = formatIndex;
    });
    if (_dailyScroll.hasClients) {
      final duration = OmiMotion.of(context).standard;
      if (duration == Duration.zero) {
        _dailyScroll.jumpTo(0);
      } else {
        unawaited(_dailyScroll.animateTo(0, duration: duration, curve: Curves.easeOut));
      }
    }
  }

  Widget _formatPicker(BuildContext context, {bool showSelection = true}) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          spacing: 6,
          children: [
            for (final (index, format) in _creatorFormats.indexed)
              OmiFilterChip(
                label: _outputLabel(context, format),
                selected: showSelection && _creatorFormatIndex == index,
                selectedFill: HmColors.text,
                selectedInk: HmColors.card,
                idleFill: HmColors.chipBg,
                idleInk: HmColors.chipText,
                onSelected: () => _selectCreatorFormat(index),
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    String label(String zh, String en) => workshopLabel(context, zh, en);
    final link = _link;
    final day = _day;
    final today = WorkshopApi.businessDate();
    final shownDate = _loadedDate ?? _draftDate ?? _recordingDate ?? today;
    final viewingPastDrafts = shownDate != today;
    final topics = day == null ? const <WorkshopJson>[] : _dayTopics(day);
    final drafts = [
      for (final topic in topics)
        for (final draft in workshopRows(topic['drafts'])) (topic: topic, draft: draft),
    ];
    final draftHeading =
        viewingPastDrafts ? label('历史自动成稿', 'Past automatic drafts') : label('今日自动成稿', 'Today’s automatic drafts');
    final draftCount = drafts.length;
    final draftTotal = label('$draftCount 篇', '$draftCount');
    final recording = widget.recording;
    final draftMatch = _matchingDraft(day);
    final generating = const {'pending', 'queued', 'processing', 'running'}.contains(day?['status']);
    final dayError = day?['error'];
    final emptyDraftBuilder = widget.emptyDraftBuilder;
    final showHighlights = day != null &&
        draftCount == 0 &&
        !generating &&
        recording == null &&
        !viewingPastDrafts &&
        _dayError == null &&
        (dayError == null || dayError == '') &&
        emptyDraftBuilder != null;
    final scheduled = _scheduledCount;
    final desktopOrigin = WorkshopApi.localWebOrigin;
    final header = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (recording != null) const OmiBackButton(),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'CREATOR STUDIO',
                style: HmType.caption.copyWith(
                  fontSize: 10.5,
                  letterSpacing: 0.7,
                  fontWeight: FontWeight.w500,
                  color: HmColors.textSecondary,
                ),
              ),
              const SizedBox(height: 1),
              Semantics(
                header: true,
                child: Text(
                  label('灵感工坊', 'Inspiration Workshop'),
                  style: HmType.dockTitle,
                ),
              ),
            ],
          ),
        ),
        if (_connected)
          HmGlassPill(
            onTap: _editSettings,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.tune_rounded, size: 13, color: HmColors.textSecondary),
                const SizedBox(width: 5),
                Text(
                  day == null || viewingPastDrafts
                      ? context.l10n.settings
                      : label('今日 $draftCount 篇', '$draftCount today'),
                  style: TextStyle(color: HmColors.textSecondary),
                ),
              ],
            ),
          ),
        if (widget.onOpenProfile != null) ...[
          const SizedBox(width: 6),
          HmGlassIconButton(
            icon: Icon(Icons.person_outline_rounded, size: 19, color: HmColors.text),
            label: context.l10n.settings,
            onPressed: widget.onOpenProfile,
          ),
        ],
      ],
    );
    final navigation = [
      (
        _WorkshopSection.daily,
        label('每日灵感', 'Daily ideas'),
        day == null ? null : label('$draftCount 篇', '$draftCount'),
        Icons.auto_awesome_outlined,
      ),
      (
        _WorkshopSection.schedule,
        label('内容排期', 'Schedule'),
        scheduled == null ? null : label('$scheduled 篇', '$scheduled'),
        Icons.calendar_today_outlined,
      ),
      (_WorkshopSection.skills, label('方法论', 'Playbooks'), null, Icons.auto_stories_outlined),
      (_WorkshopSection.trends, label('全域热榜', 'Trending'), null, Icons.local_fire_department_outlined),
    ];
    final section = recording == null && _connected ? _section : _WorkshopSection.daily;
    final preview = drafts.where((item) => item.draft['id'] == _previewDraftId).firstOrNull ??
        drafts.where((item) => item.draft['output_format'] == _creatorFormat).firstOrNull;
    final previewHasFormat = preview == null || _creatorFormats.contains(preview.draft['output_format']);
    final previewText = preview == null ? null : _draftPages(preview.draft).join('\n\n');

    final content = switch (section) {
      _WorkshopSection.schedule => WorkshopSchedulePage(api: _api, embedded: true, onScheduleChanged: _loadSchedule),
      _WorkshopSection.skills => WorkshopSkillsPage(api: _api, embedded: true),
      _WorkshopSection.trends => WorkshopTrendsPage(api: _api, embedded: true),
      _WorkshopSection.daily => RefreshIndicator(
          onRefresh: _connected
              ? () async {
                  if (!_busy) await _reload();
                }
              : _restore,
          child: ListView(
            key: const PageStorageKey('workshop_daily_scroll'),
            controller: _dailyScroll,
            padding: const EdgeInsets.all(OmiSpacing.md),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              if (!_connected && _api.usesMainSession) ...[
                HmCard(
                    child: Text(label('账号连接尚未完成，请重试或在个人设置中重新登录。',
                        'Account connection is incomplete. Retry or sign in from settings.'))),
                TextButton(onPressed: _restore, child: Text(context.l10n.tryAgain)),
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
                  corners: HmCard.radiusLg,
                  padding: const EdgeInsets.all(OmiSpacing.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          HmIconBadge(
                            icon: Icons.auto_awesome_outlined,
                            color: HmColors.primary,
                            size: 38,
                            roundedSquare: true,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(label('连接 HollaMuse', 'Connect HollaMuse'), style: HmType.cardTitle),
                                const SizedBox(height: 2),
                                Text(WorkshopApi.origin.host, style: HmType.caption),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: OmiSpacing.sm),
                      Text(
                        label(
                          '授权使用 hollamuse.com 网页账号，同步自动成稿、内容排期、运营 Skill 和全域热榜。',
                          'Authorize your hollamuse.com account to sync drafts, schedules, skills, and trends.',
                        ),
                        style: HmType.secondary,
                      ),
                      if (link != null) ...[
                        const SizedBox(height: OmiSpacing.md),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md, vertical: OmiSpacing.sm),
                          decoration: BoxDecoration(
                            color: HmColors.chipBg,
                            borderRadius: HmCard.radius,
                            border: Border.all(color: HmColors.glassHairline),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(label('网页授权确认码（请在浏览器核对）', 'Browser confirmation code'), style: HmType.caption),
                              const SizedBox(height: 2),
                              SelectableText(
                                link.confirmation,
                                style: HmType.display.copyWith(fontFeatures: HmType.recordingDigits),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: OmiSpacing.md),
                      HmPrimaryButton(
                        color: HmColors.text,
                        foregroundColor: HmColors.card,
                        label: link == null
                            ? label('授权连接 hollamuse.com', 'Authorize hollamuse.com')
                            : label('打开网页授权', 'Authorize in browser'),
                        onPressed: _busy ? null : _connect,
                      ),
                      if (link != null) ...[
                        const SizedBox(height: OmiSpacing.xs),
                        Row(
                          children: [
                            Expanded(
                              child: TextButton.icon(
                                onPressed: _busy ? null : () => _copyDesktopAuthorization(desktopOrigin ?? WorkshopApi.origin),
                                icon: const Icon(Icons.copy_rounded, size: 16),
                                label: Text(label('复制授权链接', 'Copy auth link')),
                              ),
                            ),
                            Expanded(
                              child: FilledButton.tonal(
                                onPressed: _busy ? null : _finishConnection,
                                child: Text(label('我已授权，完成连接', 'Finish connecting')),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ] else ...[
                if (recording != null)
                  HmCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          widget.analysisKey == null
                              ? label('所选录音片段', 'Selected recording excerpt')
                              : label('当前分析', 'Selected analysis'),
                          style: HmType.cardTitle,
                        ),
                        const SizedBox(height: OmiSpacing.xs),
                        if (widget.analysisKey != null)
                          MarkdownBody(
                            data: recording.excerpt,
                            selectable: true,
                            styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
                              p: HmType.secondary.copyWith(height: 1.5),
                              h1: HmType.cardTitle,
                              h2: HmType.unit.copyWith(color: HmColors.text, fontWeight: FontWeight.w600, height: 1.3),
                              h3: HmType.secondary.copyWith(color: HmColors.text, fontWeight: FontWeight.w600),
                              h2Padding: const EdgeInsets.only(top: OmiSpacing.xxs),
                              h3Padding: const EdgeInsets.only(top: OmiSpacing.xxs),
                              blockSpacing: OmiSpacing.xs,
                              listBullet: HmType.secondary,
                              strong: HmType.secondary.copyWith(color: HmColors.text, fontWeight: FontWeight.w600),
                            ),
                          )
                        else
                          Text(recording.excerpt, style: HmType.secondary),
                        const SizedBox(height: OmiSpacing.xs),
                        _formatPicker(context),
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
                              ? label('打开草稿', 'Open draft')
                              : generating
                                  ? context.l10n.inProgress
                                  : widget.analysisKey != null
                                      ? label('用当前分析成稿', 'Write a draft from this analysis')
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
                if (recording == null)
                  HmCard(
                    corners: HmCard.radiusLg,
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _formatPicker(context, showSelection: previewHasFormat),
                        const SizedBox(height: 8),
                        if (_outputMeta(context, _creatorFormat).isNotEmpty) ...[
                          Text(
                            _outputMeta(context, _creatorFormat),
                            style: HmType.caption.copyWith(fontSize: 11, color: HmColors.textTertiary),
                          ),
                          const SizedBox(height: 6),
                        ],
                        if (preview != null) ...[
                          if (!previewHasFormat)
                            Text('${context.l10n.preview} · ${_draftFormatLabel(context, preview.draft)}',
                                style: HmType.caption),
                          Text(preview.draft['title'] as String, style: HmType.cardTitle),
                          const SizedBox(height: OmiSpacing.xs),
                          Text(
                            previewText!,
                            style: HmType.secondary,
                            maxLines: 6,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ] else
                          Text(
                            generating
                                ? context.l10n.inProgress
                                : day == null
                                    ? context.l10n.loading
                                    : label('这一天还没有这种格式的草稿。', 'No drafts in this format for this day.'),
                            style: HmType.secondary,
                          ),
                        const SizedBox(height: 12),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: OmiSpacing.xs,
                          runSpacing: OmiSpacing.xs,
                          children: [
                            Wrap(
                              spacing: OmiSpacing.xs,
                              runSpacing: OmiSpacing.xs,
                              children: [
                                if (_draftDate == null && previewHasFormat)
                                  OmiButton(
                                    label: label('生成${_outputLabel(context, _creatorFormat)}',
                                        'Generate ${_outputLabel(context, _creatorFormat)}'),
                                    size: OmiButtonSize.compact,
                                    isLoading: _busy || generating,
                                    colors: OmiButtonColors(background: HmColors.text, foreground: HmColors.card),
                                    onPressed: _busy || generating || day == null || _dayError != null
                                        ? null
                                        : _generateDaily,
                                  ),
                                if (preview != null) ...[
                                  OmiButton.secondary(
                                    label: label('打开草稿', 'Open draft'),
                                    size: OmiButtonSize.compact,
                                    onPressed: () => _openDraft(preview.topic, preview.draft),
                                  ),
                                  OmiButton.tertiary(
                                    label: context.l10n.copy,
                                    size: OmiButtonSize.compact,
                                    onPressed: () => OmiClipboard.copy(context, previewText!),
                                  ),
                                ],
                              ],
                            ),
                            if (showHighlights)
                              HmGlassPill(
                                onTap: _busy ? null : _pickDraftDate,
                                semanticLabel: label('选择成稿日期', 'Choose draft date'),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.calendar_today_outlined, size: 12, color: HmColors.textSecondary),
                                    const SizedBox(width: 5),
                                    Text(
                                      label('历史成稿', 'Past drafts'),
                                      style: TextStyle(color: HmColors.textSecondary),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                if (recording == null && !showHighlights)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.xxs),
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: OmiSpacing.xs,
                      runSpacing: OmiSpacing.xs,
                      children: [
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: OmiSpacing.xs,
                          children: [
                            Semantics(
                              header: true,
                              child: Text(
                                day == null || showHighlights ? draftHeading : '$draftHeading · $draftTotal',
                                style: HmType.unit.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                            if (draftCount > 0)
                              Semantics(
                                button: true,
                                label: _coverStyleLabel(context, _coverStyle),
                                child: InkWell(
                                  borderRadius: OmiRadius.pillAll,
                                  onTap: () => setState(() {
                                    const styles = _WorkshopCoverStyle.values;
                                    _coverStyle = styles[(styles.indexOf(_coverStyle) + 1) % styles.length];
                                  }),
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(minHeight: kOmiMinTapTarget),
                                    child: Center(
                                      widthFactor: 1,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.xs),
                                        child: Text(
                                          '· ${_coverStyleLabel(context, _coverStyle)}',
                                          style: HmType.caption,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: OmiSpacing.xxs,
                          children: [
                            if (recording == null) ...[
                              OmiIconButton(
                                onPressed: _busy ? null : _pickDraftDate,
                                icon: const Icon(Icons.calendar_today_outlined, size: 16),
                                label: label('选择成稿日期', 'Choose draft date'),
                                color: viewingPastDrafts ? HmColors.recordingLink : HmColors.textSecondary,
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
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
                if (day == null && _dayError == null)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: OmiSpacing.md),
                      child: OmiSpinner(size: OmiSpinnerSize.small),
                    ),
                  ),
                if (day != null) ...[
                  if (recording != null) Text(shownDate, style: HmType.caption),
                  if (day['error'] case final String error when error.isNotEmpty) Text(error, style: HmType.secondary),
                  if (showHighlights && widget.active) emptyDraftBuilder(context),
                  if (recording == null && draftCount == 0 && !showHighlights)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: OmiSpacing.sm),
                      child: Text(
                        generating ? context.l10n.inProgress : label('当天暂无成稿', 'No drafts for this day'),
                        style: HmType.secondary,
                      ),
                    ),
                  if (recording == null)
                    for (final item in drafts)
                      _WorkshopDraftCard(
                        key: ValueKey(item.draft['id']),
                        topic: item.topic,
                        draft: item.draft,
                        api: _api,
                        coverStyle: _coverStyle,
                        onOpen: () => _openDraft(item.topic, item.draft),
                        onPreview: !_busy ? () => _showDraftPreview(item.draft) : null,
                        onEdit: () => _openDraft(item.topic, item.draft, edit: true),
                        onOpenSchedule: _openSchedule,
                      ),
                ],
              ],
            ],
          ),
        ),
    };
    return HmBackground(
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.md, OmiSpacing.md, 0), child: header),
            if (_connected && recording == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.sm, OmiSpacing.md, 0),
                child: IntrinsicHeight(
                  child: Row(
                    spacing: 6,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (target, title, count, icon) in navigation)
                        Expanded(
                          child: _WorkshopPortal(
                            title: title,
                            count: count,
                            icon: icon,
                            selected: target == section,
                            onTap: () => setState(() => _section = target),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            if (_scheduleError case final error? when section == _WorkshopSection.schedule)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md),
                child: WorkshopError(error: error, onRetry: _loadSchedule),
              ),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }
}

class _WorkshopPortal extends StatelessWidget {
  const _WorkshopPortal({
    required this.title,
    this.count,
    this.icon,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String? count;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = selected ? HmColors.card : HmColors.text;
    return Semantics(
      selected: selected,
      button: true,
      child: HmCard(
        color: selected ? HmColors.text : null,
        borderColor: selected ? Colors.transparent : null,
        corners: HmCard.radius,
        margin: EdgeInsets.zero,
        padding: EdgeInsets.zero,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kOmiMinTapTarget),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (count != null)
                  Text(
                    count!,
                    style: HmType.cardTitle.copyWith(
                      fontSize: 13.5,
                      color: ink,
                      height: 1.1,
                      fontFeatures: HmType.recordingDigits,
                    ),
                    textAlign: TextAlign.center,
                  )
                else if (icon != null)
                  Icon(icon, size: 15, color: ink.withValues(alpha: selected ? 0.92 : 0.72)),
                const SizedBox(height: 4),
                Text(
                  title,
                  style: HmType.caption.copyWith(
                    fontSize: 10.5,
                    color: ink.withValues(alpha: selected ? 0.88 : 0.8),
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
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
    this.coverStyle = _WorkshopCoverStyle.magazine,
    required this.onOpen,
    this.onPreview,
    required this.onEdit,
    required this.onOpenSchedule,
  });

  final WorkshopJson topic;
  final WorkshopJson draft;
  final WorkshopApi api;
  final _WorkshopCoverStyle coverStyle;
  final VoidCallback onOpen;
  final VoidCallback? onPreview;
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
      corners: HmCard.radiusSm,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: widget.onPreview ?? widget.onOpen,
            child: _DraftPoster(
              topic: widget.topic,
              draft: draft,
              date: date,
              coverStyle: widget.coverStyle,
            ),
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
                                      borderRadius: OmiRadius.pillAll,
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
  const _DraftPoster({
    required this.topic,
    required this.draft,
    required this.date,
    this.coverStyle = _WorkshopCoverStyle.magazine,
  });

  final WorkshopJson topic;
  final WorkshopJson draft;
  final DateTime? date;
  final _WorkshopCoverStyle coverStyle;

  @override
  Widget build(BuildContext context) {
    final source = workshopRows(draft['sources'])
        .map((source) => source['title'])
        .whereType<String>()
        .where((title) => title.trim().isNotEmpty)
        .firstOrNull;
    final fontScale = MediaQuery.textScalerOf(context).scale(18) / 18;
    final minHeight = math.max(188.0, 145 * fontScale);
    if (coverStyle == _WorkshopCoverStyle.editorial) {
      return Container(
        constraints: BoxConstraints(minHeight: minHeight),
        color: HmColors.card,
        padding: const EdgeInsets.all(OmiSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: HmColors.divider, width: .5)),
              ),
              child: Padding(
                padding: const EdgeInsets.only(bottom: OmiSpacing.xs),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: OmiSpacing.sm,
                  children: [
                    Text(
                      _draftFormatLabel(context, draft),
                      style: HmType.caption.copyWith(color: HmColors.text, fontWeight: FontWeight.w600),
                    ),
                    if (date case final time?)
                      Text(
                        OmiDateFormat.of(context).dateTime(time),
                        style: HmType.caption.copyWith(fontFeatures: HmType.recordingDigits),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: OmiSpacing.sm),
              child: Text(
                draft['title'] as String,
                style: HmType.section,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: HmColors.divider, width: .5)),
              ),
              child: Padding(
                padding: const EdgeInsets.only(top: OmiSpacing.xs),
                child: Text(
                  source ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HmType.caption.copyWith(color: HmColors.methodologyInk, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final nocturnal = coverStyle == _WorkshopCoverStyle.nocturnal;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: ColoredBox(
            color: HmColors.posterBackground,
            child: WorkshopCover(topic: topic, selected: draft['cover_url'] as String?, poster: true),
          ),
        ),
        if (nocturnal) const Positioned.fill(child: ColoredBox(color: Colors.black54)),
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
        if (nocturnal)
          Positioned.fill(
            child: IgnorePointer(
              child: Padding(
                padding: const EdgeInsets.all(OmiSpacing.sm),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: OmiRadius.mdAll,
                    border: Border.all(color: Colors.white24, width: .5),
                  ),
                ),
              ),
            ),
          ),
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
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
                    Text(_draftFormatLabel(context, draft), style: HmType.posterMetadata),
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
                                  style: HmType.posterMetadata
                                      .copyWith(color: nocturnal ? HmColors.recordingHeartTrace : HmColors.mint)),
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
    final published = _scheduleStatus == 'published';
    final editing = _editing && !published;
    return WorkshopScaffold(
      title: _draftFormatLabel(context, widget.draft),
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
                if (source['system'] == 'omi_analysis')
                  Text(workshopLabel(context, '录音分析', 'Recording analysis'), style: HmType.caption),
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
                if (source['system'] == 'omi_analysis' &&
                    source['owner_id'] == widget.api.owner &&
                    source['conversation_id'] is String)
                  TextButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _run(() async {
                              final conversation = await getConversationById(source['conversation_id'] as String);
                              if (!context.mounted) return;
                              if (conversation == null) throw StateError('Recording unavailable');
                              await routeToPage(context, ConversationDetailPage(conversation: conversation));
                            }),
                    icon: const Icon(Icons.description_outlined),
                    label: Text(workshopLabel(context, '打开录音', 'Open recording')),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
