import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:omi/pages/conversation_detail/widgets/conversation_markdown_widget.dart';
import 'package:omi/ui/hm/hm_style.dart';

const List<Color> _kBranchPalette = [
  Color(0xFFE6A984),
  Color(0xFF9AC99E),
  Color(0xFF8FBCE6),
  Color(0xFFB9A6E2),
  Color(0xFFE19DB5),
  Color(0xFF89C8C0),
];

const Color _kRootBranchColor = Color(0xFFD9AE91);

/// A single node in a parsed summary mind map tree.
class MindMapNode {
  const MindMapNode({
    required this.id,
    required this.label,
    this.children = const [],
  });

  final String id;
  final String label;
  final List<MindMapNode> children;

  int get totalDescendants {
    var total = children.length;
    for (final child in children) {
      total += child.totalDescendants;
    }
    return total;
  }
}

class _MutableMindMapNode {
  _MutableMindMapNode(this.id, this.label);

  final String id;
  final String label;
  final List<_MutableMindMapNode> children = [];

  MindMapNode freeze() => MindMapNode(
        id: id,
        label: label,
        children: children.map((c) => c.freeze()).toList(growable: false),
      );
}

String _cleanNodeText(String raw, {int maxChars = 34}) {
  var text = raw.trim();
  // Drop markdown checkboxes, list prefixes, headings, quotes, inline code, bold/italic.
  text = text.replaceFirst(RegExp(r'^#{1,6}\s+'), '');
  text = text.replaceFirst(RegExp(r'^>\s*'), '');
  text = text.replaceFirst(RegExp(r'^[-*+]\s+\[[ xX]\]\s+'), '');
  text = text.replaceFirst(RegExp(r'^[-*+]\s+'), '');
  text = text.replaceFirst(RegExp(r'^\d+[.)]\s+'), '');
  text = text.replaceAll('**', '');
  text = text.replaceAll('__', '');
  text = text.replaceAll('`', '');
  text = text.replaceAll(RegExp(r'\[([^\]]+)\]\([^)]+\)'), r'$1');
  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  // Trim trailing colon if it was just a label header.
  text = text.replaceFirst(RegExp(r'[：:]$'), '').trim();
  if (text.characters.length > maxChars) {
    return '${text.characters.take(maxChars - 1).toString().trimRight()}…';
  }
  return text;
}

/// Parses Markdown summary content into a hierarchical [MindMapNode] tree.
MindMapNode parseSummaryMindMap({
  required String title,
  required String markdown,
  int maxChildrenPerBranch = 8,
}) {
  final cleanedMarkdown = normalizeMarkdownForCjk(markdown);
  final lines = cleanedMarkdown.split('\n');
  final rootTitle = _cleanNodeText(title.isEmpty ? '总结' : title, maxChars: 28);
  var nextId = 0;
  String genId() => 'mm_${nextId++}';

  final root = _MutableMindMapNode('root', rootTitle);
  _MutableMindMapNode? activeH2;
  _MutableMindMapNode? activeH3;
  final listStack = <(int indent, _MutableMindMapNode node)>[];
  final bodyBuffer = <String>[];

  void flushParagraphSentences() {
    if (bodyBuffer.isEmpty) return;
    final target = activeH3 ?? activeH2;
    if (target != null && target.children.isEmpty) {
      final joined = bodyBuffer.join(' ').trim();
      final parts = joined
          .split(RegExp(r'[。！？；;!?]\s*'))
          .map((s) => _cleanNodeText(s, maxChars: 34))
          .where((s) => s.length >= 4)
          .take(2)
          .toList();
      for (final sentence in parts) {
        if (target.children.length < maxChildrenPerBranch) {
          target.children.add(_MutableMindMapNode(genId(), sentence));
        }
      }
    }
    bodyBuffer.clear();
  }

  for (final rawLine in lines) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty) {
      flushParagraphSentences();
      continue;
    }
    if (trimmed.startsWith('>')) {
      // Skip metadata blockquote rows.
      continue;
    }
    if (trimmed.startsWith('```')) {
      continue;
    }

    final headingMatch = RegExp(r'^(#{1,4})\s+(.+)$').firstMatch(trimmed);
    if (headingMatch != null) {
      flushParagraphSentences();
      listStack.clear();
      final level = headingMatch.group(1)!.length;
      final label = _cleanNodeText(headingMatch.group(2)!, maxChars: 32);
      if (label.isEmpty) continue;
      if (level <= 2) {
        final node = _MutableMindMapNode(genId(), label);
        root.children.add(node);
        activeH2 = node;
        activeH3 = null;
      } else {
        final parent = activeH2 ?? root;
        if (parent.children.length < maxChildrenPerBranch) {
          final node = _MutableMindMapNode(genId(), label);
          parent.children.add(node);
          activeH3 = node;
        }
      }
      continue;
    }

    final listMatch = RegExp(r'^([ \t]*)(?:[-*+]|\d+[.)])\s+(.+)$').firstMatch(rawLine);
    if (listMatch != null) {
      flushParagraphSentences();
      final rawIndent = listMatch.group(1)!.replaceAll('\t', '  ').length;
      final label = _cleanNodeText(listMatch.group(2)!, maxChars: 34);
      if (label.isEmpty) continue;

      final baseParent = activeH3 ?? activeH2 ?? root;
      while (listStack.isNotEmpty && listStack.last.$1 >= rawIndent) {
        listStack.removeLast();
      }
      final parent = listStack.isEmpty ? baseParent : listStack.last.$2;
      // Keep tree readable by capping depth at 3 levels below root and child count.
      if (listStack.length <= 2 && parent.children.length < maxChildrenPerBranch) {
        final node = _MutableMindMapNode(genId(), label);
        parent.children.add(node);
        listStack.add((rawIndent, node));
      }
      continue;
    }

    if (activeH2 != null || activeH3 != null) {
      bodyBuffer.add(trimmed);
    }
  }
  flushParagraphSentences();

  return root.freeze();
}

/// Compact horizontal mind-map preview card shown at the end of a summary.
class SummaryMindMapCard extends StatelessWidget {
  const SummaryMindMapCard({
    super.key,
    required this.title,
    required this.markdown,
  });

  final String title;
  final String markdown;

  @override
  Widget build(BuildContext context) {
    final root = parseSummaryMindMap(title: title, markdown: markdown);
    if (root.children.length < 2 && root.totalDescendants < 2) {
      return const SizedBox.shrink();
    }
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final dark = HmColors.isDark;
    final previewRoot = MindMapNode(
      id: root.id,
      label: root.label,
      children: root.children
          .take(5)
          .map((c) => MindMapNode(id: c.id, label: c.label))
          .toList(growable: false),
    );

    void openFullScreen() {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SummaryMindMapFullScreenPage(root: root),
        ),
      );
    }

    return Container(
      key: const Key('summary_mind_map_card'),
      decoration: BoxDecoration(
        color: HmColors.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: dark ? HmColors.cardBorder : const Color(0x0D0B0C0F),
        ),
        boxShadow: HmColors.cardShadowForTheme,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: openFullScreen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      zh ? '思维导图' : 'Mind Map',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: HmColors.text,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      key: const Key('summary_mind_map_expand'),
                      tooltip: zh ? '全屏查看思维导图' : 'Open mind map',
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.open_in_full_rounded, size: 17, color: HmColors.textSecondary),
                      onPressed: openFullScreen,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 176,
                  width: double.infinity,
                  child: FittedBox(
                    fit: BoxFit.contain,
                    alignment: Alignment.center,
                    child: _MindMapTreeWidget(
                      root: previewRoot,
                      collapsedIds: const {},
                      interactive: false,
                      dark: dark,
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
}

/// Fullscreen interactive mind map viewer supporting pan, zoom, and collapse/expand.
class SummaryMindMapFullScreenPage extends StatefulWidget {
  const SummaryMindMapFullScreenPage({super.key, required this.root});

  final MindMapNode root;

  @override
  State<SummaryMindMapFullScreenPage> createState() => _SummaryMindMapFullScreenPageState();
}

class _SummaryMindMapFullScreenPageState extends State<SummaryMindMapFullScreenPage> {
  final TransformationController _transformController = TransformationController();
  final Set<String> _collapsedIds = <String>{};
  bool _allExpanded = true;

  @override
  void dispose() {
    _transformController.dispose();
    super.dispose();
  }

  void _collectBranchIds(MindMapNode node, Set<String> out) {
    if (node.id != widget.root.id && node.children.isNotEmpty) {
      out.add(node.id);
    }
    for (final child in node.children) {
      _collectBranchIds(child, out);
    }
  }

  void _toggleAll() {
    setState(() {
      if (_allExpanded) {
        _collectBranchIds(widget.root, _collapsedIds);
        _allExpanded = false;
      } else {
        _collapsedIds.clear();
        _allExpanded = true;
      }
    });
  }

  void _toggleNode(String id) {
    setState(() {
      if (!_collapsedIds.add(id)) {
        _collapsedIds.remove(id);
      }
      _allExpanded = _collapsedIds.isEmpty;
    });
  }

  void _resetZoom() {
    _transformController.value = Matrix4.identity();
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final dark = HmColors.isDark;

    return Scaffold(
      backgroundColor: dark ? const Color(0xFF0E1016) : const Color(0xFFF7F8FC),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: Icon(Icons.chevron_left_rounded, size: 28, color: HmColors.text),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          zh ? '思维导图' : 'Mind Map',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: HmColors.text),
        ),
        actions: [
          IconButton(
            tooltip: _allExpanded ? (zh ? '全部折叠' : 'Collapse all') : (zh ? '全部展开' : 'Expand all'),
            icon: Icon(
              _allExpanded ? Icons.unfold_less_rounded : Icons.unfold_more_rounded,
              color: HmColors.text,
            ),
            onPressed: _toggleAll,
          ),
          IconButton(
            tooltip: zh ? '重置视图' : 'Reset zoom',
            icon: Icon(Icons.center_focus_strong_rounded, size: 20, color: HmColors.text),
            onPressed: _resetZoom,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: InteractiveViewer(
        transformationController: _transformController,
        constrained: false,
        boundaryMargin: const EdgeInsets.all(160),
        minScale: 0.35,
        maxScale: 2.5,
        child: Padding(
          padding: const EdgeInsets.all(36),
          child: _MindMapTreeWidget(
            root: widget.root,
            collapsedIds: _collapsedIds,
            interactive: true,
            dark: dark,
            onToggleNode: _toggleNode,
          ),
        ),
      ),
    );
  }
}

class _LayoutNode {
  _LayoutNode({
    required this.node,
    required this.depth,
    required this.branchColor,
    required this.width,
    required this.height,
    required this.children,
    required this.collapsed,
  });

  final MindMapNode node;
  final int depth;
  final Color branchColor;
  final double width;
  final double height;
  final List<_LayoutNode> children;
  final bool collapsed;

  double x = 0;
  double y = 0; // vertical center of the node's own baseline box
  double subtreeHeight = 0;
}

class _EdgeSegment {
  const _EdgeSegment({
    required this.start,
    required this.end,
    required this.color,
  });

  final Offset start;
  final Offset end;
  final Color color;
}

class _MindMapTreeWidget extends StatelessWidget {
  const _MindMapTreeWidget({
    required this.root,
    required this.collapsedIds,
    required this.interactive,
    required this.dark,
    this.onToggleNode,
  });

  final MindMapNode root;
  final Set<String> collapsedIds;
  final bool interactive;
  final bool dark;
  final ValueChanged<String>? onToggleNode;

  static const double _hGap = 46;
  static const double _vGap = 14;
  static const double _dotRadius = 3.5;

  Size _measureLabel(String text, {required int depth, required bool showCountPill}) {
    final fontSize = depth == 0 ? 14.5 : (depth == 1 ? 13.5 : 12.5);
    final weight = depth == 0 ? FontWeight.w600 : (depth == 1 ? FontWeight.w500 : FontWeight.w400);
    final maxWidth = depth == 0 ? 200.0 : (depth == 1 ? 220.0 : 250.0);
    final painter = TextPainter(
      text: TextSpan(text: text, style: TextStyle(fontSize: fontSize, fontWeight: weight, height: 1.35)),
      maxLines: 2,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: maxWidth);
    final extra = showCountPill ? 30.0 : 0.0;
    return Size(math.max(64, painter.width + 14 + extra), painter.height + 10);
  }

  _LayoutNode _buildLayoutNode(MindMapNode node, int depth, Color branchColor) {
    final collapsed = depth > 0 && collapsedIds.contains(node.id);
    final showCount = interactive && collapsed && node.children.isNotEmpty;
    final box = _measureLabel(node.label, depth: depth, showCountPill: showCount);
    final children = <_LayoutNode>[];
    if (!collapsed) {
      for (var i = 0; i < node.children.length; i++) {
        final child = node.children[i];
        final childColor = depth == 0 ? _kBranchPalette[i % _kBranchPalette.length] : branchColor;
        children.add(_buildLayoutNode(child, depth + 1, childColor));
      }
    }
    return _LayoutNode(
      node: node,
      depth: depth,
      branchColor: branchColor,
      width: box.width,
      height: box.height,
      children: children,
      collapsed: collapsed,
    );
  }

  double _computeSubtreeHeight(_LayoutNode node) {
    if (node.children.isEmpty) {
      node.subtreeHeight = node.height;
      return node.subtreeHeight;
    }
    var sum = 0.0;
    for (var i = 0; i < node.children.length; i++) {
      if (i > 0) sum += _vGap;
      sum += _computeSubtreeHeight(node.children[i]);
    }
    node.subtreeHeight = math.max(node.height, sum);
    return node.subtreeHeight;
  }

  void _assignPositions(_LayoutNode node, double left, double top) {
    node.x = left;
    node.y = top + node.subtreeHeight / 2;
    if (node.children.isEmpty) return;
    final totalChildrenHeight = node.children.fold<double>(
          0,
          (acc, c) => acc + c.subtreeHeight,
        ) +
        _vGap * (node.children.length - 1);
    var cursorY = top + (node.subtreeHeight - totalChildrenHeight) / 2;
    final childLeft = left + node.width + _hGap;
    for (final child in node.children) {
      _assignPositions(child, childLeft, cursorY);
      cursorY += child.subtreeHeight + _vGap;
    }
  }

  void _collectNodesAndEdges(
    _LayoutNode node,
    List<_LayoutNode> allNodes,
    List<_EdgeSegment> edges,
    ValueNotifier<double> maxRight,
  ) {
    allNodes.add(node);
    maxRight.value = math.max(maxRight.value, node.x + node.width + 12);
    final parentAnchor = Offset(node.x + node.width, node.y + node.height / 2 - 2);
    for (final child in node.children) {
      final childAnchor = Offset(child.x, child.y + child.height / 2 - 2);
      edges.add(_EdgeSegment(start: parentAnchor, end: childAnchor, color: child.branchColor));
      _collectNodesAndEdges(child, allNodes, edges, maxRight);
    }
  }

  @override
  Widget build(BuildContext context) {
    final layoutRoot = _buildLayoutNode(root, 0, _kRootBranchColor);
    final totalHeight = math.max(120.0, _computeSubtreeHeight(layoutRoot) + 16);
    _assignPositions(layoutRoot, 8, 8);

    final allNodes = <_LayoutNode>[];
    final edges = <_EdgeSegment>[];
    final maxRight = ValueNotifier<double>(0);
    _collectNodesAndEdges(layoutRoot, allNodes, edges, maxRight);
    final totalWidth = math.max(220.0, maxRight.value);

    final textColor = dark ? const Color(0xFFEAECEF) : const Color(0xFF1F2329);

    return SizedBox(
      width: totalWidth,
      height: totalHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _MindMapLinesPainter(nodes: allNodes, edges: edges, dotRadius: _dotRadius, dark: dark),
            ),
          ),
          for (final item in allNodes)
            Positioned(
              left: item.x,
              top: item.y - item.height / 2,
              width: item.width,
              height: item.height,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: interactive && item.depth > 0 && item.node.children.isNotEmpty
                    ? () => onToggleNode?.call(item.node.id)
                    : null,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 2, 6, 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Text(
                          item.node.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: item.depth == 0 ? 14.5 : (item.depth == 1 ? 13.5 : 12.5),
                            fontWeight: item.depth == 0
                                ? FontWeight.w600
                                : (item.depth == 1 ? FontWeight.w500 : FontWeight.w400),
                            height: 1.3,
                            color: textColor,
                          ),
                        ),
                      ),
                      if (interactive && item.collapsed && item.node.children.isNotEmpty)
                        Container(
                          margin: const EdgeInsets.only(left: 4, bottom: 1),
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: item.branchColor.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '+${item.node.children.length}',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: dark ? Colors.white : const Color(0xFF2D3139),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MindMapLinesPainter extends CustomPainter {
  const _MindMapLinesPainter({
    required this.nodes,
    required this.edges,
    required this.dotRadius,
    required this.dark,
  });

  final List<_LayoutNode> nodes;
  final List<_EdgeSegment> edges;
  final double dotRadius;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Draw smooth Bezier branches.
    for (final edge in edges) {
      final paint = Paint()
        ..color = edge.color.withValues(alpha: 0.78)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round;
      final dx = (edge.end.dx - edge.start.dx) * 0.5;
      final path = Path()
        ..moveTo(edge.start.dx, edge.start.dy)
        ..cubicTo(
          edge.start.dx + dx,
          edge.start.dy,
          edge.end.dx - dx,
          edge.end.dy,
          edge.end.dx,
          edge.end.dy,
        );
      canvas.drawPath(path, paint);
    }

    // 2. Draw colored underlines and end joint dots.
    for (final node in nodes) {
      final baselineY = node.y + node.height / 2 - 2;
      final linePaint = Paint()
        ..color = node.branchColor
        ..strokeWidth = node.depth == 0 ? 2.0 : 1.7
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(node.x, baselineY),
        Offset(node.x + node.width, baselineY),
        linePaint,
      );

      final endCenter = Offset(node.x + node.width, baselineY);
      if (node.children.isNotEmpty) {
        canvas.drawCircle(endCenter, dotRadius + 1, Paint()..color = dark ? const Color(0xFF1A1D24) : Colors.white);
        canvas.drawCircle(
          endCenter,
          dotRadius + 0.5,
          Paint()
            ..color = node.branchColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      } else {
        canvas.drawCircle(endCenter, dotRadius - 0.3, Paint()..color = node.branchColor);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MindMapLinesPainter oldDelegate) => true;
}
