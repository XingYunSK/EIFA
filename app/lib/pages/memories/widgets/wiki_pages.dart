import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;

import 'package:omi/backend/http/api/wiki_api.dart';
import 'package:omi/pages/memories/widgets/memory_graph_sources.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/other/temp.dart';

// Same grammar as the compiler. Leave escaped brackets, images and Markdown links alone.
final _wikiRefs = RegExp(r'(?<![!\\])\[\s*([0-9]+(?:\s*[,，、]\s*[0-9]+)*)\s*\](?!\()');
final _refDigits = RegExp(r'[0-9]+');

String _stripWikiRefs(String text) => text
    .replaceAll(_wikiRefs, '')
    .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
    .replaceAllMapped(RegExp(r'\s+([，。；：、！？,.!?;:])'), (m) => m[1]!)
    .trim();

Iterable<int> _numbersIn(Match group) =>
    _refDigits.allMatches(group[1]!).map((m) => int.tryParse(m[0]!)).whereType<int>().where((n) => n > 0);

String _referenceLabel(WikiPageSummary page, int number, bool zh) => '[$number]';

Future<void> _openWikiRef(BuildContext context, WikiPageSummary page, int number) async {
  final target = page.citationRefs[number];
  if (target != null) {
    await openGraphRecording(context, target.conversationId, target.segmentId);
    return;
  }
  final zh = Localizations.localeOf(context).languageCode == 'zh';
  if (page.citations.isEmpty) {
    OmiFeedback.error(context, zh ? '这条词条暂无可查看的来源' : 'No sources available for this page.');
    return;
  }
  await routeToPage(
      context,
      MemoryGraphSources(
        title: zh ? '词条全部来源' : 'All page sources',
        ids: const [],
        recordings: page.citations,
      ));
}

class _WikiCitedText extends StatefulWidget {
  const _WikiCitedText(this.text, {required this.page, required this.style, this.maxLines});

  final String text;
  final WikiPageSummary page;
  final TextStyle style;
  final int? maxLines;

  @override
  State<_WikiCitedText> createState() => _WikiCitedTextState();
}

class _WikiCitedTextState extends State<_WikiCitedText> {
  final _taps = <int, TapGestureRecognizer>{};
  bool _opening = false;

  Future<void> _open(int number) async {
    if (_opening) return;
    _opening = true;
    try {
      await _openWikiRef(context, widget.page, number);
    } finally {
      _opening = false;
    }
  }

  @override
  void dispose() {
    for (final tap in _taps.values) {
      tap.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final spans = <InlineSpan>[];
    var offset = 0;
    for (final group in _wikiRefs.allMatches(widget.text)) {
      final numbers = _numbersIn(group);
      if (numbers.isEmpty) continue;
      if (group.start > offset) spans.add(TextSpan(text: widget.text.substring(offset, group.start)));
      for (final number in numbers) {
        final exact = widget.page.citationRefs.containsKey(number);
        spans.add(TextSpan(
          text: '\u2060${_referenceLabel(widget.page, number, zh)}',
          semanticsLabel:
              exact ? (zh ? '打开原声片段 $number' : 'Open excerpt $number') : (zh ? '查看词条全部来源' : 'Show all page sources'),
          style: widget.style.copyWith(fontSize: 11.5, color: HmColors.textTertiary, fontWeight: FontWeight.w500),
          recognizer: _taps.putIfAbsent(number, () => TapGestureRecognizer()..onTap = () => _open(number)),
        ));
      }
      offset = group.end;
    }
    if (offset < widget.text.length) spans.add(TextSpan(text: widget.text.substring(offset)));
    return Text.rich(
      TextSpan(children: spans),
      style: widget.style,
      maxLines: widget.maxLines,
      overflow: widget.maxLines == null ? null : TextOverflow.ellipsis,
    );
  }
}

class _WikiRefSyntax extends md.InlineSyntax {
  _WikiRefSyntax(this.page, this.zh) : super(_wikiRefs.pattern);

  final WikiPageSummary page;
  final bool zh;

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final numbers = _numbersIn(match);
    if (numbers.isEmpty) parser.addNode(md.Text(match[0]!));
    for (final number in numbers) {
      parser.addNode(md.Text('\u2060'));
      parser.addNode(md.Element.text('a', _referenceLabel(page, number, zh))..attributes['href'] = 'wiki-ref:$number');
    }
    return true;
  }
}

String _wikiTypeLabel(String pageType, bool zh) => switch (pageType) {
      'methodology' => zh ? '方法论' : 'Playbook',
      'project' => zh ? '项目' : 'Project',
      'person' => zh ? '人物' : 'People',
      _ => zh ? '主题' : 'Topic',
    };

Color _wikiTypeColor(String pageType) => switch (pageType) {
      'methodology' => HmColors.methodologyInk,
      'project' => HmColors.isDark ? const Color(0xFFF5B293) : HmColors.warning,
      'person' => HmColors.isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
      _ => HmColors.isDark ? const Color(0xFF5EEAD4) : const Color(0xFF0F766E),
    };

class _WikiTypeBadge extends StatelessWidget {
  const _WikiTypeBadge({required this.pageType});

  final String pageType;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final tint = _wikiTypeColor(pageType);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: HmColors.isDark ? 0.18 : 0.10),
        borderRadius: OmiRadius.pillAll,
      ),
      child: Text(
        _wikiTypeLabel(pageType, zh),
        style: HmType.caption.copyWith(
          fontSize: 10.5,
          color: tint,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _WikiGraphLinks extends StatelessWidget {
  const _WikiGraphLinks({
    required this.nodeIds,
    required this.nodeLabels,
    required this.onOpen,
    this.excludeTitle,
  });

  final List<String> nodeIds;
  final Map<String, String> nodeLabels;
  final ValueChanged<String>? onOpen;
  final String? excludeTitle;

  @override
  Widget build(BuildContext context) {
    final open = onOpen;
    if (open == null) return const SizedBox.shrink();
    final selfTitle = excludeTitle?.trim().toLowerCase();
    final links = <String, String>{
      for (final id in nodeIds)
        if (nodeLabels[id] case final String label
            when label.isNotEmpty && (selfTitle == null || label.trim().toLowerCase() != selfTitle))
          id: label,
    };
    if (links.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final link in links.entries)
            OmiFilterChip(
              key: ValueKey('wiki_graph_${link.key}'),
              label: '[[${link.value}]]',
              semanticsLabel: '${context.l10n.memoryConstellation}: ${link.value}',
              selected: false,
              idleFill: HmColors.chipBg,
              idleInk: HmColors.accent,
              onSelected: () => open(link.key),
            ),
        ],
      ),
    );
  }
}

class KnowledgeViewTitle extends StatelessWidget {
  const KnowledgeViewTitle({super.key, required this.wiki});

  final bool wiki;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            wiki ? (zh ? '录音自动提炼' : 'AUTO-COMPILED KNOWLEDGE') : 'MEMORY NEBULA',
            style: HmType.caption.copyWith(
              fontSize: 10.5,
              letterSpacing: 0.7,
              fontWeight: FontWeight.w500,
              color: HmColors.textSecondary,
            ),
          ),
          Text(
            wiki ? (zh ? '个人 Wiki' : 'Personal Wiki') : (zh ? context.l10n.memoryConstellation : 'Constellation'),
            style: HmType.dockTitle,
          ),
        ],
      ),
    );
  }
}

class WikiLibraryPage extends StatefulWidget {
  const WikiLibraryPage({
    super.key,
    this.graphSlivers,
    this.embedded = false,
    this.graphNodeLabels = const {},
    this.onOpenGraphNode,
    this.refreshGraph,
    this.loadLibrary = _defaultLoadLibrary,
    this.loadPage = WikiApi.getPage,
    this.compileTopic = _defaultCompile,
    this.distill = _defaultDistill,
    this.deletePage = WikiApi.deletePage,
  });

  final List<Widget>? graphSlivers;
  final bool embedded;
  final Map<String, String> graphNodeLabels;
  final ValueChanged<String>? onOpenGraphNode;
  final Future<void> Function()? refreshGraph;
  final Future<WikiLibraryData> Function({String? pageType}) loadLibrary;
  final Future<WikiPageDetail> Function(String pageId) loadPage;
  final Future<WikiPageDetail> Function({
    required String topic,
    String? pageType,
    String? nodeId,
    bool force,
  }) compileTopic;
  final Future<WikiDistillResult> Function() distill;
  final Future<void> Function(String pageId) deletePage;

  static Future<WikiLibraryData> _defaultLoadLibrary({String? pageType}) => WikiApi.listPages(pageType: pageType);

  static Future<WikiPageDetail> _defaultCompile({
    required String topic,
    String? pageType,
    String? nodeId,
    bool force = false,
  }) =>
      WikiApi.compileTopic(topic: topic, pageType: pageType, nodeId: nodeId, force: force);

  static Future<WikiDistillResult> _defaultDistill() => WikiApi.distill();

  @override
  State<WikiLibraryPage> createState() => _WikiLibraryPageState();
}

class _WikiLibraryPageState extends State<WikiLibraryPage> {
  String _selectedFilter = 'all';
  String _customTopicType = 'methodology';
  final TextEditingController _customTopicController = TextEditingController();
  bool _loading = true;
  int _loadRevision = 0;
  bool _distilling = false;
  bool _showDistill = false;
  String? _compilingTopic;
  String? _error;
  String? _expandedId;
  Future<WikiPageDetail>? _expandedPage;
  WikiLibraryData _data = const WikiLibraryData(pages: [], suggestions: []);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _customTopicController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final revision = ++_loadRevision;
    setState(() {
      _loading = true;
      _error = null;
      _expandedId = null;
      _expandedPage = null;
    });
    try {
      final result = await widget.loadLibrary(pageType: _selectedFilter == 'all' ? null : _selectedFilter);
      if (!mounted || revision != _loadRevision) return;
      setState(() {
        _data = result;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || revision != _loadRevision) return;
      setState(() {
        _loading = false;
        _error = _t('无法读取知识库，请重试。', 'Could not load Wiki library.');
      });
    }
  }

  String _t(String zh, String en) => Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

  Future<void> _runDistill() async {
    if (_distilling || _compilingTopic != null) return;
    setState(() => _distilling = true);
    try {
      final result = await widget.distill();
      if (!mounted) return;
      if (result.errors.isNotEmpty) {
        if (result.compiledCount == 0) {
          OmiFeedback.error(context, _t('这次没有生成词条，请重试。', 'No pages could be compiled. Try again.'));
        } else {
          OmiFeedback.info(
              context,
              _t('已生成 ${result.compiledCount} 篇，部分词条失败。',
                  'Compiled ${result.compiledCount} pages. Some pages could not be compiled.'));
        }
      } else if (result.alreadyUpToDate) {
        OmiFeedback.info(
          context,
          _t('知识库已是最新，有新录音后再来沉淀', 'Wiki is already up to date'),
        );
      } else if (result.compiledCount > 0) {
        OmiFeedback.confirm(
          context,
          _t('已沉淀 ${result.compiledCount} 篇 Wiki 词条', 'Distilled ${result.compiledCount} Wiki pages'),
        );
      } else {
        OmiFeedback.info(context, _t('暂时没有可以生成词条的新素材。', 'There is no new material to compile yet.'));
      }
      await _load();
    } on WikiApiException catch (err) {
      if (!mounted) return;
      if (err.statusCode == 409) {
        OmiFeedback.info(context, _t('正在后台沉淀中，请稍候刷新查看', 'Distillation is already running.'));
      } else {
        OmiFeedback.error(context, _t('自动沉淀失败，请稍后重试', 'Distillation failed. Try again.'));
      }
    } catch (_) {
      if (mounted) OmiFeedback.error(context, _t('自动沉淀失败，请稍后重试', 'Distillation failed. Try again.'));
    } finally {
      if (mounted) setState(() => _distilling = false);
    }
  }

  Future<void> _submitCustomTopic() async {
    if (_distilling || _compilingTopic != null) return;
    final topic = _customTopicController.text.trim();
    if (topic.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() => _compilingTopic = topic);
    try {
      final detail = await widget.compileTopic(
        topic: topic,
        pageType: _customTopicType,
        force: false,
      );
      if (!mounted) return;
      _customTopicController.clear();
      setState(() => _showDistill = false);
      await routeToPage(
        context,
        WikiPageDetailPage(
          pageId: detail.id,
          initialPage: detail,
          graphNodeLabels: widget.graphNodeLabels,
          onOpenGraphNode: widget.onOpenGraphNode,
          loadPage: widget.loadPage,
          compileTopic: widget.compileTopic,
          deletePage: widget.deletePage,
        ),
      );
      if (mounted) await _load();
    } on WikiApiException catch (err) {
      if (!mounted) return;
      if (err.statusCode == 404 && err.detail == 'no_wiki_evidence') {
        OmiFeedback.info(
          context,
          _t('录音中暂未找到与「$topic」相关的内容', 'No recordings found matching "$topic".'),
        );
      } else {
        OmiFeedback.error(context, _t('生成词条失败，请重试', 'Could not compile topic page.'));
      }
    } catch (_) {
      if (mounted) OmiFeedback.error(context, _t('生成词条失败，请重试', 'Could not compile topic page.'));
    } finally {
      if (mounted) setState(() => _compilingTopic = null);
    }
  }

  Future<void> _openExisting(WikiPageSummary summary, {WikiPageDetail? detail}) async {
    await routeToPage(
      context,
      WikiPageDetailPage(
        pageId: summary.id,
        initialPage: detail,
        graphNodeLabels: widget.graphNodeLabels,
        onOpenGraphNode: widget.onOpenGraphNode,
        loadPage: widget.loadPage,
        compileTopic: widget.compileTopic,
        deletePage: widget.deletePage,
      ),
    );
    if (mounted) await _load();
  }

  void _toggleEntry(WikiPageSummary page) {
    setState(() {
      final open = _expandedId != page.id;
      _expandedId = open ? page.id : null;
      _expandedPage = open ? widget.loadPage(page.id) : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final filters = [
      ('all', _t('全部', 'All')),
      ('methodology', _t('方法论', 'Playbooks')),
      ('project', _t('项目', 'Projects')),
      ('person', _t('人物', 'People')),
      ('entity', _t('主题', 'Topics')),
    ];
    final actionableSuggestions = _loading || _error != null
        ? const <WikiSuggestion>[]
        : _data.suggestions.where((s) => !s.hasPage || s.needsUpdate).toList();
    final busy = _distilling || _compilingTopic != null;

    const title = KnowledgeViewTitle(wiki: true);
    final refresh = OmiIconButton(
      icon: const Icon(Icons.refresh_rounded),
      label: _t('刷新', 'Refresh'),
      onPressed: _loading ? null : _load,
    );
    final embedded = widget.embedded || widget.graphSlivers != null;
    final filterRow = Padding(
      padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xxs, OmiSpacing.md, 0),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          spacing: 6,
          children: [
            for (final (key, label) in filters)
              OmiFilterChip(
                label: label,
                selected: _selectedFilter == key,
                selectedFill: HmColors.text,
                selectedInk: HmColors.card,
                idleFill: HmColors.isDark ? HmColors.card : HmColors.glassStrong,
                idleInk: HmColors.textSecondary,
                onSelected: () {
                  setState(() {
                    _selectedFilter = key;
                    _showDistill = false;
                  });
                  _load();
                },
              ),
          ],
        ),
      ),
    );
    final distillBar = Padding(
      padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xxs, OmiSpacing.md, OmiSpacing.xxs),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                if (!busy && actionableSuggestions.isNotEmpty) ...[
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(color: HmColors.accent, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Text(
                    !busy && actionableSuggestions.isNotEmpty
                        ? _t('有新录音可沉淀', 'New recordings ready to distill')
                        : _t('从录音提炼方法论与主题', 'Distill playbooks & topics from recordings'),
                    style: HmType.caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            expanded: _showDistill,
            child: OmiButton(
              key: const ValueKey('wiki_distill_toggle'),
              label: _t('沉淀', 'Distill'),
              variant: OmiButtonVariant.tertiary,
              size: OmiButtonSize.compact,
              labelStyle: HmType.unit.copyWith(fontSize: 12, fontWeight: FontWeight.w600),
              leading: busy
                  ? const OmiSpinner(size: OmiSpinnerSize.small)
                  : Icon(_showDistill ? Icons.expand_less_rounded : Icons.auto_awesome_rounded, size: 15),
              colors: OmiButtonColors(
                background: HmColors.isDark ? HmColors.card : HmColors.glassStrong,
                foreground: HmColors.text,
              ),
              onPressed: () => setState(() => _showDistill = !_showDistill),
            ),
          ),
        ],
      ),
    );
    final filterExtent = (48.0 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0)).ceilToDouble();
    final content = RefreshIndicator(
      onRefresh: () async {
        await Future.wait([_load(), if (widget.refreshGraph case final reload?) reload()]);
      },
      child: CustomScrollView(
        key: widget.graphSlivers != null ? const PageStorageKey('memory_constellation') : null,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (widget.graphSlivers case final graph?) ...[
            ...graph,
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.sm, OmiSpacing.md, 0),
                child: Row(children: [Expanded(child: Semantics(header: true, child: title)), refresh]),
              ),
            ),
            SliverToBoxAdapter(child: filterRow),
          ] else
            SliverPersistentHeader(
              pinned: true,
              delegate: _PinnedFilterHeader(extent: filterExtent, child: filterRow),
            ),
          SliverToBoxAdapter(child: distillBar),
          if (_showDistill)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xs, OmiSpacing.md, 0),
                child: HmCard(
                  corners: HmCard.radiusMd,
                  padding: const EdgeInsets.all(14),
                  margin: EdgeInsets.zero,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _t(
                          '从录音自动提炼方法论和主题，或输入自定义主题定向生成。',
                          'Compile playbooks and topics from recordings, or enter a custom topic.',
                        ),
                        style: HmType.unit,
                      ),
                      const SizedBox(height: OmiSpacing.xs),
                      OmiButton(
                        key: const ValueKey('wiki_distill_button'),
                        label:
                            _distilling ? _t('正在沉淀…', 'Distilling…') : _t('一键沉淀方法论与主题', 'Distill playbooks & topics'),
                        isLoading: _distilling,
                        colors: OmiButtonColors(background: HmColors.text, foreground: HmColors.card),
                        onPressed: busy ? null : _runDistill,
                        size: OmiButtonSize.compact,
                      ),
                      const SizedBox(height: OmiSpacing.sm),
                      Row(
                        children: [
                          Icon(Icons.add_rounded, size: 15, color: HmColors.textSecondary),
                          const SizedBox(width: 4),
                          Text(_t('自定义主题', 'Custom topic'), style: HmType.caption),
                        ],
                      ),
                      const SizedBox(height: 6),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          spacing: 6,
                          children: [
                            for (final (key, label) in [
                              ('methodology', _t('方法论', 'Playbook')),
                              ('project', _t('项目', 'Project')),
                              ('person', _t('人物', 'Person')),
                              ('entity', _t('主题', 'Topic')),
                            ])
                              OmiFilterChip(
                                key: ValueKey('wiki_custom_type_$key'),
                                label: label,
                                selected: _customTopicType == key,
                                selectedFill: HmColors.text,
                                selectedInk: HmColors.card,
                                idleFill: HmColors.isDark ? HmColors.card : HmColors.glassStrong,
                                idleInk: HmColors.textSecondary,
                                onSelected: () {
                                  if (!busy) setState(() => _customTopicType = key);
                                },
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: OmiSpacing.xs),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: TextField(
                              key: const ValueKey('wiki_custom_topic_input'),
                              controller: _customTopicController,
                              enabled: !busy,
                              textInputAction: TextInputAction.done,
                              onSubmitted: (_) => _submitCustomTopic(),
                              style: HmType.unit.copyWith(color: HmColors.text, fontSize: 13.5),
                              decoration: InputDecoration(
                                hintText: _t('输入主题，如：出海冷启动、抖音批量投流', 'Enter topic, e.g. global launch'),
                                hintStyle: HmType.caption.copyWith(color: HmColors.textTertiary),
                                isDense: true,
                                filled: true,
                                fillColor: HmColors.isDark ? HmColors.card : HmColors.glassStrong,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(color: HmColors.glassBorder),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(color: HmColors.glassBorder),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(color: HmColors.accent),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OmiButton(
                            key: const ValueKey('wiki_custom_topic_submit'),
                            label: _compilingTopic != null ? _t('生成中', 'Working') : _t('生成', 'Create'),
                            isLoading: _compilingTopic != null,
                            colors: OmiButtonColors(background: HmColors.accent, foreground: Colors.white),
                            size: OmiButtonSize.compact,
                            onPressed: busy ? null : _submitCustomTopic,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_loading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: OmiSpinner()),
            )
          else if (_error != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, style: HmType.secondary),
                    const SizedBox(height: OmiSpacing.sm),
                    OmiButton.secondary(label: _t('重试', 'Retry'), onPressed: _load),
                  ],
                ),
              ),
            )
          else if (_data.pages.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(OmiSpacing.lg),
                  child: Text(
                    _t('暂无词条。点上方「沉淀」，从录音生成词条。', 'No pages yet. Tap Distill to create pages from recordings.'),
                    textAlign: TextAlign.center,
                    style: HmType.secondary,
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xs, OmiSpacing.md, OmiSpacing.xl),
              sliver: SliverList.builder(
                itemCount: _data.pages.length,
                itemBuilder: (context, index) {
                  final page = _data.pages[index];
                  final expanded = _expandedId == page.id;
                  final summaryText = _stripWikiRefs(page.summary);
                  final isMethodology = page.pageType == 'methodology';
                  final highlightText = isMethodology
                      ? (page.methodologyPoints.isNotEmpty ? _stripWikiRefs(page.methodologyPoints.first) : '')
                      : (page.keyFacts.isNotEmpty ? _stripWikiRefs(page.keyFacts.first) : '');
                  final metadata = [
                    if (page.version > 1) 'v${page.version}',
                    _t('${page.sourceCount} 条来源', '${page.sourceCount} sources'),
                  ].join(' · ');
                  return HmCard(
                    key: ValueKey(page.id),
                    corners: HmCard.radiusMd,
                    borderColor: expanded ? HmColors.accent.withValues(alpha: 0.35) : HmColors.glassBorder,
                    borderWidth: 1.0,
                    padding: const EdgeInsets.all(14),
                    onTap: () => _toggleEntry(page),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            _WikiTypeBadge(pageType: page.pageType),
                            const SizedBox(width: OmiSpacing.xs),
                            Expanded(
                              child: Text(
                                metadata,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: HmType.caption.copyWith(
                                  fontSize: 10.5,
                                  color: HmColors.textTertiary,
                                  fontFeatures: HmType.recordingDigits,
                                ),
                                textAlign: TextAlign.end,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                                color: HmColors.textTertiary, size: 17),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          page.title,
                          style: HmType.cardTitle.copyWith(fontSize: 14.5, fontWeight: FontWeight.w600, height: 1.32),
                        ),
                        if (summaryText.isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Text(
                            summaryText,
                            style: HmType.secondary.copyWith(fontSize: 12.5, height: 1.5),
                            maxLines: expanded ? 6 : 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                        if (highlightText.isNotEmpty) ...[
                          const SizedBox(height: OmiSpacing.xs),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Icon(
                                  isMethodology ? Icons.lightbulb_outline_rounded : Icons.notes_rounded,
                                  size: isMethodology ? 14 : 13.5,
                                  color: isMethodology ? HmColors.methodologyInk : HmColors.textTertiary,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  highlightText,
                                  style: HmType.caption.copyWith(
                                    color: isMethodology ? HmColors.methodologyInk : HmColors.textSecondary,
                                    height: 1.45,
                                  ),
                                  maxLines: expanded ? null : 2,
                                  overflow: expanded ? null : TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (expanded) ...[
                          const SizedBox(height: 10),
                          Divider(height: 1, thickness: 0.5, color: HmColors.glassHairline),
                          FutureBuilder<WikiPageDetail>(
                            key: ValueKey(_expandedPage),
                            future: _expandedPage,
                            builder: (context, snapshot) {
                              if (snapshot.connectionState != ConnectionState.done) {
                                return const Padding(
                                  padding: EdgeInsets.symmetric(vertical: OmiSpacing.sm),
                                  child: OmiSpinner(size: OmiSpinnerSize.small),
                                );
                              }
                              final detail = snapshot.data;
                              if (detail == null) {
                                return OmiButton.tertiary(
                                  label: context.l10n.tryAgain,
                                  onPressed: () => setState(() => _expandedPage = widget.loadPage(page.id)),
                                );
                              }
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _WikiGraphLinks(
                                    nodeIds: detail.linkedNodeIds,
                                    nodeLabels: widget.graphNodeLabels,
                                    onOpen: widget.onOpenGraphNode,
                                    excludeTitle: page.title,
                                  ),
                                  if (detail.citations.isNotEmpty) const SizedBox(height: 8),
                                  for (final source in detail.citations.take(2))
                                    RecordingGraphSourceCard(
                                      key: ValueKey((source.conversationId, detail.version)),
                                      source: source,
                                      references: detail.referencesFor(source.conversationId),
                                      compact: true,
                                    ),
                                  Align(
                                    alignment: AlignmentDirectional.centerEnd,
                                    child: OmiButton(
                                      variant: OmiButtonVariant.tertiary,
                                      label: _t('打开完整词条 →', 'Open full page →'),
                                      size: OmiButtonSize.compact,
                                      colors: OmiButtonColors(background: Colors.transparent, foreground: HmColors.accent),
                                      onPressed: () => _openExisting(page, detail: detail),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
    if (embedded) return content;
    return Scaffold(
      backgroundColor: HmColors.page,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        leading: const OmiBackButton(),
        title: title,
        actions: [refresh],
      ),
      body: HmBackground(child: content),
    );
  }
}

class WikiPageDetailPage extends StatefulWidget {
  const WikiPageDetailPage({
    super.key,
    this.pageId,
    this.topic,
    this.nodeId,
    this.fallbackNodeType,
    this.initialPage,
    this.graphNodeLabels = const {},
    this.onOpenGraphNode,
    this.loadPage = WikiApi.getPage,
    this.compileTopic = _defaultCompile,
    this.updatePage = WikiApi.updatePage,
    this.deletePage = WikiApi.deletePage,
  });

  final String? pageId;
  final String? topic;
  final String? nodeId;
  final String? fallbackNodeType;
  final WikiPageDetail? initialPage;
  final Future<WikiPageDetail> Function(WikiPageDetail page) updatePage;
  final Map<String, String> graphNodeLabels;
  final ValueChanged<String>? onOpenGraphNode;
  final Future<WikiPageDetail> Function(String pageId) loadPage;
  final Future<WikiPageDetail> Function({
    required String topic,
    String? pageType,
    String? nodeId,
    bool force,
  }) compileTopic;
  final Future<void> Function(String pageId) deletePage;

  static Future<WikiPageDetail> _defaultCompile({
    required String topic,
    String? pageType,
    String? nodeId,
    bool force = false,
  }) =>
      WikiApi.compileTopic(topic: topic, pageType: pageType, nodeId: nodeId, force: force);

  @override
  State<WikiPageDetailPage> createState() => _WikiPageDetailPageState();
}

class _WikiPageDetailPageState extends State<WikiPageDetailPage> {
  final ScrollController _scrollController = ScrollController();
  WikiPageDetail? _page;
  bool _loading = true;
  bool _updating = false;
  bool _openingRef = false;
  bool _showAppBarTitle = false;
  bool _principlesExpanded = false;
  bool _factsExpanded = false;
  bool _citationsExpanded = false;
  String? _error;

  static const int _collapsedListLimit = 5;

  List<Widget> _buildCollapsibleBulletItems(
    WikiPageDetail page,
    List<String> items,
    bool expanded,
    VoidCallback onToggle,
  ) {
    final visible = expanded ? items : items.take(_collapsedListLimit);
    return [
      for (final item in visible)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: _WikiCitedText(
            '• $item',
            page: page,
            style: HmType.secondary.copyWith(fontSize: 14, color: HmColors.text, height: 1.5),
          ),
        ),
      if (items.length > _collapsedListLimit)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: GestureDetector(
            onTap: onToggle,
            child: Text(
              expanded
                  ? _t('收起 ▲', 'Show less ▲')
                  : _t('展开全部 ${items.length} 条 ▼', 'Show all ${items.length} ▼'),
              style: HmType.caption.copyWith(color: HmColors.accent, fontWeight: FontWeight.w600),
            ),
          ),
        ),
    ];
  }

  void _onScroll() {
    final show = _scrollController.hasClients && _scrollController.offset > 56;
    if (show != _showAppBarTitle && mounted) {
      setState(() => _showAppBarTitle = show);
    }
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    if (widget.initialPage != null) {
      _page = widget.initialPage;
      _loading = false;
    } else {
      _loadOrCompile();
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  String _t(String zh, String en) => Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

  String? _inferredType() => switch (widget.fallbackNodeType) {
        'person' || 'organization' => 'person',
        'event' => 'project',
        _ => null,
      };

  Future<void> _loadOrCompile() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final WikiPageDetail detail;
      if (widget.pageId != null && widget.pageId!.isNotEmpty) {
        detail = await widget.loadPage(widget.pageId!);
      } else {
        detail = await widget.compileTopic(
          topic: widget.topic ?? '',
          pageType: _inferredType(),
          nodeId: widget.nodeId,
        );
      }
      if (!mounted) return;
      setState(() {
        _page = detail;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _t('未能加载或生成该词条，请重试。', 'Could not load or compile this Wiki page.');
      });
    }
  }

  Future<void> _recompile() async {
    final current = _page;
    if (current == null || _updating) return;
    setState(() => _updating = true);
    try {
      final updated = await widget.updatePage(current);
      if (!mounted) return;
      setState(() => _page = updated);
      OmiFeedback.confirm(context, _t('已增量更新到 v${updated.version}', 'Updated to v${updated.version}'));
    } catch (error) {
      if (!mounted) return;
      final message = switch (error) {
        WikiApiException(detail: 'wiki_page_not_found') =>
          _t('找不到原词条，请返回知识库刷新', 'Page not found. Refresh the library.'),
        WikiApiException(detail: 'no_wiki_evidence') =>
          _t('没有可用于更新的录音片段', 'No recording excerpts available for this update.'),
        WikiApiException(detail: 'wiki_page_changed') =>
          _t('词条已变更，请重新打开后更新', 'Page changed. Reopen it before updating.'),
        _ => _t('词条更新失败，请重试', 'Could not update page.'),
      };
      OmiFeedback.error(context, message);
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  Future<void> _deleteCurrent() async {
    final current = _page;
    if (current == null) return;
    try {
      await widget.deletePage(current.id);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) OmiFeedback.error(context, _t('删除失败，请重试', 'Could not delete page.'));
    }
  }

  void _showRevisions(WikiPageDetail page) {
    final hasCurrentNote = page.changeNote.isNotEmpty;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(OmiSpacing.lg, 0, OmiSpacing.lg, OmiSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(_t('历史版本', 'Revision history'), style: HmType.cardTitle),
              const SizedBox(height: OmiSpacing.sm),
              if (!hasCurrentNote && page.revisions.isEmpty)
                Text(_t('当前为首次生成版本（v1）。', 'This is the initial revision (v1).'), style: HmType.secondary)
              else ...[
                if (hasCurrentNote)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Text('v${page.version}', style: HmType.cardTitle.copyWith(color: HmColors.accent)),
                    title: Text(page.changeNote, style: HmType.secondary.copyWith(color: HmColors.text)),
                  ),
                for (final rev in page.revisions)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Text('v${rev.version}', style: HmType.cardTitle),
                    title: Text(rev.changeNote.isNotEmpty ? rev.changeNote : rev.summary, style: HmType.secondary),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    return Scaffold(
      backgroundColor: HmColors.page,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        leadingWidth: 58,
        leading: Center(
          child: OmiBackButton.circled(
            fillColor: HmColors.isDark ? HmColors.card : HmColors.glassStrong,
            color: HmColors.text,
            border: Border.all(
              color: HmColors.isDark ? HmColors.cardBorder : HmColors.glassBorder,
              width: 1,
            ),
            boxShadow: HmColors.cardShadowForTheme,
          ),
        ),
        title: page == null
            ? Text(widget.topic ?? _t('Wiki 词条', 'Wiki Page'), style: HmType.section)
            : AnimatedOpacity(
                opacity: _showAppBarTitle ? 1 : 0,
                duration: const Duration(milliseconds: 160),
                child: Text(page.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: HmType.cardTitle),
              ),
        actions: [
          if (page != null) ...[
            Center(
              child: HmGlassIconButton(
                key: const ValueKey('wiki_recompile_button'),
                icon: _updating
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(Icons.auto_awesome_rounded, size: 17, color: HmColors.text),
                label: _t('更新编译', 'Recompile'),
                onPressed: _updating ? null : _recompile,
              ),
            ),
            const SizedBox(width: 4),
            Center(
              child: PopupMenuButton<String>(
                tooltip: _t('更多', 'More'),
                onSelected: (value) {
                  if (value == 'revisions') _showRevisions(page);
                  if (value == 'delete') _deleteCurrent();
                },
                itemBuilder: (context) => [
                  PopupMenuItem<String>(
                    value: 'revisions',
                    child: Row(
                      children: [
                        Icon(Icons.history_rounded, size: 18, color: HmColors.text),
                        const SizedBox(width: 8),
                        Text(_t('历史版本', 'Revision history')),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'delete',
                    child: Row(
                      children: [
                        const Icon(Icons.delete_outline_rounded, size: 18, color: HmColors.danger),
                        const SizedBox(width: 8),
                        Text(_t('删除词条', 'Delete page'), style: const TextStyle(color: HmColors.danger)),
                      ],
                    ),
                  ),
                ],
                child: HmGlassIconButton(
                  icon: Icon(Icons.more_horiz_rounded, size: 18, color: HmColors.text),
                  label: _t('更多', 'More'),
                  onPressed: null,
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],
        ],
      ),
      body: HmBackground(
        child: _loading
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: OmiSpacing.sm),
                    Text(_t('正在结合关联录音编译词条…', 'Compiling Wiki page from recordings…'), style: HmType.secondary),
                  ],
                ),
              )
            : _error != null || page == null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error ?? _t('未找到词条', 'Page not found'), style: HmType.secondary),
                        const SizedBox(height: OmiSpacing.sm),
                        OmiButton.secondary(label: _t('重试', 'Retry'), onPressed: _loadOrCompile),
                      ],
                    ),
                  )
                : ListView(
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.sm, OmiSpacing.md, OmiSpacing.xl),
                    children: [
                      HmCard(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                _WikiTypeBadge(pageType: page.pageType),
                                const SizedBox(width: OmiSpacing.xs),
                                GestureDetector(
                                  key: const ValueKey('wiki_revisions_chip'),
                                  onTap: () => _showRevisions(page),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: HmColors.chipBg,
                                      borderRadius: OmiRadius.pillAll,
                                    ),
                                    child: Text(
                                      'v${page.version}',
                                      style: HmType.caption.copyWith(
                                        fontSize: 10.5,
                                        color: HmColors.chipText,
                                        fontWeight: FontWeight.w500,
                                        fontFeatures: HmType.recordingDigits,
                                      ),
                                    ),
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  _t('${page.sourceCount} 条来源录音', '${page.sourceCount} recordings'),
                                  style: HmType.caption,
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(page.title, style: HmType.pageTitle.copyWith(fontSize: 19, height: 1.32)),
                            if (page.summary.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              _WikiCitedText(
                                page.summary,
                                page: page,
                                style: HmType.secondary.copyWith(fontSize: 14, color: HmColors.text, height: 1.55),
                              ),
                            ],
                            _WikiGraphLinks(
                              nodeIds: page.linkedNodeIds,
                              nodeLabels: widget.graphNodeLabels,
                              excludeTitle: page.title,
                              onOpen: widget.onOpenGraphNode == null
                                  ? null
                                  : (nodeId) {
                                      Navigator.of(context).pop();
                                      widget.onOpenGraphNode!(nodeId);
                                    },
                            ),
                          ],
                        ),
                      ),
                      if (page.methodologyPoints.isNotEmpty)
                        HmCard(
                          color: HmColors.primarySoft.withValues(alpha: 0.45),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(Icons.lightbulb_outline_rounded, size: 16, color: HmColors.methodologyInk),
                                  const SizedBox(width: OmiSpacing.xxs),
                                  Text(
                                    page.pageType == 'methodology'
                                        ? _t('核心行动清单', 'Action Checklist')
                                        : _t('沉淀原则', 'Distilled Principles'),
                                    style: HmType.cardTitle,
                                  ),
                                ],
                              ),
                              const SizedBox(height: OmiSpacing.xs),
                              ..._buildCollapsibleBulletItems(
                                page,
                                page.methodologyPoints,
                                _principlesExpanded,
                                () => setState(() => _principlesExpanded = !_principlesExpanded),
                              ),
                            ],
                          ),
                        ),
                      if (page.keyFacts.isNotEmpty)
                        HmCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_t('关键数据与事实', 'Key Facts & Metrics'), style: HmType.cardTitle),
                              const SizedBox(height: OmiSpacing.xs),
                              ..._buildCollapsibleBulletItems(
                                page,
                                page.keyFacts,
                                _factsExpanded,
                                () => setState(() => _factsExpanded = !_factsExpanded),
                              ),
                            ],
                          ),
                        ),
                      if (page.contentMd.trim().isNotEmpty)
                        HmCard(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                          child: MarkdownBody(
                            key: ValueKey((page.id, page.version)),
                            data: page.contentMd,
                            selectable: true,
                            inlineSyntaxes: [
                              _WikiRefSyntax(page, Localizations.localeOf(context).languageCode == 'zh'),
                            ],
                            onTapLink: (text, href, _) async {
                              const prefix = 'wiki-ref:';
                              if (_openingRef || href == null || !href.startsWith(prefix)) return;
                              final number = int.tryParse(href.substring(prefix.length));
                              if (number != null &&
                                  number > 0 &&
                                  text ==
                                      _referenceLabel(
                                          page, number, Localizations.localeOf(context).languageCode == 'zh')) {
                                _openingRef = true;
                                try {
                                  await _openWikiRef(context, page, number);
                                } finally {
                                  _openingRef = false;
                                }
                              }
                            },
                            styleSheet: MarkdownStyleSheet(
                              a: const TextStyle(fontSize: 12, color: HmColors.textTertiary, fontWeight: FontWeight.w500),
                              h2: HmType.cardTitle.copyWith(fontSize: 16, fontWeight: FontWeight.w700, height: 1.45),
                              h2Padding: const EdgeInsets.only(top: 14, bottom: 4),
                              h3: HmType.body.copyWith(fontSize: 14.5, fontWeight: FontWeight.w600, height: 1.45),
                              h3Padding: const EdgeInsets.only(top: 10, bottom: 2),
                              p: HmType.body.copyWith(fontSize: 14.5, height: 1.6),
                              pPadding: const EdgeInsets.only(bottom: 6),
                              listIndent: 16,
                              listBullet: HmType.body.copyWith(
                                fontSize: 14.5,
                                color: HmColors.methodologyInk,
                                height: 1.6,
                              ),
                              listBulletPadding: const EdgeInsets.only(right: 6),
                            ),
                          ),
                        ),
                      if (page.citations.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: OmiSpacing.xs),
                          child: Row(
                            children: [
                              Text(
                                '${_t('原声溯源', 'Audio Citations')} (${page.citations.length})',
                                style: HmType.caption,
                              ),
                              const Spacer(),
                              if (page.citations.length > 2)
                                GestureDetector(
                                  onTap: () => setState(() => _citationsExpanded = !_citationsExpanded),
                                  child: Text(
                                    _citationsExpanded
                                        ? _t('仅看前 2 条 ▲', 'Show top 2 ▲')
                                        : _t('展开全部 ▼', 'Show all ▼'),
                                    style: HmType.caption.copyWith(
                                      color: HmColors.accent,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        for (final source in (_citationsExpanded ? page.citations : page.citations.take(2)))
                          RecordingGraphSourceCard(
                            key: ValueKey((source.conversationId, page.version)),
                            source: source,
                            references: page.referencesFor(source.conversationId),
                            collapseTranscripts: true,
                          ),
                        if (page.citations.length > 2 && !_citationsExpanded)
                          Padding(
                            padding: const EdgeInsets.only(bottom: OmiSpacing.sm),
                            child: Center(
                              child: GestureDetector(
                                onTap: () => setState(() => _citationsExpanded = true),
                                child: Text(
                                  _t(
                                    '展开其余 ${page.citations.length - 2} 条原声 ▼',
                                    'Show ${page.citations.length - 2} more sources ▼',
                                  ),
                                  style: HmType.caption.copyWith(
                                    color: HmColors.accent,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
      ),
    );
  }
}

class _PinnedFilterHeader extends SliverPersistentHeaderDelegate {
  const _PinnedFilterHeader({required this.extent, required this.child});

  final double extent;
  final Widget child;

  @override
  double get minExtent => extent;

  @override
  double get maxExtent => extent;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return ColoredBox(
      color: overlapsContent ? HmColors.navGlass : Colors.transparent,
      child: Align(alignment: Alignment.centerLeft, child: child),
    );
  }

  @override
  bool shouldRebuild(covariant _PinnedFilterHeader oldDelegate) =>
      extent != oldDelegate.extent || child != oldDelegate.child;
}
