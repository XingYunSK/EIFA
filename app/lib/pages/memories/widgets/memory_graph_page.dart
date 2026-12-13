import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:omi/utils/platform/platform_manager.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:omi/utils/share_sheet.dart';
import 'package:vector_math/vector_math_64.dart' as v;

import 'package:omi/backend/http/api/knowledge_graph_api.dart';
import 'package:omi/backend/http/api/messages.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/branding/app_brand.dart';
import 'package:omi/pages/chat/page.dart';
import 'package:omi/pages/memories/widgets/memory_graph_catalog.dart';
import 'package:omi/pages/memories/widgets/memory_graph_sources.dart';
import 'package:omi/pages/memories/widgets/wiki_pages.dart';
import 'package:omi/l10n/app_localizations.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/logger.dart';
import 'package:omi/utils/memory_graph_identity.dart';
import 'package:omi/utils/other/temp.dart';

abstract final class _ConstellationPalette {
  static const person = Color(0xFF2DD4BF); // omi-ux-allow: color-literal -- Constellation 3D cosmic canvas palette
  static const place = Color(0xFF34D399); // omi-ux-allow: color-literal -- Constellation 3D cosmic canvas palette
  static const organization =
      Color(0xFFF59E0B); // omi-ux-allow: color-literal -- Constellation 3D cosmic canvas palette
  static const thing = Color(0xFFA78BFA); // omi-ux-allow: color-literal -- Constellation 3D cosmic canvas palette
  static const event = Color(0xFFFB7185); // omi-ux-allow: color-literal -- Constellation 3D cosmic canvas palette
  static const concept = Color(0xFF38BDF8); // omi-ux-allow: color-literal -- Constellation 3D cosmic canvas palette
  static const spaceDarkBase = Color(0xFF08090C); // omi-ux-allow: color-literal -- Scheme A dark constellation canvas
  static const spaceDarkSky = Color(0x2882B8FF); // omi-ux-allow: color-literal -- Scheme A dark constellation sky wash
  static const spaceDarkPeach =
      Color(0x14F2A88B); // omi-ux-allow: color-literal -- Scheme A dark constellation peach wash
  static const spaceDarkEdge = Color(0xEB08090C); // omi-ux-allow: color-literal -- Scheme A dark constellation edge
  static const zoomPillBg = Color(0xD9101E36); // omi-ux-allow: color-literal -- Constellation 3D cosmic canvas palette
  static const zoomPillInk = Color(0xFF93DDFF); // omi-ux-allow: color-literal -- Constellation 3D cosmic canvas palette
  static const nebulaBlue = Color(0xFF1D4ED8); // omi-ux-allow: color-literal -- Constellation 3D cosmic canvas palette
  static const nebulaViolet =
      Color(0xFF8B5CF6); // omi-ux-allow: color-literal -- Constellation 3D cosmic canvas palette
  static const dimLink = Color(0xFF7CB7E8); // omi-ux-allow: color-literal -- Constellation 3D cosmic canvas palette
  static const labelSelectedBg =
      Color(0xEB0E223D); // omi-ux-allow: color-literal -- Constellation 3D cosmic canvas palette
  static const labelHighlightedBg =
      Color(0xD90B1A30); // omi-ux-allow: color-literal -- Constellation 3D cosmic canvas palette
  static const labelDefaultBg =
      Color(0xAD091426); // omi-ux-allow: color-literal -- Constellation 3D cosmic canvas palette
  static const edgePillInk = Color(0xFFBAE6FD); // omi-ux-allow: color-literal -- Constellation 3D cosmic canvas palette
  static const edgePillBg = Color(0xD90C1C34); // omi-ux-allow: color-literal -- Constellation 3D cosmic canvas palette
}

class GraphNode3D {
  final String id;
  final String label;
  final String nodeType;
  final Color baseColor;
  final bool isFixed;
  final List<String> memoryIds;
  final List<RecordingGraphSource> recordings;

  v.Vector3 position;
  v.Vector3 velocity;
  v.Vector3 force;

  double mass = 1.0;
  double radius = 12.0;

  GraphNode3D({
    required this.id,
    required this.label,
    required this.nodeType,
    required this.baseColor,
    required v.Vector3 initialPosition,
    this.isFixed = false,
    this.memoryIds = const [],
    this.recordings = const [],
  })  : position = initialPosition,
        velocity = v.Vector3.zero(),
        force = v.Vector3.zero();
}

class GraphEdge3D {
  final String sourceId;
  final String targetId;
  final String label;
  final List<RecordingGraphSource> recordings;

  GraphEdge3D({required this.sourceId, required this.targetId, required this.label, this.recordings = const []});
}

class ForceDirectedSimulation3D {
  final List<GraphNode3D> nodes = [];
  final List<GraphEdge3D> edges = [];
  final Map<String, GraphNode3D> nodeMap = {};

  double repulsion = 120000.0;
  double attraction = 0.0015;
  double centerGravity = 0.0002;
  double damping = 0.9;
  double dt = 0.016;

  bool isStable = false;
  int _tickCounter = 0;
  int _stableCounter = 0;

  void wake() {
    isStable = false;
    _stableCounter = 0;
  }

  void addNode(GraphNode3D node) {
    nodes.add(node);
    nodeMap[node.id] = node;
  }

  void addEdge(GraphEdge3D edge) {
    edges.add(edge);
  }

  bool tick() {
    if (isStable) return false;

    _tickCounter++;
    if (_tickCounter % 4 != 0) return false;

    double totalEnergy = 0.0;
    final nodeCount = nodes.length;

    for (var node in nodes) {
      node.force.setZero();
    }

    const maxPairs = 5000;
    final totalPairs = (nodeCount * (nodeCount - 1)) ~/ 2;
    final skipFactor = totalPairs > maxPairs ? totalPairs ~/ maxPairs : 1;
    int pairIndex = 0;

    for (int i = 0; i < nodeCount; i++) {
      for (int j = i + 1; j < nodeCount; j++) {
        pairIndex++;
        if (skipFactor > 1 && pairIndex % skipFactor != 0) continue;

        final n1 = nodes[i];
        final n2 = nodes[j];

        final dx = n1.position.x - n2.position.x;
        final dy = n1.position.y - n2.position.y;
        final dz = n1.position.z - n2.position.z;
        double distSq = dx * dx + dy * dy + dz * dz;
        if (distSq < 1.0) distSq = 1.0;
        if (distSq > 10000000) continue;

        var forceVal = (repulsion * skipFactor) / distSq;
        final dist = sqrt(distSq);

        // Collision prevention
        if (dist < 100.0) {
          forceVal += (100.0 - dist) * 50.0;
        }

        final fx = (dx / dist) * forceVal;
        final fy = (dy / dist) * forceVal;
        final fz = (dz / dist) * forceVal;

        if (!n1.isFixed) {
          n1.force.x += fx;
          n1.force.y += fy;
          n1.force.z += fz;
        }
        if (!n2.isFixed) {
          n2.force.x -= fx;
          n2.force.y -= fy;
          n2.force.z -= fz;
        }
      }
    }

    for (var edge in edges) {
      final n1 = nodeMap[edge.sourceId];
      final n2 = nodeMap[edge.targetId];
      if (n1 == null || n2 == null) continue;

      final dx = n2.position.x - n1.position.x;
      final dy = n2.position.y - n1.position.y;
      final dz = n2.position.z - n1.position.z;
      final dist = sqrt(dx * dx + dy * dy + dz * dz);
      if (dist < 0.1) continue;

      const restLength = 1500.0;
      final forceVal = (dist - restLength) * attraction;
      final fx = (dx / dist) * forceVal;
      final fy = (dy / dist) * forceVal;
      final fz = (dz / dist) * forceVal;

      if (!n1.isFixed) {
        n1.force.x += fx;
        n1.force.y += fy;
        n1.force.z += fz;
      }
      if (!n2.isFixed) {
        n2.force.x -= fx;
        n2.force.y -= fy;
        n2.force.z -= fz;
      }
    }

    for (var node in nodes) {
      if (node.isFixed) continue;
      final cx = -node.position.x * centerGravity;
      final cy = -node.position.y * centerGravity;
      final cz = -node.position.z * centerGravity;
      node.force.x += cx;
      node.force.y += cy;
      node.force.z += cz;
    }

    for (var node in nodes) {
      if (node.isFixed) {
        node.velocity.setZero();
        node.position.setZero(); // Force to center
        continue;
      }

      node.velocity.x = (node.velocity.x + node.force.x * dt) * damping;
      node.velocity.y = (node.velocity.y + node.force.y * dt) * damping;
      node.velocity.z = (node.velocity.z + node.force.z * dt) * damping;

      final speed = node.velocity.length;
      totalEnergy += speed * speed;

      if (speed > 40.0) {
        final scale = 40.0 / speed;
        node.velocity.x *= scale;
        node.velocity.y *= scale;
        node.velocity.z *= scale;
      }

      node.position.x += node.velocity.x;
      node.position.y += node.velocity.y;
      node.position.z += node.velocity.z;
    }

    if (totalEnergy < 0.2) {
      _stableCounter++;
      if (_stableCounter > 10) {
        isStable = true;
      }
    } else {
      _stableCounter = 0;
    }

    return true;
  }
}

/// Label of the user's own node: their given name, else the localized "You".
/// The backend's English 'me' / 'the user' labels still identify that node.
@visibleForTesting
String memoryGraphUserLabel(String givenName, AppLocalizations l10n) {
  final name = givenName.trim();
  return name.isNotEmpty ? name : l10n.you;
}

class MemoryGraphPage extends StatefulWidget {
  final bool embedded;
  final bool constellation;
  final VoidCallback? onOpenSettings;
  final bool dockWiki;
  final VoidCallback? onToggleDockWiki;
  final ValueChanged<int?>? onNodeCount;

  /// The Memories page header card. It draws its own card: a compact skeleton while loading, a
  /// non-interactive graph that calls [onOpen] on tap once loaded, and a single row with
  /// Try Again on failure. The page's list never waits on it.
  final bool preview;

  /// Opens the full graph from the [preview] card.
  final VoidCallback? onOpen;
  final bool showAppBar;
  final bool showBackButton;
  final bool showShareButton;
  final bool trackOpenEvent;
  final double initialZoom;
  final bool fitToBounds;
  @visibleForTesting
  final Future<Map<String, dynamic>> Function() loadGraph;
  final Future<Map<String, dynamic>> Function(String cursor)? loadMoreGraph;

  const MemoryGraphPage({
    super.key,
    this.embedded = false,
    this.constellation = false,
    this.onOpenSettings,
    this.dockWiki = false,
    this.onToggleDockWiki,
    this.onNodeCount,
    this.preview = false,
    this.onOpen,
    this.showAppBar = true,
    this.showBackButton = true,
    this.showShareButton = true,
    this.trackOpenEvent = true,
    this.initialZoom = 1.0,
    this.fitToBounds = true,
    this.loadGraph = KnowledgeGraphApi.getKnowledgeGraph,
    this.loadMoreGraph,
  });

  @override
  State<MemoryGraphPage> createState() => MemoryGraphPageState();
}

class MemoryGraphPageState extends State<MemoryGraphPage> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _canvasNodeLimit = 200;
  late ForceDirectedSimulation3D simulation;
  late Ticker _ticker;

  final Random _rnd = Random();
  final GlobalKey _graphKey = GlobalKey();
  final GlobalKey _shareButtonKey = GlobalKey();
  final _constellationScroll = ScrollController();

  double _rotationX = 0.0;
  double _rotationY = 0.0;
  double _panX = 0.0;
  double _panY = 0.0;
  double _zoom = 1.0;
  double _baseZoom = 1.0;
  double _fittedZoom = 1.0;

  @visibleForTesting
  double get zoom => _zoom;

  @visibleForTesting
  bool get hasFittedBounds => _hasFittedBounds;

  Offset? _lastPanStart;

  bool _isLoading = true;
  String? _error;
  Map<String, dynamic> _graphData = {'nodes': [], 'edges': []};
  int _loadGeneration = 0;
  bool _loadingMore = false;
  Timer? _recordingGraphPoll;

  Map get _generationCounts => _graphData['generation_counts'] as Map? ?? const {};

  int _graphCount(String status) => _generationCounts[status] as int? ?? 0;

  String get _recordingGraphMessage {
    final pending = _graphCount('queued') + _graphCount('processing');
    final failed = _graphCount('failed');
    if (pending > 0) return _wikiLabel('$pending 条录音正在生成图谱', 'Building graph for $pending recordings');
    if (failed > 0) {
      return _wikiLabel('$failed 条录音生成失败，可在录音详情重试', '$failed recordings failed. Retry from their details.');
    }
    if (!_hasContent && _graphCount('empty') > 0) {
      return _wikiLabel('处理完成，未提取到可展示的内容', 'Processing finished. No graph content was found.');
    }
    if (_graphData['truncated'] == true) {
      return _wikiLabel('星云仅展示部分图谱内容', 'Showing part of your knowledge graph');
    }
    return '';
  }

  void _scheduleRecordingGraphPoll() {
    _recordingGraphPoll?.cancel();
    if (_graphCount('queued') + _graphCount('processing') > 0) {
      _recordingGraphPoll = Timer(const Duration(seconds: 5), () => _loadGraph(silent: true));
    }
  }

  bool get _hasContent => simulation.nodes.length > 1 || (_graphData['catalog_nodes'] as List? ?? []).isNotEmpty;

  Widget? get _loadMoreButton => _graphData['has_more'] != true
      ? null
      : OmiButton.secondary(
          key: const ValueKey('mind_map_load_more'),
          label: context.l10n.showMore,
          isLoading: _loadingMore,
          onPressed: () => _loadGraph(loadMore: true),
          size: OmiButtonSize.compact,
        );

  final _repaintNotifier = ValueNotifier<int>(0);

  String? _selectedNodeId;
  bool _showAllNodeLinks = false;
  final Set<String> _highlightedNodeIds = {};
  bool _hasFittedBounds = false;
  late bool _localDockWiki = widget.dockWiki;

  bool get _showWiki => widget.constellation && (widget.onToggleDockWiki != null ? widget.dockWiki : _localDockWiki);

  void _fitGraphToBounds(Size size) {
    if (!_hasFittedBounds && widget.fitToBounds && simulation.nodes.isNotEmpty && size.width > 0 && size.height > 0) {
      double maxExtentX = 0.0;
      double maxExtentY = 0.0;
      const cameraZ = 1500.0;

      for (final node in simulation.nodes) {
        final px = node.position.x;
        final py = node.position.y;
        final pz = node.position.z;

        final denom = cameraZ - pz;
        final perspective = (denom > 100.0) ? (cameraZ / denom) : (cameraZ / 100.0);

        final extentX = (px * perspective).abs();
        final extentY = (py * perspective).abs();

        if (extentX > maxExtentX) maxExtentX = extentX;
        if (extentY > maxExtentY) maxExtentY = extentY;
      }

      if (maxExtentX > 0.0 && maxExtentY > 0.0) {
        const padding = 50.0;
        final availW = (size.width / 2) - padding;
        final availH = (size.height / 2) - padding;

        if (availW > 0 && availH > 0) {
          final zoomX = availW / maxExtentX;
          final zoomY = availH / maxExtentY;
          final targetZoom = min(zoomX, zoomY).clamp(0.05, widget.initialZoom);

          _zoom = targetZoom;
          _baseZoom = targetZoom;
          _fittedZoom = targetZoom;
          _hasFittedBounds = true;
        }
      }
    }
  }

  @override
  void initState() {
    super.initState();
    simulation = ForceDirectedSimulation3D();
    _zoom = widget.initialZoom;
    _baseZoom = widget.initialZoom;
    _fittedZoom = widget.initialZoom;
    WidgetsBinding.instance.addObserver(this);

    _ticker = createTicker((elapsed) {
      if (simulation.tick()) {
        _repaintNotifier.value++;
      } else if (_ticker.isTicking) {
        _ticker.stop();
      }
    });

    if (widget.trackOpenEvent) {
      PlatformManager.instance.analytics.brainMapOpened();
    }
    _loadGraph();
  }

  @override
  void didUpdateWidget(covariant MemoryGraphPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dockWiki != widget.dockWiki) {
      _localDockWiki = widget.dockWiki;
    }
  }

  @override
  void dispose() {
    _recordingGraphPoll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _repaintNotifier.dispose();
    _constellationScroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadGraph(silent: true);
    }
  }

  void _runLayoutSync() {
    for (int i = 0; i < 200 && !simulation.isStable; i++) {
      simulation.tick();
    }
    _repaintNotifier.value++;
  }

  Future<void> _loadGraph({bool silent = false, bool loadMore = false}) async {
    if (!mounted) return;
    if (loadMore && _loadingMore) return;
    final cursor = loadMore ? _graphData['next_cursor'] as String? : null;
    if (loadMore && cursor == null) return;
    final generation = ++_loadGeneration;
    setState(() {
      _loadingMore = loadMore;
      if (!silent && !loadMore) _isLoading = true;
      _error = null;
    });
    try {
      final data = loadMore
          ? await (widget.loadMoreGraph?.call(cursor!) ?? KnowledgeGraphApi.getKnowledgeGraph(cursor: cursor))
          : await widget.loadGraph();
      if (!mounted || generation != _loadGeneration) return;
      final merged = loadMore ? mergeKnowledgeGraphPages(_graphData, data) : data;
      final unchanged = jsonEncode(_graphData['nodes']) == jsonEncode(merged['nodes']) &&
          jsonEncode(_graphData['edges']) == jsonEncode(merged['edges']);
      setState(() => _graphData = merged);
      if (KnowledgeGraphApi.usesRecordingGraph) _scheduleRecordingGraphPoll();
      if (!unchanged) {
        _populateGraph(merged);
        _hasFittedBounds = false;
        _runLayoutSync();
      }
      // A recording graph can be bounded by either the API or the canvas. Only
      // report a complete topic count, excluding the fixed account anchor.
      final nodes = merged['nodes'];
      final complete = nodes is List &&
          nodes.length <= _canvasNodeLimit &&
          merged['node_count'] == nodes.length &&
          merged['truncated'] == false &&
          merged['has_more'] != true;
      widget.onNodeCount?.call(complete ? simulation.nodes.where((node) => !node.isFixed).length : null);
    } catch (e) {
      Logger.debug('Knowledge graph load failed: $e');
      if (!mounted || generation != _loadGeneration) return;
      widget.onNodeCount?.call(null);
      if (e is KnowledgeGraphSessionChanged) {
        _clearGraph();
        setState(() => _error = context.l10n.couldNotLoadKnowledgeGraph);
      } else if (e is KnowledgeGraphCursorExpired) {
        // The old revision may contain a memory that was just deleted.
        // Discard it before restarting, including if that restart fails.
        _clearGraph();
        await _loadGraph();
      } else if (_hasContent) {
        // A resume refresh runs while another tab may be showing; it keeps the map and says nothing.
        if (!silent) {
          OmiFeedback.error(context, context.l10n.couldNotLoadKnowledgeGraph,
              actionLabel: context.l10n.tryAgain, onAction: () => _loadGraph(loadMore: loadMore));
        }
      } else {
        setState(() => _error = context.l10n.couldNotLoadKnowledgeGraph);
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _isLoading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _buildGraphFromMemories() async {
    if (KnowledgeGraphApi.usesRecordingGraph) {
      await _loadGraph();
      return;
    }
    if (!mounted || _isLoading) return;
    setState(() => _isLoading = true);
    try {
      OmiFeedback.progress(context, context.l10n.buildingKnowledgeGraphFromMemories);
      if (_graphData['canonical'] == true) {
        final result = await KnowledgeGraphApi.enrichKnowledgeGraph();
        final outcomes = result['outcomes'];
        if (outcomes is Map) {
          final failed = outcomes.entries.any((entry) {
            final key = entry.key;
            return key == 'planner_error' || (key is String && key.startsWith('apply_'));
          });
          if (failed) throw StateError('canonical graph enrichment did not complete');
        }
      } else {
        await KnowledgeGraphApi.rebuildKnowledgeGraph();
      }
      await KnowledgeGraphApi.waitForGraphStability(
        timeout: const Duration(seconds: 25),
        interval: const Duration(seconds: 2),
        stabilityChecks: 1,
      );
      if (mounted) await _loadGraph();
    } catch (_) {
      if (!mounted) return;
      OmiFeedback.error(
        context,
        context.l10n.couldNotLoadKnowledgeGraph,
        actionLabel: context.l10n.tryAgain,
        onAction: _buildGraphFromMemories,
      );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _clearGraph() {
    _recordingGraphPoll?.cancel();
    setState(() {
      simulation.nodes.clear();
      simulation.edges.clear();
      simulation.nodeMap.clear();
      _graphData = {'nodes': [], 'edges': []};
      _selectedNodeId = null;
      _highlightedNodeIds.clear();
      _hasFittedBounds = false;
    });
  }

  void _populateGraph(Map<String, dynamic> data) {
    final previousSelection = _selectedNodeId;
    _selectedNodeId = null;
    _highlightedNodeIds.clear();
    simulation.nodes.clear();
    simulation.edges.clear();
    simulation.nodeMap.clear();

    // The canvas runs a quadratic force simulation. Keep the legacy endpoint's
    // 200-entity overview bound when canonical pages contain more records.
    final allNodes = data['nodes'] as List<dynamic>? ?? [];
    final nodes = allNodes.take(_canvasNodeLimit).toList();
    final edges = data['edges'] as List<dynamic>? ?? [];

    final givenName = SharedPreferencesUtil().givenName;
    final userLabel = memoryGraphUserLabel(givenName, context.l10n);
    final primaryUserId = memoryGraphPrimaryOwnerId(allNodes);
    // Resolve owner aliases before bounding the canvas so their incident edges
    // keep the canonical anchor even when an alias is outside the visible page.
    final remappedIds = <String, String>{
      for (final node in allNodes.whereType<Map>())
        if (memoryGraphIsUserNode(node) && (node['id'] ?? '').toString().isNotEmpty && node['id'] != primaryUserId)
          (node['id'] ?? '').toString(): primaryUserId,
    };
    final addedNodeIds = <String>{};

    for (final rawNodeData in nodes) {
      if (rawNodeData is! Map) continue;
      final nodeData = rawNodeData;
      final originalId = (nodeData['id'] ?? '').toString();
      if (originalId.isEmpty) continue;

      if (remappedIds.containsKey(originalId)) continue;
      final nodeId = originalId;
      if (addedNodeIds.contains(nodeId)) continue;

      final isUser = nodeId == primaryUserId;
      final label = isUser ? userLabel : (nodeData['label'] as String? ?? '');
      final nodeType = nodeData['node_type'] ?? 'concept';

      final node = GraphNode3D(
        id: nodeId,
        label: label,
        nodeType: nodeType,
        baseColor: isUser ? OmiColors.accent : _colorForType(nodeType),
        initialPosition: isUser ? v.Vector3.zero() : _randomPos3D(),
        isFixed: isUser,
        memoryIds: graphMemoryIds(nodeData),
        recordings: graphRecordingSources(nodeData),
      );

      if (isUser) node.position.setZero();
      simulation.addNode(node);
      addedNodeIds.add(nodeId);
    }

    if (!simulation.nodeMap.containsKey(primaryUserId)) {
      final userNode = GraphNode3D(
        id: primaryUserId,
        label: userLabel,
        nodeType: 'person',
        baseColor: OmiColors.accent,
        initialPosition: v.Vector3.zero(),
        isFixed: true,
      );
      userNode.position.setZero();
      simulation.addNode(userNode);
      addedNodeIds.add(primaryUserId);
    }

    final edgeKeys = <String>{};
    void addUniqueEdge(String sourceId, String targetId, String label, List<RecordingGraphSource> recordings) {
      if (sourceId.isEmpty || targetId.isEmpty || sourceId == targetId) return;
      final key = '$sourceId->$targetId::$label';
      if (edgeKeys.contains(key)) return;
      edgeKeys.add(key);
      simulation.addEdge(GraphEdge3D(sourceId: sourceId, targetId: targetId, label: label, recordings: recordings));
    }

    for (final rawEdgeData in edges) {
      if (rawEdgeData is! Map) continue;
      final edgeData = rawEdgeData;
      final sourceId =
          remappedIds[(edgeData['source_id'] ?? '').toString()] ?? (edgeData['source_id'] ?? '').toString();
      final targetId =
          remappedIds[(edgeData['target_id'] ?? '').toString()] ?? (edgeData['target_id'] ?? '').toString();
      final label = (edgeData['label'] ?? '').toString();
      if (!addedNodeIds.contains(sourceId) || !addedNodeIds.contains(targetId)) continue;
      addUniqueEdge(sourceId, targetId, label, graphRecordingSources(edgeData));
    }

    if (widget.constellation) {
      final degree = <String, int>{};
      for (final edge in simulation.edges) {
        degree[edge.sourceId] = (degree[edge.sourceId] ?? 0) + 1;
        degree[edge.targetId] = (degree[edge.targetId] ?? 0) + 1;
      }
      final candidates = simulation.nodes.where((node) => !node.isFixed).toList()
        ..sort((a, b) {
          final byDegree = (degree[b.id] ?? 0).compareTo(degree[a.id] ?? 0);
          if (byDegree != 0) return byDegree;
          final aSources = a.recordings.length + a.memoryIds.length;
          final bSources = b.recordings.length + b.memoryIds.length;
          return bSources.compareTo(aSources);
        });
      final selected = simulation.nodeMap[previousSelection] ?? candidates.firstOrNull;
      if (selected != null) _highlightNode(selected.id);
    }
    simulation.wake();
    _repaintNotifier.value++;
  }

  v.Vector3 _randomPos3D({double spread = 1000.0}) {
    return v.Vector3(
      (_rnd.nextDouble() - 0.5) * spread,
      (_rnd.nextDouble() - 0.5) * spread,
      (_rnd.nextDouble() - 0.5) * spread,
    );
  }

  Color _colorForType(String nodeType) {
    if (widget.constellation) {
      return switch (nodeType) {
        'person' => _ConstellationPalette.person,
        'place' => _ConstellationPalette.place,
        'organization' => _ConstellationPalette.organization,
        'thing' => _ConstellationPalette.thing,
        'event' => _ConstellationPalette.event,
        _ => _ConstellationPalette.concept,
      };
    }
    switch (nodeType) {
      case 'person':
        return Colors.cyanAccent;
      case 'place':
        return HmColors.mint;
      case 'organization':
        return Colors.orangeAccent;
      case 'thing':
        return Colors.yellowAccent;
      default:
        return Colors.blueAccent;
    }
  }

  Future<void> _shareGraph() async {
    PlatformManager.instance.analytics.brainMapShareClicked();
    try {
      final boundary = _graphKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return;

      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return;

      // Load branding requirements manually for the share image
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final paint = Paint();

      // Draw graph image
      canvas.drawImage(image, Offset.zero, paint);

      // Draw minimal branding watermark at top center
      const double watermarkSize = 72;
      final textSpan = TextSpan(
        text: AppBrand.websiteHost,
        style: OmiType.largeTitle.copyWith(
          color: Colors.white,
          fontSize: watermarkSize,
          fontWeight: FontWeight.bold,
          letterSpacing: -1.0,
        ),
      );
      final textPainter = TextPainter(text: textSpan, textDirection: TextDirection.ltr);
      textPainter.layout();

      // Center horizontally, near top
      final xPos = (image.width - textPainter.width) / 2;
      const yPos = 140.0; // Margin from top (increased to avoid notch/edge feeling)

      textPainter.paint(canvas, Offset(xPos, yPos));

      final finalImage = await recorder.endRecording().toImage(image.width, image.height);
      final finalByteData = await finalImage.toByteData(format: ui.ImageByteFormat.png);
      if (finalByteData == null) return;

      final tempDir = await getTemporaryDirectory();
      final file = await File('${tempDir.path}/memory_graph.png').create();
      await file.writeAsBytes(finalByteData.buffer.asUint8List());

      if (mounted) {
        await SharePlus.instance.share(ShareParams(
          files: [XFile(file.path)],
          text: context.l10n.checkOutMyMemoryGraph,
          sharePositionOrigin: shareSheetOrigin(_shareButtonKey),
        ));
      }
    } catch (e) {
      Logger.debug('Error sharing graph: $e');
    }
  }

  /// Height of the preview card while it loads and once it shows the graph, so the list below does
  /// not jump when the graph arrives.
  static const double _previewHeight = 140;

  Widget _buildPreviewCard() {
    final l10n = context.l10n;
    if (_error != null && !_isLoading) {
      // Failure collapses to one row so the memory list moves up; Try Again reloads in place.
      return Container(
        key: const ValueKey('memories_mind_map_error'),
        padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xs, OmiSpacing.xs, OmiSpacing.xs),
        constraints: const BoxConstraints(minHeight: 52),
        decoration: BoxDecoration(color: OmiColors.surface1, borderRadius: OmiRadius.lgAll),
        child: Row(
          children: [
            ExcludeSemantics(child: Icon(Icons.hub_outlined, size: 20, color: OmiColors.textTertiary)),
            const SizedBox(width: OmiSpacing.sm),
            Expanded(
              child: Text(
                _error!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: OmiType.subhead.copyWith(color: OmiColors.textSecondary),
              ),
            ),
            OmiButton(
              key: const ValueKey('memories_mind_map_retry'),
              variant: OmiButtonVariant.tertiary,
              size: OmiButtonSize.compact,
              label: l10n.tryAgain,
              onPressed: _loadGraph,
            ),
          ],
        ),
      );
    }

    return Semantics(
      button: true,
      label: l10n.memoryGraph,
      child: GestureDetector(
        key: const ValueKey('memories_mind_map_preview'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onOpen,
        child: ClipRRect(
          borderRadius: OmiRadius.xlAll,
          child: SizedBox(
            height: _previewHeight,
            child: ColoredBox(
              color: OmiColors.surface1,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ExcludeSemantics(
                        child: _isLoading
                            ? const MemoryGraphSkeleton(key: ValueKey('memories_mind_map_loading'))
                            : _buildBody(),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: ExcludeSemantics(
                      child: Icon(Icons.open_in_full_rounded, size: 18, color: OmiColors.textTertiary),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.preview) return _buildPreviewCard();
    if (widget.embedded) {
      return ColoredBox(color: OmiColors.surface0, child: _buildBody());
    }

    final isConstellationShell = widget.constellation;
    final showWiki = _showWiki;
    final dark = HmColors.isDark;
    final screen = Scaffold(
      backgroundColor: isConstellationShell ? Colors.transparent : OmiColors.surface0,
      extendBodyBehindAppBar: widget.showAppBar && !isConstellationShell,
      appBar: widget.showAppBar
          ? AppBar(
              centerTitle: isConstellationShell ? false : null,
              titleSpacing: isConstellationShell && widget.showBackButton ? 4 : null,
              title: isConstellationShell
                  ? KnowledgeViewTitle(wiki: showWiki)
                  : Text(context.l10n.memoryGraphTitle),
              backgroundColor: Colors.transparent,
              surfaceTintColor: isConstellationShell ? Colors.transparent : null,
              elevation: isConstellationShell ? 0 : null,
              scrolledUnderElevation: isConstellationShell ? 0 : null,
              automaticallyImplyLeading: widget.showBackButton,
              leadingWidth: isConstellationShell && widget.showBackButton ? 56 : null,
              leading: !widget.showBackButton
                  ? null
                  : isConstellationShell
                      ? Center(
                          child: OmiBackButton.circled(
                            color: HmColors.text,
                            fillColor: dark ? HmColors.card : HmColors.glassStrong,
                            border: Border.all(
                              color: dark ? HmColors.cardBorder : HmColors.glassBorder,
                              width: 1,
                            ),
                            boxShadow: HmColors.cardShadowForTheme,
                          ),
                        )
                      : const OmiBackButton(),
              actions: [
                if (isConstellationShell)
                  Padding(
                    padding: EdgeInsets.only(
                      right: ((widget.showShareButton && !showWiki && simulation.nodes.length > 1) ||
                              widget.onOpenSettings != null)
                          ? 0
                          : 12,
                    ),
                    child: Center(
                      child: HmGlassPill(
                        key: const ValueKey('constellation_wiki_button'),
                        onTap: widget.onToggleDockWiki ?? () => setState(() => _localDockWiki = !_localDockWiki),
                        child: Text(showWiki ? _wikiLabel('星云视图', 'Nebula view') : _wikiLabel('切换 Wiki →', 'Wiki →')),
                      ),
                    ),
                  ),
                if (!isConstellationShell)
                  OmiIconButton(
                    key: const ValueKey('mind_map_refresh'),
                    icon: const Icon(Icons.refresh),
                    label: context.l10n.refresh,
                    onPressed: _loadGraph,
                  ),
                if (widget.showShareButton && !showWiki && simulation.nodes.length > 1)
                  isConstellationShell
                      ? Padding(
                          padding: EdgeInsets.only(left: 4, right: widget.onOpenSettings != null ? 0 : 12),
                          child: HmGlassIconButton(
                            key: _shareButtonKey,
                            icon: FaIcon(FontAwesomeIcons.share, size: 14, color: HmColors.text),
                            label: context.l10n.share,
                            onPressed: _shareGraph,
                          ),
                        )
                      : OmiIconButton(
                          key: _shareButtonKey,
                          icon: const FaIcon(FontAwesomeIcons.share, size: 18),
                          label: context.l10n.share,
                          onPressed: _shareGraph,
                        ),
                if (widget.onOpenSettings != null)
                  isConstellationShell
                      ? Padding(
                          padding: const EdgeInsets.only(left: 2, right: 8),
                          child: HmGlassIconButton(
                            icon: Icon(Icons.person_outline_rounded, size: 18, color: HmColors.text),
                            label: context.l10n.settings,
                            onPressed: widget.onOpenSettings,
                          ),
                        )
                      : OmiIconButton(
                          icon: const Icon(Icons.person_outline_rounded),
                          label: context.l10n.settings,
                          onPressed: widget.onOpenSettings,
                        )
                else if (isConstellationShell)
                  const SizedBox(width: 8),
              ],
            )
          : null,
      body: isConstellationShell
          ? _buildBody()
          : Column(children: [
              Expanded(child: _buildBody()),
              if (_loadMoreButton != null && simulation.nodes.length > 1)
                SafeArea(
                    top: false,
                    child: Padding(padding: const EdgeInsets.all(OmiSpacing.sm), child: _loadMoreButton!)),
            ]),
    );
    return isConstellationShell ? HmBackground(washHeight: 300, child: screen) : screen;
  }

  Widget _buildBody() {
    if (widget.constellation) {
      return SafeArea(
        top: false,
        child: _showWiki
            ? WikiLibraryPage(
                embedded: true,
                graphNodeLabels: _wikiGraphNodeLabels,
                onOpenGraphNode: _revealGraphNode,
              )
            : RefreshIndicator(
                onRefresh: _loadGraph,
                child: CustomScrollView(
                  key: const PageStorageKey('home_memory_constellation'),
                  controller: _constellationScroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    if (!_isLoading && _error == null && _hasContent)
                      ..._buildConstellation(showGraph: simulation.nodes.any((node) => !node.isFixed))
                    else
                      SliverFillRemaining(hasScrollBody: false, child: _buildGraphBody()),
                    const SliverToBoxAdapter(child: SizedBox(height: OmiSpacing.md)),
                  ],
                ),
              ),
      );
    }
    return _buildGraphBody();
  }

  Widget _buildGraphBody() {
    if (_isLoading) {
      return OmiLoadingState(label: context.l10n.loadingKnowledgeGraph);
    }

    if (_error != null) {
      return SafeArea(
        child: SingleChildScrollView(
          child: OmiErrorState(message: _error!, onRetry: _loadGraph),
        ),
      );
    }

    // Check if graph is effectively empty (only has user node or truly empty)
    final bool isEmpty = simulation.nodes.every((node) => node.isFixed);

    if (isEmpty) {
      final catalog = _graphData['catalog_nodes'] as List? ?? [];
      if (catalog.isNotEmpty) {
        return MemoryGraphCatalog(records: catalog, compact: widget.preview, loadMore: _loadMoreButton);
      }
      final emptyState = OmiEmptyState(
        icon: Icons.hub_outlined,
        title: context.l10n.noKnowledgeGraphYet,
        message: KnowledgeGraphApi.usesRecordingGraph
            ? (_recordingGraphMessage.isNotEmpty
                ? _recordingGraphMessage
                : _wikiLabel('新录音转录后会自动构图。历史录音可在详情的「更多」中生成。',
                    'New recordings are processed automatically. Build from earlier recordings in their Details menu.'))
            : context.l10n.knowledgeGraphWillBuildAutomatically,
        action: widget.preview
            ? null
            : (_loadMoreButton ??
                OmiButton.secondary(
                  label: context.l10n.refresh,
                  onPressed: _buildGraphFromMemories,
                  size: OmiButtonSize.compact,
                )),
      );
      if (!widget.embedded) {
        return SafeArea(child: emptyState);
      }
      // Scaled down to fit when embedded in the small Home card.
      return LayoutBuilder(
        builder: (context, constraints) => Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(width: constraints.maxWidth, child: emptyState),
          ),
        ),
      );
    }

    return _buildCanvas();
  }

  String _wikiLabel(String chinese, String english) =>
      Localizations.localeOf(context).languageCode == 'zh' ? chinese : english;

  Map<String, String> get _wikiGraphNodeLabels => {
        for (final node in simulation.nodes) node.id: node.label,
      };

  void _revealGraphNode(String id) {
    if (!mounted) return;
    if (!simulation.nodeMap.containsKey(id)) {
      OmiFeedback.info(context, context.l10n.couldNotLoadKnowledgeGraph);
      return;
    }
    _panX = 0;
    _panY = 0;
    _zoom = _baseZoom = _fittedZoom;
    _selectNode(id);
    if (_showWiki) {
      if (widget.onToggleDockWiki != null) {
        widget.onToggleDockWiki!.call();
      } else {
        setState(() => _localDockWiki = false);
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_constellationScroll.hasClients) return;
      _constellationScroll.jumpTo(_constellationScroll.position.minScrollExtent);
    });
  }

  String _nodeTypeLabel(String nodeType) => switch (nodeType) {
        'person' => _wikiLabel('人物', 'Person'),
        'place' => _wikiLabel('地点', 'Place'),
        'organization' => _wikiLabel('组织', 'Org'),
        'event' => _wikiLabel('项目', 'Project'),
        'thing' => _wikiLabel('物品', 'Thing'),
        _ => _wikiLabel('主题', 'Topic'),
      };

  List<Widget> _buildConstellation({required bool showGraph}) {
    final nodes = simulation.nodes.where((node) => !node.isFixed).toList();
    final selected = simulation.nodeMap[_selectedNodeId];
    final neighbors = <String>{
      if (selected != null)
        for (final edge in simulation.edges)
          if (edge.sourceId == selected.id) edge.targetId else if (edge.targetId == selected.id) edge.sourceId,
    };
    final light = OmiColors.active == OmiPalette.light;
    final catalog = (_graphData['catalog_nodes'] as List? ?? const []).whereType<Map>();
    final topics = [
      for (final node in nodes)
        if (node.memoryIds.isNotEmpty || node.recordings.isNotEmpty)
          (id: node.id, label: node.label, category: node.nodeType, ids: node.memoryIds, recordings: node.recordings),
      for (final record in catalog)
        if (record['id'] case final String id)
          (
            id: id,
            label: record['label'] as String,
            category: 'memory',
            ids: graphMemoryIds(record),
            recordings: graphRecordingSources(record)
          ),
    ];
    final memoryCount = {for (final item in topics) ...item.ids}.length;
    final recordingCount = {
      for (final node in nodes) ...node.recordings.map((source) => source.conversationId),
      for (final edge in simulation.edges) ...edge.recordings.map((source) => source.conversationId),
    }.length;
    final sourceSummary = switch ((recordingCount > 0, memoryCount > 0)) {
      (true, true) => _wikiLabel(
          '$recordingCount 条录音 · $memoryCount 条记忆 · ${nodes.length} 个主题',
          '$recordingCount recordings · $memoryCount memories · ${nodes.length} topics',
        ),
      (true, false) => _wikiLabel(
          '$recordingCount 条录音 · ${nodes.length} 个主题',
          '$recordingCount recordings · ${nodes.length} topics',
        ),
      _ => _wikiLabel(
          '$memoryCount 条记忆 · ${nodes.length} 个主题',
          '$memoryCount memories · ${nodes.length} topics',
        ),
    };
    final headerSummary = widget.onToggleDockWiki == null
        ? sourceSummary
        : _wikiLabel('${nodes.length} 节点 · ${simulation.edges.length} 连线',
            '${nodes.length} nodes · ${simulation.edges.length} links');
    final hasFailedRecordings = _graphCount('failed') > 0;
    return [
      if (_recordingGraphMessage.isNotEmpty)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.sm, OmiSpacing.md, 0),
          sliver: SliverToBoxAdapter(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.sm, vertical: OmiSpacing.xs),
              decoration: BoxDecoration(
                color: (hasFailedRecordings ? HmColors.warning : HmColors.primary).withValues(alpha: 0.12),
                borderRadius: OmiRadius.mdAll,
              ),
              child: Row(
                children: [
                  Icon(
                    hasFailedRecordings ? Icons.info_outline_rounded : Icons.auto_awesome_rounded,
                    size: 15,
                    color: hasFailedRecordings ? HmColors.warning : HmColors.recordingLink,
                  ),
                  const SizedBox(width: OmiSpacing.xs),
                  Expanded(
                    child: Text(
                      _recordingGraphMessage,
                      style: HmType.caption.copyWith(
                        color: hasFailedRecordings ? HmColors.recordingPeak : HmColors.textSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      if (showGraph)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.sm, OmiSpacing.md, 0),
          sliver: SliverToBoxAdapter(
            child: HmCard(
              corners: HmCard.radiusHero,
              color: light ? HmColors.glass : _ConstellationPalette.spaceDarkBase,
              padding: EdgeInsets.zero,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: light
                      ? const RadialGradient(
                          center: Alignment(0.0, -0.1),
                          radius: 0.95,
                          colors: [
                            Color(0x2882C0FF),
                            Color(0x1AFFCCB3),
                            Color(0xE0FFFFFF),
                          ],
                          stops: [0.0, 0.45, 1.0],
                        )
                      : const RadialGradient(
                          center: Alignment(0.0, -0.1),
                          radius: 0.95,
                          colors: [
                            _ConstellationPalette.spaceDarkSky,
                            _ConstellationPalette.spaceDarkPeach,
                            _ConstellationPalette.spaceDarkEdge,
                          ],
                          stops: [0.0, 0.45, 1.0],
                        ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: OmiSpacing.sm,
                        runSpacing: OmiSpacing.xs,
                        children: [
                          Text(
                            _wikiLabel('轻点任意星体查看记忆关联', 'Tap any star to explore links'),
                            style: HmType.caption.copyWith(fontSize: 11, color: HmColors.textSecondary),
                          ),
                          Text(
                            headerSummary,
                            semanticsLabel: sourceSummary == headerSummary ? null : '$headerSummary · $sourceSummary',
                            style: HmType.caption.copyWith(
                              fontSize: 10.5,
                              color: HmColors.textTertiary,
                              fontFeatures: HmType.recordingDigits,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: widget.onToggleDockWiki != null ? 236 : 272,
                      child: ClipRect(child: _buildCanvas()),
                    ),
                    Container(
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: HmColors.glassHairline, width: 0.5)),
                      ),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        child: Row(
                          spacing: 6,
                          children: [
                            for (final node in nodes)
                              OmiFilterChip(
                                label: node.label,
                                selected: selected?.id == node.id,
                                selectedFill: HmColors.text,
                                selectedInk: HmColors.card,
                                idleFill: HmColors.chipBg,
                                idleInk: HmColors.chipText,
                                onSelected: () => _selectNode(node.id),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      if (showGraph && selected != null)
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.md),
          sliver: SliverToBoxAdapter(
            child: HmCard(
              corners: HmCard.radiusLg,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                selected.label,
                                style: HmType.cardTitle.copyWith(fontSize: 15.5, fontWeight: FontWeight.w600),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: HmColors.chipBg,
                                borderRadius: OmiRadius.pillAll,
                              ),
                              child: Text(
                                _nodeTypeLabel(selected.nodeType),
                                style: HmType.caption.copyWith(fontSize: 10.5, color: HmColors.chipText),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        selected.recordings.isNotEmpty
                            ? _wikiLabel(
                                '${selected.recordings.length} 条来源', '${selected.recordings.length} sources')
                            : _wikiLabel('${selected.memoryIds.length} 条记忆', '${selected.memoryIds.length} memories'),
                        style: HmType.caption.copyWith(
                          fontSize: 11,
                          color: HmColors.textTertiary,
                          fontFeatures: HmType.recordingDigits,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final hasSources = selected.memoryIds.isNotEmpty || selected.recordings.isNotEmpty;
                      final singleRow =
                          constraints.maxWidth >= 290 && MediaQuery.textScalerOf(context).scale(1) <= 1.25;
                      final wikiButton = OmiButton(
                        key: const ValueKey('constellation_node_wiki_button'),
                        size: OmiButtonSize.compact,
                        expand: singleRow,
                        label: _wikiLabel('打开 Wiki 词条 →', 'Open Wiki →'),
                        colors: OmiButtonColors(background: HmColors.text, foreground: HmColors.card),
                        onPressed: () => routeToPage(
                          context,
                          WikiPageDetailPage(
                            topic: selected.label,
                            nodeId: selected.id,
                            fallbackNodeType: selected.nodeType,
                            graphNodeLabels: _wikiGraphNodeLabels,
                            onOpenGraphNode: _revealGraphNode,
                          ),
                        ),
                      );
                      final sourcesButton = hasSources
                          ? OmiButton.secondary(
                              size: OmiButtonSize.compact,
                              label: _wikiLabel('相关录音', 'Sources'),
                              onPressed: () => routeToPage(
                                context,
                                MemoryGraphSources(
                                  title: selected.label,
                                  ids: selected.memoryIds,
                                  recordings: selected.recordings,
                                ),
                              ),
                            )
                          : null;
                      final askButton = OmiButton.secondary(
                        size: OmiButtonSize.compact,
                        label: _wikiLabel('聊聊', 'Ask'),
                        onPressed: () => _askAboutNode(selected),
                      );
                      if (singleRow) {
                        return Row(
                          children: [
                            Expanded(child: wikiButton),
                            if (sourcesButton != null) ...[
                              const SizedBox(width: 8),
                              sourcesButton,
                            ],
                            const SizedBox(width: 6),
                            askButton,
                          ],
                        );
                      }
                      return Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          wikiButton,
                          if (sourcesButton != null) sourcesButton,
                          askButton,
                        ],
                      );
                    },
                  ),
                  Builder(
                    builder: (context) {
                      final visibleEdges = simulation.edges
                          .where((edge) =>
                              edge.recordings.isNotEmpty &&
                              (edge.sourceId == selected.id || edge.targetId == selected.id))
                          .toList();
                      final coveredNeighborIds = <String>{
                        for (final edge in visibleEdges)
                          edge.sourceId == selected.id ? edge.targetId : edge.sourceId,
                      };
                      final extraNeighbors = [
                        for (final id in neighbors)
                          if (!coveredNeighborIds.contains(id))
                            if (simulation.nodeMap[id] case final neighbor?) neighbor,
                      ];
                      if (visibleEdges.isEmpty && extraNeighbors.isEmpty) {
                        return const SizedBox.shrink();
                      }
                      final relationChips = <Widget>[
                        for (final edge in visibleEdges)
                          OmiFilterChip(
                            key: ValueKey('constellation_edge_${edge.sourceId}_${edge.targetId}_${edge.label}'),
                            label: '${edge.label} · '
                                '${simulation.nodeMap[edge.sourceId == selected.id ? edge.targetId : edge.sourceId]?.label ?? ''}',
                            icon: Icons.link_rounded,
                            iconSize: 12,
                            selected: false,
                            idleFill: HmColors.chipBg,
                            idleInk: HmColors.chipText,
                            onSelected: () {
                              final from = simulation.nodeMap[edge.sourceId]?.label ?? '';
                              final to = simulation.nodeMap[edge.targetId]?.label ?? '';
                              routeToPage(
                                context,
                                MemoryGraphSources(
                                  title: '$from · ${edge.label} · $to',
                                  ids: const [],
                                  recordings: edge.recordings,
                                ),
                              );
                            },
                          ),
                        for (final neighbor in extraNeighbors)
                          OmiFilterChip(
                            key: ValueKey('constellation_neighbor_${neighbor.id}'),
                            label: '[[${neighbor.label}]]',
                            selected: false,
                            idleFill: HmColors.chipBg,
                            idleInk: HmColors.accent,
                            onSelected: () => _selectNode(neighbor.id),
                          ),
                      ];
                      const initialCount = 4;
                      final shownChips =
                          _showAllNodeLinks ? relationChips : relationChips.take(initialCount);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 10),
                          Divider(height: 1, thickness: 0.5, color: HmColors.glassHairline),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              ...shownChips,
                              if (relationChips.length > initialCount)
                                OmiFilterChip(
                                  label: _showAllNodeLinks
                                      ? _wikiLabel('收起', 'Less')
                                      : _wikiLabel(
                                          '展开全部 (${relationChips.length})',
                                          'All (${relationChips.length})',
                                        ),
                                  selected: false,
                                  idleFill: HmColors.chipBg,
                                  idleInk: HmColors.accent,
                                  onSelected: () => setState(() => _showAllNodeLinks = !_showAllNodeLinks),
                                ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      if (_loadMoreButton case final button?)
        SliverPadding(
          padding: const EdgeInsets.all(OmiSpacing.md),
          sliver: SliverToBoxAdapter(child: button),
        ),
    ];
  }

  void _askAboutNode(GraphNode3D node) {
    routeToPage(
      context,
      ChatPage(
        standalone: true,
        standaloneTitle: AppBrand.name,
        initialDraft: _wikiLabel('请根据我的记忆梳理「${node.label}」。', 'Summarize “${node.label}” from my memories.'),
        initialChatContext: ChatPageContext(type: 'recap', mode: ChatRequestMode.memory, title: node.label),
      ),
    );
  }

  Widget _buildCanvas() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final selected = simulation.nodeMap[_selectedNodeId];
        _fitGraphToBounds(size);
        return Stack(
          children: [
            GestureDetector(
              onTapUp: (details) => _handleTap(details, Size(constraints.maxWidth, constraints.maxHeight)),
              onScaleStart: (details) {
                simulation.wake();
                _lastPanStart = details.focalPoint;
                _baseZoom = _zoom;
              },
              onScaleUpdate: (details) {
                if (_lastPanStart != null) {
                  final delta = details.focalPoint - _lastPanStart!;

                  if (details.pointerCount >= 2) {
                    _panX += delta.dx;
                    _panY += delta.dy;
                    if (details.scale != 1.0 || widget.constellation) {
                      _zoom = _baseZoom * details.scale;
                      _zoom = _zoom.clamp(0.05, 5.0);
                    }
                  } else {
                    _rotationY -= delta.dx * 0.005;
                    _rotationX += delta.dy * 0.005;
                  }

                  _lastPanStart = details.focalPoint;
                  _repaintNotifier.value++;
                }
              },
              onScaleEnd: (_) => _lastPanStart = null,
              child: RepaintBoundary(
                key: _graphKey,
                child: ValueListenableBuilder<int>(
                  valueListenable: _repaintNotifier,
                  builder: (context, _, __) {
                    return CustomPaint(
                      size: Size.infinite,
                      painter: GraphPainter3D(
                        nodes: simulation.nodes,
                        edges: simulation.edges,
                        nodeMap: simulation.nodeMap,
                        rotationX: _rotationX,
                        rotationY: _rotationY,
                        panX: _panX,
                        panY: _panY,
                        zoom: _zoom,
                        constellation: widget.constellation,
                        selectedNodeId: _selectedNodeId,
                        highlightedNodeIds: _highlightedNodeIds,
                      ),
                    );
                  },
                ),
              ),
            ),
            if (widget.constellation)
              PositionedDirectional(
                end: OmiSpacing.sm,
                bottom: OmiSpacing.sm,
                child: _buildZoomControls(),
              ),
            if (!widget.constellation &&
                !widget.preview &&
                selected != null &&
                (selected.memoryIds.isNotEmpty || selected.recordings.isNotEmpty))
              PositionedDirectional(
                start: OmiSpacing.md,
                end: OmiSpacing.md,
                bottom: OmiSpacing.md,
                child: SafeArea(
                  child: OmiButton.secondary(
                    label: selected.label,
                    onPressed: () => routeToPage(
                      context,
                      MemoryGraphSources(
                          title: selected.label, ids: selected.memoryIds, recordings: selected.recordings),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildZoomControls() => ValueListenableBuilder<int>(
        valueListenable: _repaintNotifier,
        builder: (context, _, __) => Container(
          constraints: const BoxConstraints(minHeight: 32),
          padding: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(
            color: OmiColors.active == OmiPalette.light ? HmColors.glassStrong : _ConstellationPalette.zoomPillBg,
            borderRadius: OmiRadius.pillAll,
            border: Border.all(
              color: OmiColors.active == OmiPalette.light ? HmColors.glassBorder : HmColors.cardBorder,
              width: 0.8,
            ),
            boxShadow: HmColors.cardShadowForTheme,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              InkResponse(
                onTap: _zoom > .05 ? () => _adjustZoom(_zoom / 1.25) : null,
                radius: 20,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                  child: Icon(
                    Icons.remove_rounded,
                    size: 14,
                    color: _zoom > .05 ? HmColors.textSecondary : HmColors.textTertiary,
                  ),
                ),
              ),
              GestureDetector(
                onTap: () => _adjustZoom(_fittedZoom, reset: true),
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 7),
                  child: Text(
                    '${(_zoom / _fittedZoom).toStringAsFixed(1)}×',
                    style: HmType.caption.copyWith(
                      fontSize: 10.5,
                      color: HmColors.text,
                      fontWeight: FontWeight.w600,
                      fontFeatures: HmType.recordingDigits,
                    ),
                  ),
                ),
              ),
              InkResponse(
                onTap: _zoom < 5 ? () => _adjustZoom(_zoom * 1.25) : null,
                radius: 20,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                  child: Icon(
                    Icons.add_rounded,
                    size: 14,
                    color: _zoom < 5 ? HmColors.textSecondary : HmColors.textTertiary,
                  ),
                ),
              ),
            ],
          ),
        ),
      );

  void _adjustZoom(double zoom, {bool reset = false}) {
    if (reset) {
      _panX = 0;
      _panY = 0;
      _rotationX = 0;
      _rotationY = 0;
    }
    _zoom = zoom.clamp(.05, 5);
    _repaintNotifier.value++;
  }

  void _handleTap(TapUpDetails details, Size size) {
    // 1. CLEAR SELECTION if background tapped (default)
    String? hitNodeId;

    // 2. HIT TEST
    final centerX = size.width / 2;
    final centerY = size.height / 2;
    final cosY = cos(_rotationY);
    final sinY = sin(_rotationY);
    final cosX = cos(_rotationX);
    final sinX = sin(_rotationX);

    // Sort nodes by depth (z) to hit the front-most one, similar to painter
    // Actually painter sorts by Z, but for hit test we can just check distance in 2D
    // But front nodes should block back nodes?
    // For simplicity, we just find the closest node to the tap within a radius.
    // If overlapping, maybe closest Z wins? Let's just do simple radius check.

    double minDist = 30.0; // Hit radius
    _ProjectedNode? closestHit;

    for (var node in simulation.nodes) {
      // Manual Projection
      final px = node.position.x;
      final py = node.position.y;
      final pz = node.position.z;
      final x1 = px * cosY - pz * sinY;
      final z1 = px * sinY + pz * cosY;
      final y2 = py * cosX - z1 * sinX;
      final z2 = py * sinX + z1 * cosX;
      const cameraZ = 1500.0;

      if (cameraZ - z2 <= 0) continue; // Behind camera

      final perspective = (cameraZ / (cameraZ - z2)) * _zoom;
      final projX = centerX + x1 * perspective + _panX;
      final projY = centerY + y2 * perspective + _panY;

      final dist = (Offset(projX, projY) - details.localPosition).distance;

      // Dynamic radius based on scale, matching visible clamped star sizes.
      final radius = widget.constellation ? (node.radius * perspective).clamp(5.0, 16.0) : 12.0 * perspective;
      // Give it a bit of padding for easier tapping
      final hitThreshold = max(radius * 1.8, 24.0);

      if (dist < hitThreshold && dist < minDist) {
        minDist = dist;
        // Store simplified projected info for z-check if needed, but simple min dist is okay for sparse graphs
        closestHit = _ProjectedNode(node: node, x: projX, y: projY, z: z2, scale: perspective, alpha: 1.0);
      }
    }

    if (closestHit != null) {
      hitNodeId = closestHit.node.id;
    }

    if (widget.constellation && (hitNodeId == null || hitNodeId == _selectedNodeId)) return;
    if (hitNodeId == _selectedNodeId && hitNodeId != null) {
      hitNodeId = null;
    }

    _selectNode(hitNodeId);
  }

  void _selectNode(String? hitNodeId) {
    setState(() => _highlightNode(hitNodeId));
    if (simulation.nodeMap[hitNodeId] case final node?) {
      PlatformManager.instance.analytics.brainMapNodeClicked(node.id, node.label, node.nodeType);
    }
  }

  void _highlightNode(String? id) {
    _selectedNodeId = id;
    _showAllNodeLinks = false;
    _highlightedNodeIds.clear();
    final center = simulation.nodeMap[id];
    if (center == null) return;
    final neighbors = <String>{};
    for (final edge in simulation.edges) {
      if (edge.sourceId == id) neighbors.add(edge.targetId);
      if (edge.targetId == id) neighbors.add(edge.sourceId);
    }
    final nearest = neighbors.map((neighbor) => simulation.nodeMap[neighbor]).nonNulls.toList()
      ..sort((a, b) => _distSq(center.position, a.position).compareTo(_distSq(center.position, b.position)));
    _highlightedNodeIds.add(center.id);
    _highlightedNodeIds.addAll(nearest.take(4).map((node) => node.id));
  }

  double _distSq(v.Vector3 a, v.Vector3 b) {
    final dx = a.x - b.x;
    final dy = a.y - b.y;
    final dz = a.z - b.z;
    return dx * dx + dy * dy + dz * dz;
  }
}

class GraphPainter3D extends CustomPainter {
  final List<GraphNode3D> nodes;
  final List<GraphEdge3D> edges;
  final Map<String, GraphNode3D> nodeMap;
  final double rotationX;
  final double rotationY;
  final double panX;
  final double panY;
  final double zoom;
  final bool screenshotMode;
  final bool constellation;
  final String? selectedNodeId;
  final Set<String> highlightedNodeIds;

  final Paint _edgePaint = Paint()..strokeCap = StrokeCap.round;
  final Paint _nodePaint = Paint();
  final Paint _ringPaint = Paint()..style = PaintingStyle.stroke;

  GraphPainter3D({
    required this.nodes,
    required this.edges,
    required this.nodeMap,
    required this.rotationX,
    required this.rotationY,
    required this.panX,
    required this.panY,
    required this.zoom,
    this.screenshotMode = false,
    this.constellation = false,
    this.selectedNodeId,
    this.highlightedNodeIds = const {},
  });

  static String _compactLabel(String text, int maxChars) {
    final trimmed = text.trim();
    if (trimmed.runes.length <= maxChars) return trimmed;
    return '${String.fromCharCodes(trimmed.runes.take(maxChars - 1))}…';
  }

  void _paintConstellationAtmosphere(Canvas canvas, Size size, double centerX, double centerY) {
    final focusCenter = Offset(centerX + panX * 0.25, centerY + panY * 0.25);
    final nebulaRadius = max(size.width, size.height) * 0.68;

    // Soft teal-blue nebula glow behind the starfield.
    final primaryNebula = Paint()
      ..shader = ui.Gradient.radial(
        focusCenter + Offset(-size.width * 0.12, -size.height * 0.08),
        nebulaRadius,
        [
          _ConstellationPalette.concept.withValues(alpha: 0.16),
          _ConstellationPalette.nebulaBlue.withValues(alpha: 0.07),
          Colors.transparent,
        ],
        [0.0, 0.48, 1.0],
      );
    canvas.drawRect(Offset.zero & size, primaryNebula);

    // Subtle secondary indigo-violet glow for depth.
    final secondaryNebula = Paint()
      ..shader = ui.Gradient.radial(
        focusCenter + Offset(size.width * 0.2, size.height * 0.16),
        nebulaRadius * 0.72,
        [
          _ConstellationPalette.nebulaViolet.withValues(alpha: 0.11),
          Colors.transparent,
        ],
        [0.0, 1.0],
      );
    canvas.drawRect(Offset.zero & size, secondaryNebula);

    // Delicate orbital rings give spatial orientation when rotating in 3D.
    final orbitPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..color = Colors.white.withValues(alpha: 0.06);
    final orbitCenter = Offset(centerX + panX * 0.35, centerY + panY * 0.35);
    final minSide = min(size.width, size.height);
    canvas.drawCircle(orbitCenter, minSide * 0.26, orbitPaint);
    canvas.drawCircle(orbitCenter, minSide * 0.44, orbitPaint);

    _paintStars(canvas, size, Colors.white);
  }

  void _paintStars(Canvas canvas, Size size, Color ink) {
    // Deterministic background micro-stars (zero per-frame flicker).
    final starPaint = Paint();
    for (int i = 0; i < 28; i++) {
      final sx = (((i * 97 + 17) % 100) / 100.0) * size.width;
      final sy = (((i * 53 + 29) % 100) / 100.0) * size.height;
      final sr = (i % 3 == 0) ? 1.2 : 0.75;
      starPaint.color = ink.withValues(alpha: 0.12 + (i % 4) * 0.05);
      canvas.drawCircle(Offset(sx, sy), sr, starPaint);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final centerX = size.width / 2;
    final centerY = size.height / 2;

    final light = OmiColors.active == OmiPalette.light;
    if (constellation && light) {
      _paintStars(canvas, size, HmColors.textSecondary);
    } else if (constellation) {
      _paintConstellationAtmosphere(canvas, size, centerX, centerY);
    }

    final cosY = cos(rotationY);
    final sinY = sin(rotationY);
    final cosX = cos(rotationX);
    final sinX = sin(rotationX);

    final degree = <String, int>{};
    for (final edge in edges) {
      degree[edge.sourceId] = (degree[edge.sourceId] ?? 0) + 1;
      degree[edge.targetId] = (degree[edge.targetId] ?? 0) + 1;
    }

    final hasHighlight = highlightedNodeIds.isNotEmpty;

    final projectedNodes = <_ProjectedNode>[];
    final projectedMap = <String, _ProjectedNode>{};

    for (var node in nodes) {
      final px = node.position.x;
      final py = node.position.y;
      final pz = node.position.z;

      final x1 = px * cosY - pz * sinY;
      final z1 = px * sinY + pz * cosY;

      final y2 = py * cosX - z1 * sinX;
      final z2 = py * sinX + z1 * cosX;

      const cameraZ = 1500.0;
      if (cameraZ - z2 <= 10.0) continue;
      final perspective = (cameraZ / (cameraZ - z2)) * zoom;

      final projectedX = centerX + x1 * perspective + panX;
      final projectedY = centerY + y2 * perspective + panY;

      final depthAlpha = (1.0 + (z2 / 2500.0)).clamp(0.25, 1.0);
      final isSelected = node.id == selectedNodeId;
      final isHighlighted = highlightedNodeIds.contains(node.id);

      double finalAlpha;
      if (constellation) {
        if (isSelected) {
          finalAlpha = 1.0;
        } else if (isHighlighted) {
          finalAlpha = 0.95;
        } else if (hasHighlight) {
          finalAlpha = (0.38 + depthAlpha * 0.22).clamp(0.38, 0.60);
        } else {
          finalAlpha = (0.68 + depthAlpha * 0.32).clamp(0.68, 1.0);
        }
      } else {
        finalAlpha = depthAlpha;
        if (hasHighlight && !isHighlighted) {
          finalAlpha *= 0.22;
        }
      }

      final proj = _ProjectedNode(
        node: node,
        x: projectedX,
        y: projectedY,
        z: z2,
        scale: perspective,
        alpha: finalAlpha,
      );

      projectedNodes.add(proj);
      projectedMap[node.id] = proj;
    }

    projectedNodes.sort((a, b) => a.z.compareTo(b.z));

    final highlightedEdgeLabels = <(Offset, String)>[];

    for (var edge in edges) {
      final p1 = projectedMap[edge.sourceId];
      final p2 = projectedMap[edge.targetId];
      if (p1 == null || p2 == null) continue;

      final avgScale = (p1.scale + p2.scale) / 2;
      final isHighlightedEdge =
          highlightedNodeIds.contains(edge.sourceId) && highlightedNodeIds.contains(edge.targetId);
      final isDimmed = hasHighlight && !isHighlightedEdge;

      if (constellation) {
        final ctrlX = (p1.x + p2.x) / 2 - (p2.y - p1.y) * 0.14;
        final ctrlY = (p1.y + p2.y) / 2 + (p2.x - p1.x) * 0.12;
        final curve = Path()
          ..moveTo(p1.x, p1.y)
          ..quadraticBezierTo(ctrlX, ctrlY, p2.x, p2.y);
        _edgePaint.style = PaintingStyle.stroke;

        if (light) {
          final direct = edge.sourceId == selectedNodeId || edge.targetId == selectedNodeId;
          _edgePaint
            ..color = direct
                ? HmColors.accent.withValues(alpha: 0.65)
                : HmColors.textTertiary.withValues(alpha: isDimmed ? 0.16 : 0.28)
            ..strokeWidth = direct ? 1.6 : 1.0;
          canvas.drawPath(curve, _edgePaint);
        } else if (isHighlightedEdge) {
          // Soft outer luminous glow along active constellation link.
          _edgePaint
            ..color = _ConstellationPalette.concept.withValues(alpha: 0.24)
            ..strokeWidth = (5.2 * avgScale).clamp(4.4, 7.0);
          canvas.drawPath(curve, _edgePaint);

          _edgePaint
            ..color = _ConstellationPalette.zoomPillInk.withValues(alpha: 0.92)
            ..strokeWidth = (2.2 * avgScale).clamp(1.8, 3.0);
          canvas.drawPath(curve, _edgePaint);

          if (edge.label.isNotEmpty) {
            // Exact midpoint on quadratic Bezier: 0.25*P0 + 0.5*C + 0.25*P1.
            final mid = Offset(
              0.25 * p1.x + 0.5 * ctrlX + 0.25 * p2.x,
              0.25 * p1.y + 0.5 * ctrlY + 0.25 * p2.y,
            );
            highlightedEdgeLabels.add((mid, edge.label));
          }
        } else {
          _edgePaint
            ..color = _ConstellationPalette.dimLink.withValues(alpha: isDimmed ? 0.20 : 0.34)
            ..strokeWidth = (1.15 * avgScale).clamp(0.95, 1.6);
          canvas.drawPath(curve, _edgePaint);
        }
      } else {
        final baseAlpha = ((p1.alpha + p2.alpha) / 2.0 * (light ? 0.36 : 0.22)).clamp(0.0, 1.0);
        if (!isHighlightedEdge && baseAlpha < 0.04) continue;

        _edgePaint.style = PaintingStyle.stroke;
        _edgePaint.strokeWidth = (isHighlightedEdge ? 1.8 * avgScale : 0.95 * avgScale).clamp(0.85, 2.6);
        if (isDimmed) {
          _edgePaint.color = (light ? OmiColors.border : Colors.white).withValues(alpha: baseAlpha * 0.25);
        } else if (isHighlightedEdge) {
          _edgePaint.color = (light ? OmiColors.accent : Colors.white).withValues(alpha: max(baseAlpha, 0.85));
        } else {
          _edgePaint.color = (light ? OmiColors.border : Colors.white).withValues(alpha: baseAlpha);
        }
        canvas.drawLine(Offset(p1.x, p1.y), Offset(p2.x, p2.y), _edgePaint);

        if (edge.label.isNotEmpty && (isHighlightedEdge || (avgScale > 0.6 && baseAlpha > 0.12 && !isDimmed))) {
          final midX = (p1.x + p2.x) / 2;
          final midY = (p1.y + p2.y) / 2;
          final textSpan = TextSpan(
            text: edge.label,
            style: TextStyle(
              color: (light ? OmiColors.textPrimary : Colors.white70).withValues(alpha: isHighlightedEdge ? 0.95 : 0.8),
              fontSize: (9 * avgScale).clamp(8.5, 11.5),
            ),
          );
          final tp = TextPainter(text: textSpan, textDirection: TextDirection.ltr)..layout();
          if (light) {
            final labelRect =
                Rect.fromCenter(center: Offset(midX, midY - 8), width: tp.width + 8, height: tp.height + 4);
            canvas.drawRRect(
              RRect.fromRectAndRadius(labelRect, const Radius.circular(4)),
              Paint()..color = OmiColors.surface1.withValues(alpha: 0.90),
            );
          }
          tp.paint(canvas, Offset(midX - tp.width / 2, midY - tp.height / 2 - 8));
        }
      }
    }

    final readableOverview = !constellation && nodes.length <= 20 && zoom < 0.7;
    final radiiById = <String, double>{};

    // Draw all nodes back-to-front so foreground stars overlap background ones cleanly.
    for (var p in projectedNodes) {
      final node = p.node;
      final centerOffset = Offset(p.x, p.y);
      final isSelected = node.id == selectedNodeId;
      final isHighlighted = highlightedNodeIds.contains(node.id);
      final deg = degree[node.id] ?? 0;
      final degBoost = min(deg * 0.9, 4.5);

      final double radius;
      if (constellation) {
        final scaled = (node.radius + degBoost) * p.scale;
        if (light) {
          radius = isSelected ? 8.5 : (isHighlighted ? 6.5 : (scaled * .52).clamp(4.5, 6.2));
        } else if (isSelected) {
          radius = scaled.clamp(9.5, 16.5);
        } else if (isHighlighted) {
          radius = scaled.clamp(6.8, 13.0);
        } else if (node.isFixed) {
          radius = scaled.clamp(7.5, 13.5);
        } else {
          radius = (scaled + degBoost * 0.35).clamp(4.2, 10.5);
        }
      } else {
        radius =
            (readableOverview || light) ? max(isHighlighted ? 5.5 : 4.0, node.radius * p.scale) : node.radius * p.scale;
      }
      radiiById[node.id] = radius;

      if (radius < 0.5) continue;

      if (constellation) {
        if (light) {
          if (isSelected) {
            final halo = radius + 10.0;
            _nodePaint.shader = ui.Gradient.radial(centerOffset, halo, [
              HmColors.accent.withValues(alpha: 0.24),
              HmColors.accent.withValues(alpha: 0.0),
            ]);
            canvas.drawCircle(centerOffset, halo, _nodePaint);
            _nodePaint.shader = null;
            canvas.drawCircle(centerOffset, radius, Paint()..color = HmColors.accent);
            _ringPaint
              ..color = Colors.white.withValues(alpha: 0.92)
              ..strokeWidth = 1.6;
            canvas.drawCircle(centerOffset, radius, _ringPaint);
          } else {
            canvas.drawCircle(
              centerOffset,
              radius,
              Paint()..color = HmColors.glassStrong.withValues(alpha: p.alpha.clamp(0.65, 0.96)),
            );
            _ringPaint
              ..color = isHighlighted
                  ? HmColors.accent.withValues(alpha: 0.45)
                  : HmColors.textTertiary.withValues(alpha: 0.35)
              ..strokeWidth = isHighlighted ? 1.4 : 1.1;
            canvas.drawCircle(centerOffset, radius, _ringPaint);
          }
          continue;
        }
        // Luminous radial star glow.
        final glowRadius = radius * (isSelected ? 3.2 : (isHighlighted ? 2.6 : 2.1));
        _nodePaint.shader = ui.Gradient.radial(
          centerOffset,
          glowRadius,
          [
            node.baseColor.withValues(alpha: p.alpha * (isSelected ? 0.50 : (isHighlighted ? 0.36 : 0.24))),
            node.baseColor.withValues(alpha: 0.0),
          ],
          [0.0, 1.0],
        );
        canvas.drawCircle(centerOffset, glowRadius, _nodePaint);
        _nodePaint.shader = null;

        if (isSelected) {
          _ringPaint
            ..color = node.baseColor.withValues(alpha: 0.42)
            ..strokeWidth = 1.4;
          canvas.drawCircle(centerOffset, radius + 8.5, _ringPaint);

          _ringPaint
            ..color = Colors.white.withValues(alpha: 0.94)
            ..strokeWidth = 1.8;
          canvas.drawCircle(centerOffset, radius + 3.8, _ringPaint);
        } else if (isHighlighted) {
          _ringPaint
            ..color = node.baseColor.withValues(alpha: 0.60)
            ..strokeWidth = 1.2;
          canvas.drawCircle(centerOffset, radius + 2.8, _ringPaint);
        }

        // Crisp star core with bright center highlight.
        _nodePaint.shader = ui.Gradient.radial(
          centerOffset + Offset(-radius * 0.25, -radius * 0.25),
          radius * 1.15,
          [
            Colors.white.withValues(alpha: (p.alpha * (isSelected ? 1.0 : 0.92)).clamp(0.0, 1.0)),
            Color.lerp(Colors.white, node.baseColor, 0.45)!.withValues(alpha: p.alpha),
            node.baseColor.withValues(alpha: p.alpha),
          ],
          [0.0, 0.35, 1.0],
        );
        canvas.drawCircle(centerOffset, radius, _nodePaint);
        _nodePaint.shader = null;
      } else {
        if (radius > 3) {
          _ringPaint.color = node.baseColor.withValues(alpha: p.alpha * 0.3);
          _ringPaint.strokeWidth = (1.5 * p.scale).clamp(0.9, 2.0);
          canvas.drawCircle(centerOffset, radius * 1.8, _ringPaint);

          _ringPaint.color = node.baseColor.withValues(alpha: p.alpha * 0.15);
          _ringPaint.strokeWidth = (1.0 * p.scale).clamp(0.7, 1.5);
          canvas.drawCircle(centerOffset, radius * 2.5, _ringPaint);
        }

        final gradient = ui.Gradient.radial(
          centerOffset + Offset(-radius * 0.25, -radius * 0.25),
          radius * 1.2,
          [
            (light ? node.baseColor : Colors.white).withValues(alpha: p.alpha * 0.9),
            Color.lerp(light ? node.baseColor : Colors.white, node.baseColor, 0.5)!.withValues(alpha: p.alpha),
            node.baseColor.withValues(alpha: p.alpha),
          ],
          [0.0, 0.3, 1.0],
        );
        _nodePaint.shader = gradient;
        canvas.drawCircle(centerOffset, radius, _nodePaint);
        _nodePaint.shader = null;
      }
    }

    // Reserve bottom-right zoom pill area in constellation mode so labels never hide under it.
    final placedLabels = <Rect>[
      if (constellation) Rect.fromLTWH(size.width - 120, size.height - 44, 120, 44),
    ];

    if (constellation) {
      // Rank label candidates: selected > highlighted neighbors > hubs & foreground nodes.
      final labelCandidates = List<_ProjectedNode>.from(projectedNodes)
        ..sort((a, b) {
          int tier(_ProjectedNode p) {
            if (p.node.id == selectedNodeId) return 3;
            if (highlightedNodeIds.contains(p.node.id)) return 2;
            if (p.node.isFixed) return 1;
            return 0;
          }

          final byTier = tier(b).compareTo(tier(a));
          if (byTier != 0) return byTier;
          final byDegree = (degree[b.node.id] ?? 0).compareTo(degree[a.node.id] ?? 0);
          if (byDegree != 0) return byDegree;
          return b.z.compareTo(a.z);
        });

      final maxLabels = screenshotMode ? nodes.length : (12 + (zoom * 14).round()).clamp(12, 26);
      var drawnLabels = 0;

      for (final p in labelCandidates) {
        final node = p.node;
        if (node.label.trim().isEmpty) continue;
        final isSelected = node.id == selectedNodeId;
        final isHighlighted = highlightedNodeIds.contains(node.id);
        if (!isSelected && !isHighlighted && drawnLabels >= maxLabels) continue;

        final radius = radiiById[node.id] ?? 5.0;
        final centerOffset = Offset(p.x, p.y);
        final displayLabel = isSelected
            ? _compactLabel(node.label, 14)
            : (isHighlighted ? _compactLabel(node.label, 10) : _compactLabel(node.label, 8));

        final textSpan = TextSpan(
          text: displayLabel,
          style: TextStyle(
            color: HmColors.text.withValues(alpha: isSelected ? 1.0 : (isHighlighted ? 0.88 : 0.62)),
            fontSize: isSelected ? 12.5 : (isHighlighted ? 11.2 : 10.2),
            fontWeight: isSelected ? FontWeight.w700 : (isHighlighted ? FontWeight.w600 : FontWeight.w500),
            height: 1.15,
          ),
        );
        final tp = TextPainter(text: textSpan, textDirection: TextDirection.ltr)..layout();
        final padH = isSelected ? 7.0 : 5.5;
        final padV = isSelected ? 3.5 : 2.5;
        final pillW = tp.width + padH * 2;
        final pillH = tp.height + padV * 2;
        final gap = isSelected ? 7.0 : 4.5;

        Rect? chosenPill;
        for (final pillRect in [
          Rect.fromLTWH(centerOffset.dx - pillW / 2, centerOffset.dy + radius + gap, pillW, pillH),
          Rect.fromLTWH(centerOffset.dx - pillW / 2, centerOffset.dy - radius - gap - pillH, pillW, pillH),
          Rect.fromLTWH(centerOffset.dx + radius + gap, centerOffset.dy - pillH / 2, pillW, pillH),
          Rect.fromLTWH(centerOffset.dx - radius - gap - pillW, centerOffset.dy - pillH / 2, pillW, pillH),
        ]) {
          if (pillRect.left >= 4 &&
              pillRect.right <= size.width - 4 &&
              pillRect.top >= 4 &&
              pillRect.bottom <= size.height - 4 &&
              !placedLabels.any((placed) => placed.overlaps(pillRect.inflate(2.5)))) {
            chosenPill = pillRect;
            break;
          }
        }
        // Always show the selected node's label clamped inside the viewport even if crowded.
        if (chosenPill == null && isSelected) {
          final clampedX = (centerOffset.dx - pillW / 2).clamp(4.0, max(4.0, size.width - pillW - 4)).toDouble();
          final clampedY = (centerOffset.dy + radius + gap).clamp(4.0, max(4.0, size.height - pillH - 4)).toDouble();
          chosenPill = Rect.fromLTWH(clampedX, clampedY, pillW, pillH);
        }
        if (chosenPill == null) continue;

        placedLabels.add(chosenPill);
        drawnLabels++;

        final rrect = RRect.fromRectAndRadius(chosenPill, Radius.circular(isSelected ? 8 : 6));
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = light
                ? HmColors.card.withValues(alpha: isSelected ? .95 : .75)
                : isSelected
                    ? _ConstellationPalette.labelSelectedBg
                    : (isHighlighted ? _ConstellationPalette.labelHighlightedBg : _ConstellationPalette.labelDefaultBg),
        );
        if (isSelected || (!light && isHighlighted)) {
          canvas.drawRRect(
            rrect,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = isSelected ? 1.0 : 0.7
              ..color = light
                  ? HmColors.accent.withValues(alpha: 0.45)
                  : node.baseColor.withValues(alpha: isSelected ? 0.85 : 0.45),
          );
        }
        tp.paint(canvas, Offset(chosenPill.left + padH, chosenPill.top + padV));
      }

      // Draw concise relationship pills on highlighted constellation edges if space permits.
      const double edgeLabelFontSize = 9.8;
      for (final (mid, label) in highlightedEdgeLabels) {
        final tp = TextPainter(
          text: TextSpan(
            text: _compactLabel(label, 8),
            style: const TextStyle(
              color: _ConstellationPalette.edgePillInk,
              fontSize: edgeLabelFontSize,
              fontWeight: FontWeight.w500,
              height: 1.1,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final pill = Rect.fromCenter(center: mid, width: tp.width + 10, height: tp.height + 4);
        if (pill.left < 4 ||
            pill.right > size.width - 4 ||
            pill.top < 4 ||
            pill.bottom > size.height - 4 ||
            placedLabels.any((placed) => placed.overlaps(pill.inflate(2)))) {
          continue;
        }
        placedLabels.add(pill);
        final rrect = RRect.fromRectAndRadius(pill, const Radius.circular(6));
        canvas.drawRRect(rrect, Paint()..color = _ConstellationPalette.edgePillBg);
        canvas.drawRRect(
          rrect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.6
            ..color = _ConstellationPalette.concept.withValues(alpha: 0.42),
        );
        tp.paint(canvas, Offset(pill.left + 5, pill.top + 2));
      }
      return;
    }

    for (var p in projectedNodes) {
      final node = p.node;
      final centerOffset = Offset(p.x, p.y);
      final radius = radiiById[node.id] ?? 0.0;
      if (radius < 0.5) continue;

      final showLabel = screenshotMode ||
          (readableOverview && p.alpha > 0.2) ||
          (highlightedNodeIds.contains(node.id) && p.alpha > 0.3) ||
          (p.scale > 0.7 && p.alpha > 0.5 && radius > 4);
      if (showLabel) {
        final textSpan = TextSpan(
          text: node.label,
          style: TextStyle(
            color: (light ? OmiColors.textPrimary : Colors.white).withValues(
              alpha: screenshotMode ? 0.95 : (readableOverview ? max(0.8, p.alpha) : p.alpha) * 0.9,
            ),
            fontSize: screenshotMode ? 11.0 : (readableOverview ? 12.0 : (10 * p.scale).clamp(9, 14)),
            fontWeight: FontWeight.w600,
          ),
        );
        final tp = TextPainter(text: textSpan, textDirection: TextDirection.ltr);
        tp.layout();
        var labelOffset = centerOffset + Offset(-tp.width / 2, radius + 3);
        if (readableOverview) {
          // A fitted small graph must remain readable without labels colliding
          // near the owner node. Keep these choices in screen coordinates.
          Offset? available;
          for (final candidate in [
            labelOffset,
            centerOffset + Offset(-tp.width / 2, -radius - tp.height - 3),
            centerOffset + Offset(radius + 6, -tp.height / 2),
            centerOffset + Offset(-radius - tp.width - 6, -tp.height / 2),
          ]) {
            final rect = candidate & tp.size;
            if (rect.left >= 0 &&
                rect.right <= size.width &&
                rect.top >= 0 &&
                rect.bottom <= size.height &&
                !placedLabels.any((placed) => placed.overlaps(rect.inflate(2)))) {
              available = candidate;
              placedLabels.add(rect);
              break;
            }
          }
          if (available == null) continue;
          labelOffset = available;
        }
        if (light) {
          final labelRect = Rect.fromLTWH(
            labelOffset.dx - 4,
            labelOffset.dy - 3,
            tp.width + 8,
            tp.height + 6,
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(labelRect, const Radius.circular(4)),
            Paint()..color = OmiColors.surface1.withValues(alpha: 0.92),
          );
        }
        tp.paint(canvas, labelOffset);
      }
    }
  }

  @override
  bool shouldRepaint(covariant GraphPainter3D oldDelegate) => true;
}

class _ProjectedNode {
  final GraphNode3D node;
  final double x;
  final double y;
  final double z;
  final double scale;
  final double alpha;

  _ProjectedNode({
    required this.node,
    required this.x,
    required this.y,
    required this.z,
    required this.scale,
    required this.alpha,
  });
}

/// The preview card's loading state: a faint, static node-and-edge sketch at the card's size. It
/// pulses gently a few times (not at all under Reduce Motion) and then rests, so a slow load does
/// not animate forever.
class MemoryGraphSkeleton extends StatefulWidget {
  const MemoryGraphSkeleton({super.key});

  @override
  State<MemoryGraphSkeleton> createState() => _MemoryGraphSkeletonState();
}

class _MemoryGraphSkeletonState extends State<MemoryGraphSkeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
    value: 1,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = OmiMotion.of(context).standard == Duration.zero;
    if (reduce) {
      _pulse.stop();
      _pulse.value = 1;
    } else if (!_started) {
      _started = true;
      _pulse.repeat(min: 0.55, max: 1, reverse: true, count: 6);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _pulse,
      child: CustomPaint(
        size: Size.infinite,
        painter: _GraphSkeletonPainter(node: OmiColors.surface3, edge: OmiColors.border),
      ),
    );
  }
}

class _GraphSkeletonPainter extends CustomPainter {
  _GraphSkeletonPainter({required this.node, required this.edge});

  final Color node;
  final Color edge;

  // Positions as fractions of the card, and radii in logical pixels: a hub with a few clusters.
  static const _nodes = <(double, double, double)>[
    (0.50, 0.50, 9),
    (0.30, 0.32, 6),
    (0.68, 0.28, 6),
    (0.72, 0.68, 7),
    (0.32, 0.72, 5),
    (0.16, 0.50, 4),
    (0.86, 0.46, 4),
    (0.52, 0.16, 4),
    (0.55, 0.84, 4),
  ];
  static const _edges = <(int, int)>[(0, 1), (0, 2), (0, 3), (0, 4), (1, 5), (2, 7), (3, 6), (3, 8), (4, 5), (1, 7)];

  @override
  void paint(Canvas canvas, Size size) {
    Offset at(int i) => Offset(_nodes[i].$1 * size.width, _nodes[i].$2 * size.height);
    final edgePaint = Paint()
      ..color = edge
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    for (final (a, b) in _edges) {
      canvas.drawLine(at(a), at(b), edgePaint);
    }
    final nodePaint = Paint()..color = node;
    for (var i = 0; i < _nodes.length; i++) {
      canvas.drawCircle(at(i), _nodes[i].$3, nodePaint);
    }
  }

  @override
  bool shouldRepaint(_GraphSkeletonPainter old) => old.node != node || old.edge != edge;
}
