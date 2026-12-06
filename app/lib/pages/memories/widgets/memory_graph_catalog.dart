import 'package:flutter/material.dart';
import 'package:omi/pages/memories/widgets/memory_graph_sources.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/other/temp.dart';

/// Memories without supported relationships are readable source records,
/// never fabricated entity nodes or edges in the Mind Map.
class MemoryGraphCatalog extends StatelessWidget {
  const MemoryGraphCatalog({super.key, required this.records, this.compact = false, this.loadMore});

  final List<dynamic> records;
  final bool compact;
  final Widget? loadMore;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        key: const ValueKey('mind_map_memory_catalog'),
        padding: const EdgeInsets.all(OmiSpacing.md),
        children: [
          Text(context.l10n.memories, style: OmiType.title3),
          const SizedBox(height: OmiSpacing.sm),
          for (final record in (compact ? records.take(1) : records).whereType<Map>())
            Builder(builder: (context) {
              final label = record['label'] as String? ?? '';
              final ids = graphMemoryIds(record);
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  label,
                  maxLines: compact ? 2 : null,
                  overflow: compact ? TextOverflow.ellipsis : null,
                  style: OmiType.body.copyWith(color: OmiColors.textSecondary),
                ),
                trailing: compact || ids.isEmpty ? null : const Icon(Icons.chevron_right_rounded),
                onTap: compact || ids.isEmpty
                    ? null
                    : () => routeToPage(context, MemoryGraphSources(title: label, ids: ids)),
              );
            }),
          if (!compact && loadMore != null) loadMore!,
        ],
      ),
    );
  }
}

typedef MemoryGraphTopic = ({String id, String label, String category, List<String> ids});

class MemoryGraphTopics extends StatefulWidget {
  const MemoryGraphTopics({super.key, required this.topics});

  final List<MemoryGraphTopic> topics;

  @override
  State<MemoryGraphTopics> createState() => _MemoryGraphTopicsState();
}

class _MemoryGraphTopicsState extends State<MemoryGraphTopics> {
  String? _category;
  String? _expandedId;

  bool get _zh => Localizations.localeOf(context).languageCode == 'zh';

  String _categoryName(String category) => switch (category) {
        'person' => _zh ? '人物' : 'People',
        'place' => _zh ? '地点' : 'Places',
        'organization' => _zh ? '组织' : 'Organizations',
        'thing' => _zh ? '事物' : 'Things',
        'concept' => _zh ? '主题' : 'Topics',
        'memory' => context.l10n.memories,
        _ => category,
      };

  @override
  Widget build(BuildContext context) {
    if (widget.topics.isEmpty) return const SliverToBoxAdapter();
    final categories = {for (final topic in widget.topics) topic.category};
    final selected = categories.contains(_category) ? _category : null;
    final topics = [
      for (final topic in widget.topics)
        if (selected == null || topic.category == selected) topic,
    ];
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md),
      sliver: SliverList.builder(
        itemCount: topics.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: OmiSpacing.xs),
              child: Row(
                spacing: OmiSpacing.sm,
                children: [
                  Flexible(
                    child: Semantics(
                      header: true,
                      child:
                          Text(_zh ? '主题沉淀' : 'Saved topics', style: HmType.unit.copyWith(fontWeight: FontWeight.w600)),
                    ),
                  ),
                  Expanded(
                    flex: 3,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        spacing: OmiSpacing.xxs,
                        children: [
                          _filter(context.l10n.all, null, selected),
                          for (final category in categories) _filter(_categoryName(category), category, selected),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          }
          final topic = topics[index - 1];
          final expanded = topic.id == _expandedId;
          return HmCard(
            key: ValueKey(topic.id),
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  button: true,
                  expanded: expanded,
                  child: InkWell(
                    onTap: () => setState(() => _expandedId = expanded ? null : topic.id),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: ExcludeSemantics(
                            child: Image.asset(
                              'assets/images/hollamuse-scene-map.jpg',
                              fit: BoxFit.cover,
                              cacheWidth: 900,
                            ),
                          ),
                        ),
                        DecoratedBox(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.black54, Colors.transparent, Colors.black87],
                            ),
                          ),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 144),
                            child: Padding(
                              padding: const EdgeInsets.all(OmiSpacing.md),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    spacing: OmiSpacing.sm,
                                    children: [
                                      Text(_categoryName(topic.category),
                                          style: HmType.caption.copyWith(color: HmColors.mint)),
                                      Text(
                                        _zh ? '${topic.ids.length} 条记忆' : '${topic.ids.length} memories',
                                        style: HmType.caption.copyWith(color: Colors.white),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 50),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          topic.label,
                                          style: HmType.cardTitle.copyWith(color: Colors.white),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      Icon(expanded ? Icons.expand_less : Icons.expand_more, color: Colors.white),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (expanded)
                  Padding(
                    padding: const EdgeInsets.all(OmiSpacing.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final id in topic.ids.take(2)) MemoryGraphSourceCard(key: ValueKey(id), id: id),
                        if (topic.ids.length > 2)
                          TextButton(
                            onPressed: () =>
                                routeToPage(context, MemoryGraphSources(title: topic.label, ids: topic.ids)),
                            child: Text(_zh ? '查看全部关联记忆' : 'See all linked memories'),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _filter(String label, String? value, String? selected) => OmiFilterChip(
        label: label,
        selected: value == selected,
        onSelected: () => setState(() {
          _category = value;
          _expandedId = null;
        }),
        selectedFill: HmColors.primaryFill,
        selectedInk: HmColors.primaryInk,
        idleFill: HmColors.page,
        idleInk: HmColors.textSecondary,
        borderRadius: OmiRadius.smAll,
      );
}
