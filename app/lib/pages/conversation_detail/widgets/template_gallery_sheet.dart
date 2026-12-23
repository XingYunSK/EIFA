import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:provider/provider.dart';

import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/app.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/pages/conversation_detail/conversation_detail_provider.dart';
import 'package:omi/pages/conversation_detail/widgets/conversation_markdown_widget.dart';
import 'package:omi/pages/conversation_detail/widgets/summarized_apps_sheet.dart';
import 'package:omi/pages/conversation_detail/widgets/summary_generation.dart';
import 'package:omi/pages/conversation_detail/widgets/summary_template_catalog.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/platform/platform_manager.dart';
import 'package:omi/widgets/extensions/string.dart';

/// Opens the Plaud-inspired template gallery sheet for iOS summary templates.
Future<void> showTemplateGallerySheet(
  BuildContext context, {
  List<ServerConversation> es100Chapters = const [],
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => ChangeNotifierProvider<ConversationDetailProvider>.value(
      value: context.read<ConversationDetailProvider>(),
      child: TemplateGallerySheet(es100Chapters: es100Chapters),
    ),
  );
}

class TemplateGallerySheet extends StatefulWidget {
  const TemplateGallerySheet({
    super.key,
    this.es100Chapters = const [],
  });

  final List<ServerConversation> es100Chapters;

  @override
  State<TemplateGallerySheet> createState() => _TemplateGallerySheetState();
}

class _TemplateGallerySheetState extends State<TemplateGallerySheet> {
  late final ConversationDetailProvider _provider;
  int _activeTab = 1; // 0 = 我的模版, 1 = 探索
  SummaryTemplateGroup? _selectedGroup;
  Set<String> _favorites = <String>{};
  bool _loaded = false;
  late String _selectedScope;

  bool get _hasMultipleChapters => widget.es100Chapters.length > 1;

  @override
  void initState() {
    super.initState();
    _provider = context.read<ConversationDetailProvider>();
    _selectedScope = _hasMultipleChapters ? 'recording' : 'chapter';
    _favorites = getFavoriteSummaryTemplateIds();
    final current = _provider.getSummarySelection();
    PlatformManager.instance.analytics.summarizedAppSheetViewed(
      conversationId: _provider.conversation.id,
      currentSummarizedAppId: current.isApp ? current.appId : null,
    );
    _provider.addListener(_onProviderChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _fetchApps();
    });
  }

  @override
  void dispose() {
    _provider.removeListener(_onProviderChanged);
    super.dispose();
  }

  void _onProviderChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _fetchApps() async {
    try {
      await Future.wait([
        _provider.fetchAndCacheEnabledConversationApps(),
        _provider.fetchAndCacheSuggestedApps(),
      ]);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loaded = true);
    }
  }

  List<App> _mergedApps() {
    final map = <String, App>{};
    for (final app in _provider.cachedEnabledConversationApps) {
      map[app.id] = app;
    }
    for (final app in _provider.cachedSuggestedApps) {
      map.putIfAbsent(app.id, () => app);
    }
    return map.values.toList();
  }

  bool _isEnabled(App app) =>
      _provider.cachedEnabledConversationApps.any((e) => e.id == app.id) || _provider.isSuggestedAppAvailable(app.id);

  Future<void> _openPreview(App app) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ChangeNotifierProvider<ConversationDetailProvider>.value(
        value: _provider,
        child: TemplatePreviewSheet(
          app: app,
          isEnabled: _isEnabled(app),
          isFavorite: _favorites.contains(app.id),
          es100Chapters: widget.es100Chapters,
          initialScope: _selectedScope,
          onScopeChanged: (scope) {
            if (mounted) setState(() => _selectedScope = scope);
          },
          onFavoriteChanged: (fav) {
            if (!mounted) return;
            setState(() {
              if (fav) {
                _favorites.add(app.id);
              } else {
                _favorites.remove(app.id);
              }
            });
          },
          onApplied: () {
            if (mounted) Navigator.of(context).pop();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final dark = HmColors.isDark;
    final sheetBg = dark ? const Color(0xFF101218) : const Color(0xFFF6F7FB);
    final allApps = _mergedApps();
    final isLoading = !_loaded && allApps.isEmpty;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.90;

    return Container(
      height: maxHeight,
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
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
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 14, 6),
              child: Row(
                children: [
                  IconButton(
                    tooltip: zh ? '关闭' : 'Close',
                    icon: Icon(Icons.chevron_left_rounded, size: 26, color: HmColors.text),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  _TabLabel(
                    key: const Key('template_gallery_tab_mine'),
                    label: zh ? '我的模版' : 'My Space',
                    selected: _activeTab == 0,
                    onTap: () => setState(() => _activeTab = 0),
                  ),
                  const SizedBox(width: 18),
                  _TabLabel(
                    key: const Key('template_gallery_tab_explore'),
                    label: zh ? '探索' : 'Explore',
                    selected: _activeTab == 1,
                    onTap: () => setState(() => _activeTab = 1),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    key: const Key('template_gallery_create'),
                    onPressed: () => openCreateSummaryTemplate(context),
                    icon: const Icon(Icons.edit_outlined, size: 14),
                    label: Text(zh ? '创建' : 'Create', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                    style: FilledButton.styleFrom(
                      backgroundColor: dark ? Colors.white : const Color(0xFF14161D),
                      foregroundColor: dark ? const Color(0xFF14161D) : Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      minimumSize: const Size(0, 32),
                      shape: const StadiumBorder(),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ],
              ),
            ),
            if (_hasMultipleChapters)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                child: _ScopeToggleBar(
                  key: const Key('template_gallery_scope_toggle'),
                  chapterCount: widget.es100Chapters.length,
                  selectedScope: _selectedScope,
                  onChanged: (scope) => setState(() => _selectedScope = scope),
                ),
              ),
            Expanded(
              child: isLoading
                  ? const Center(child: OmiSpinner())
                  : _activeTab == 1
                      ? _buildExploreTab(context, allApps, zh: zh, dark: dark)
                      : _buildMySpaceTab(context, allApps, zh: zh, dark: dark),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExploreTab(BuildContext context, List<App> allApps, {required bool zh, required bool dark}) {
    final suggestedIds = _provider.cachedSuggestedApps.map((e) => e.id).toSet();
    final featured = allApps
        .where((app) => summaryTemplateMetaFor(app).popular || suggestedIds.contains(app.id))
        .toList();

    final grouped = <SummaryTemplateGroup, List<App>>{};
    for (final app in allApps) {
      final meta = summaryTemplateMetaFor(app);
      if (_selectedGroup != null && meta.group != _selectedGroup) continue;
      (grouped[meta.group] ??= <App>[]).add(app);
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        if (_selectedGroup == null && featured.isNotEmpty) ...[
          Text(
            zh ? '精选推荐' : 'Featured',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: HmColors.text),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 136,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: featured.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                final app = featured[index];
                return SizedBox(
                  width: 212,
                  child: _TemplateCard(
                    app: app,
                    zh: zh,
                    dark: dark,
                    badge: zh ? '推荐' : 'Top',
                    isFavorite: _favorites.contains(app.id),
                    onTap: () => _openPreview(app),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 18),
        ],
        Text(
          zh ? '分类' : 'Categories',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: HmColors.text),
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _CategoryChip(
                key: const Key('template_group_all'),
                label: zh ? '全部' : 'All',
                icon: Icons.apps_rounded,
                color: HmColors.accent,
                selected: _selectedGroup == null,
                dark: dark,
                onTap: () => setState(() => _selectedGroup = null),
              ),
              const SizedBox(width: 8),
              for (final group in SummaryTemplateGroup.values) ...[
                _CategoryChip(
                  key: Key('template_group_${group.name}'),
                  label: group.label(zh: zh),
                  icon: group.icon,
                  color: group.color,
                  selected: _selectedGroup == group,
                  dark: dark,
                  onTap: () => setState(() => _selectedGroup = _selectedGroup == group ? null : group),
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        for (final group in SummaryTemplateGroup.values)
          if (grouped[group] case final items? when items.isNotEmpty) ...[
            Row(
              children: [
                Text(
                  group.label(zh: zh),
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: HmColors.text),
                ),
                const SizedBox(width: 6),
                Text(
                  '${items.length}',
                  style: const TextStyle(fontSize: 12.5, color: HmColors.textTertiary),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _TemplateTwoColumnGrid(
              apps: items,
              zh: zh,
              dark: dark,
              favorites: _favorites,
              onTap: _openPreview,
            ),
            const SizedBox(height: 18),
          ],
        Center(
          child: TextButton.icon(
            onPressed: () => openSummaryTemplateCatalog(context),
            icon: Icon(Icons.grid_view_rounded, size: 16, color: HmColors.recordingLink),
            label: Text(
              context.l10n.summaryBrowseTemplates,
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: HmColors.recordingLink),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMySpaceTab(BuildContext context, List<App> allApps, {required bool zh, required bool dark}) {
    final uid = SharedPreferencesUtil().uid;
    final defaultId = _provider.defaultSummaryTemplateAppId ?? _provider.preferredSummarizationAppId;
    final lastUsedId = _provider.getLastUsedSummarizationAppId();

    final defaultApps = allApps.where((a) => defaultId != null && defaultId.isNotEmpty && a.id == defaultId).toList();
    final favoriteApps = allApps.where((a) => _favorites.contains(a.id)).toList();
    final recentApps = allApps.where((a) => lastUsedId != null && a.id == lastUsedId).toList();
    final createdApps = allApps.where((a) => uid.isNotEmpty && a.isOwner(uid)).toList();

    final isEmpty = defaultApps.isEmpty && favoriteApps.isEmpty && recentApps.isEmpty && createdApps.isEmpty;

    if (isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.bookmarks_outlined, size: 38, color: HmColors.textTertiary),
              const SizedBox(height: 12),
              Text(
                zh ? '还没有收藏或自建的模版' : 'No saved templates yet',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: HmColors.text),
              ),
              const SizedBox(height: 6),
              Text(
                zh ? '去「探索」页点开任意模版预览并收藏，或点击右上角「创建」专属模版。' : 'Browse Explore to star a template or tap Create to make your own.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, height: 1.45, color: HmColors.textSecondary),
              ),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
      children: [
        if (defaultApps.isNotEmpty) ...[
          _SectionHeading(zh ? '默认模版' : 'Default'),
          _TemplateTwoColumnGrid(apps: defaultApps, zh: zh, dark: dark, favorites: _favorites, onTap: _openPreview),
          const SizedBox(height: 16),
        ],
        if (favoriteApps.isNotEmpty) ...[
          _SectionHeading(zh ? '已收藏' : 'Favorites'),
          _TemplateTwoColumnGrid(apps: favoriteApps, zh: zh, dark: dark, favorites: _favorites, onTap: _openPreview),
          const SizedBox(height: 16),
        ],
        if (recentApps.isNotEmpty) ...[
          _SectionHeading(zh ? '最近使用' : 'Recently Used'),
          _TemplateTwoColumnGrid(apps: recentApps, zh: zh, dark: dark, favorites: _favorites, onTap: _openPreview),
          const SizedBox(height: 16),
        ],
        if (createdApps.isNotEmpty) ...[
          _SectionHeading(zh ? '我创建的' : 'Created by Me'),
          _TemplateTwoColumnGrid(apps: createdApps, zh: zh, dark: dark, favorites: _favorites, onTap: _openPreview),
        ],
      ],
    );
  }
}

class TemplatePreviewSheet extends StatefulWidget {
  const TemplatePreviewSheet({
    super.key,
    required this.app,
    required this.isEnabled,
    required this.isFavorite,
    this.es100Chapters = const [],
    required this.initialScope,
    this.onScopeChanged,
    this.onFavoriteChanged,
    this.onApplied,
  });

  final App app;
  final bool isEnabled;
  final bool isFavorite;
  final List<ServerConversation> es100Chapters;
  final String initialScope;
  final ValueChanged<String>? onScopeChanged;
  final ValueChanged<bool>? onFavoriteChanged;
  final VoidCallback? onApplied;

  @override
  State<TemplatePreviewSheet> createState() => _TemplatePreviewSheetState();
}

class _TemplatePreviewSheetState extends State<TemplatePreviewSheet> {
  late bool _favorite;
  late bool _setAsDefault;
  late String _selectedScope;
  bool _applying = false;

  bool get _hasMultipleChapters => widget.es100Chapters.length > 1;

  @override
  void initState() {
    super.initState();
    _favorite = widget.isFavorite;
    _selectedScope = widget.initialScope;
    final provider = context.read<ConversationDetailProvider>();
    _setAsDefault = provider.defaultSummaryTemplateAppId == widget.app.id;
  }

  Future<void> _toggleFavorite() async {
    final added = await toggleFavoriteSummaryTemplateId(widget.app.id);
    if (!mounted) return;
    setState(() => _favorite = added);
    widget.onFavoriteChanged?.call(added);
  }

  Future<void> _apply() async {
    if (_applying) return;
    final provider = context.read<ConversationDetailProvider>();
    if (provider.loadingReprocessConversation) return;
    setState(() => _applying = true);
    if (!widget.isEnabled) {
      bool installed;
      try {
        installed = await provider.enableApp(widget.app);
      } catch (_) {
        installed = false;
      }
      if (!mounted) return;
      if (!installed) {
        setState(() => _applying = false);
        OmiFeedback.error(context, context.l10n.failedToInstallApp(widget.app.name.decodeString));
        return;
      }
    }
    final previous = provider.getSummarySelection();
    PlatformManager.instance.analytics.summarizedAppSelected(
      conversationId: provider.conversation.id,
      selectedAppId: widget.app.id,
      previousAppId: previous.isApp ? previous.appId : null,
    );
    if (_setAsDefault) {
      unawaited(provider.setDefaultSummaryTemplateAppId(widget.app.id));
    }
    final scopeToSend = _hasMultipleChapters ? _selectedScope : null;
    if (mounted) Navigator.of(context).pop();
    widget.onApplied?.call();
    await startSummary(provider, widget.app.id, scope: scopeToSend);
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final dark = HmColors.isDark;
    final meta = summaryTemplateMetaFor(widget.app);
    final sheetBg = dark ? const Color(0xFF14161D) : Colors.white;
    final previewCardBg = dark ? const Color(0xFF1C1F28) : const Color(0xFFF6F7FB);
    final author = widget.app.author.trim().isNotEmpty ? widget.app.author.trim() : 'Hollamuse';
    final maxHeight = MediaQuery.sizeOf(context).height * 0.88;

    return Container(
      height: maxHeight,
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
              child: Row(
                children: [
                  IconButton(
                    tooltip: zh ? '关闭' : 'Close',
                    icon: Icon(Icons.close_rounded, size: 22, color: HmColors.text),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const Spacer(),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(meta.icon, size: 26, color: meta.color),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              widget.app.name.decodeString,
                              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: HmColors.text),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Center(
                      child: Text(
                        '${meta.group.label(zh: zh)} · $author',
                        style: const TextStyle(fontSize: 12.5, color: HmColors.textTertiary),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Divider(height: 1, thickness: 0.5, color: HmColors.divider),
                    const SizedBox(height: 16),
                    Text(
                      zh ? '说明' : 'Description',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: HmColors.text),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      meta.longDescription(zh: zh),
                      style: TextStyle(fontSize: 14, height: 1.55, color: HmColors.textSecondary),
                    ),
                    if (_hasMultipleChapters) ...[
                      const SizedBox(height: 16),
                      _ScopeToggleBar(
                        chapterCount: widget.es100Chapters.length,
                        selectedScope: _selectedScope,
                        onChanged: (scope) {
                          setState(() => _selectedScope = scope);
                          widget.onScopeChanged?.call(scope);
                        },
                      ),
                    ],
                    const SizedBox(height: 16),
                    Text(
                      zh ? '输出结构预览' : 'Output Preview',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: HmColors.text),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: previewCardBg,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: dark ? HmColors.cardBorder : const Color(0x0D0B0C0F)),
                      ),
                      child: MarkdownBody(
                        data: normalizeMarkdownForCjk(meta.previewMarkdown(zh: zh)),
                        styleSheet: MarkdownStyleSheet(
                          p: TextStyle(fontSize: 13.5, height: 1.5, color: HmColors.textSecondary),
                          h2: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: HmColors.text),
                          h3: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: HmColors.text),
                          listBullet: TextStyle(fontSize: 13.5, color: HmColors.textSecondary),
                          strong: TextStyle(fontWeight: FontWeight.w700, color: HmColors.text),
                          blockquote: const TextStyle(fontSize: 12.5, height: 1.45, color: HmColors.textTertiary),
                          blockquoteDecoration: BoxDecoration(
                            border: Border(left: BorderSide(color: HmColors.divider, width: 3)),
                          ),
                          blockquotePadding: const EdgeInsets.only(left: 10, top: 2, bottom: 2),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(
                color: sheetBg,
                border: Border(top: BorderSide(color: HmColors.divider, width: 0.5)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GestureDetector(
                    key: const Key('template_preview_set_default'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _setAsDefault = !_setAsDefault),
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: [
                          Icon(
                            _setAsDefault ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                            size: 20,
                            color: _setAsDefault ? HmColors.accent : HmColors.textTertiary,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            zh ? '设为下次默认使用' : 'Use as default for new conversations',
                            style: TextStyle(fontSize: 13, color: HmColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      SizedBox(
                        width: 46,
                        height: 46,
                        child: OutlinedButton(
                          key: const Key('template_preview_favorite'),
                          onPressed: _toggleFavorite,
                          style: OutlinedButton.styleFrom(
                            padding: EdgeInsets.zero,
                            side: BorderSide(color: HmColors.divider),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          child: Icon(
                            _favorite ? Icons.star_rounded : Icons.star_outline_rounded,
                            color: _favorite ? HmColors.recordingPeak : HmColors.textSecondary,
                            size: 22,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SizedBox(
                          height: 46,
                          child: FilledButton(
                            key: const Key('template_preview_apply'),
                            onPressed: _applying ? null : _apply,
                            style: FilledButton.styleFrom(
                              backgroundColor: dark ? Colors.white : const Color(0xFF14161D),
                              foregroundColor: dark ? const Color(0xFF14161D) : Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            ),
                            child: _applying
                                ? const OmiSpinner(size: OmiSpinnerSize.small)
                                : Text(
                                    zh ? '立即生成总结' : 'Summarize with this template',
                                    style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TabLabel extends StatelessWidget {
  const _TabLabel({super.key, required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? HmColors.text : HmColors.textTertiary,
          ),
        ),
      ),
    );
  }
}

class _ScopeToggleBar extends StatelessWidget {
  const _ScopeToggleBar({
    super.key,
    required this.chapterCount,
    required this.selectedScope,
    required this.onChanged,
  });

  final int chapterCount;
  final String selectedScope;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final dark = HmColors.isDark;
    final options = [
      ('recording', zh ? '整场合并（共 $chapterCount 节）' : 'Whole recording ($chapterCount)'),
      ('chapter', zh ? '仅当前章节' : 'This chapter'),
    ];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF1E212B) : const Color(0xFFE9EDF5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          for (final (value, label) in options)
            Expanded(
              child: GestureDetector(
                key: Key('template_scope_$value'),
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(value),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selectedScope == value
                        ? (dark ? HmColors.card : Colors.white)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                    boxShadow: selectedScope == value && !dark ? HmColors.cardShadow : null,
                  ),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: selectedScope == value ? FontWeight.w600 : FontWeight.w500,
                      color: selectedScope == value ? HmColors.text : HmColors.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    super.key,
    required this.label,
    required this.icon,
    required this.color,
    required this.selected,
    required this.dark,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final bool selected;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? (dark ? Colors.white : const Color(0xFF14161D))
        : (dark ? HmColors.card : Colors.white);
    final fg = selected
        ? (dark ? const Color(0xFF14161D) : Colors.white)
        : HmColors.text;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? Colors.transparent : (dark ? HmColors.cardBorder : const Color(0x0D0B0C0F)),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: selected ? fg : color),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: fg)),
          ],
        ),
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        title,
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: HmColors.text),
      ),
    );
  }
}

class _TemplateTwoColumnGrid extends StatelessWidget {
  const _TemplateTwoColumnGrid({
    required this.apps,
    required this.zh,
    required this.dark,
    required this.favorites,
    required this.onTap,
  });

  final List<App> apps;
  final bool zh;
  final bool dark;
  final Set<String> favorites;
  final ValueChanged<App> onTap;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < apps.length; i += 2) {
      if (rows.isNotEmpty) rows.add(const SizedBox(height: 10));
      final first = apps[i];
      final second = i + 1 < apps.length ? apps[i + 1] : null;
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _TemplateCard(
                  app: first,
                  zh: zh,
                  dark: dark,
                  isFavorite: favorites.contains(first.id),
                  onTap: () => onTap(first),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: second != null
                    ? _TemplateCard(
                        app: second,
                        zh: zh,
                        dark: dark,
                        isFavorite: favorites.contains(second.id),
                        onTap: () => onTap(second),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      );
    }
    return Column(children: rows);
  }
}

class _TemplateCard extends StatelessWidget {
  const _TemplateCard({
    required this.app,
    required this.zh,
    required this.dark,
    this.badge,
    required this.isFavorite,
    required this.onTap,
  });

  final App app;
  final bool zh;
  final bool dark;
  final String? badge;
  final bool isFavorite;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final meta = summaryTemplateMetaFor(app);
    final author = app.author.trim().isNotEmpty ? app.author.trim() : 'Hollamuse';
    return GestureDetector(
      key: Key('template_card_${app.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: dark ? HmColors.card : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: dark ? HmColors.cardBorder : const Color(0x0D0B0C0F)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(meta.icon, size: 22, color: meta.color),
                const Spacer(),
                if (badge != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: meta.color.withValues(alpha: dark ? 0.22 : 0.12),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      badge!,
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: meta.color),
                    ),
                  )
                else if (isFavorite)
                  Icon(Icons.star_rounded, size: 15, color: HmColors.recordingPeak),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              app.name.decodeString,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: HmColors.text),
            ),
            const SizedBox(height: 4),
            Text(
              app.description.decodeString,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, height: 1.4, color: HmColors.textSecondary),
            ),
            const Spacer(),
            const SizedBox(height: 8),
            Text(
              author,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10.5, color: HmColors.textTertiary),
            ),
          ],
        ),
      ),
    );
  }
}
