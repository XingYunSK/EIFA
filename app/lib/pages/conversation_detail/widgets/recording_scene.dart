import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:omi/backend/http/api/conversations.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/pages/conversation_detail/maps_util.dart';
import 'package:omi/pages/memories/widgets/memory_graph_sources.dart';
import 'package:omi/services/ios_map_snapshot.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/other/temp.dart';

class RecordingScene extends StatefulWidget {
  const RecordingScene({super.key, required this.conversation, this.onOpenMap});

  final ServerConversation conversation;
  final void Function(double latitude, double longitude)? onOpenMap;

  @override
  State<RecordingScene> createState() => _RecordingSceneState();
}

class _RecordingSceneState extends State<RecordingScene> {
  late var _scene = getConversationScene(widget.conversation.id);
  bool _saving = false;
  String? _resolvedAddress;
  String? _requestedGeocodeKey;

  @override
  void didUpdateWidget(covariant RecordingScene oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldGeo = oldWidget.conversation.geolocation;
    final newGeo = widget.conversation.geolocation;
    final coordsChanged = oldGeo?.latitude != newGeo?.latitude || oldGeo?.longitude != newGeo?.longitude;
    if (oldWidget.conversation.id != widget.conversation.id) {
      _scene = getConversationScene(widget.conversation.id);
      _resolvedAddress = null;
      _requestedGeocodeKey = null;
    } else if (coordsChanged) {
      _resolvedAddress = null;
      _requestedGeocodeKey = null;
    }
  }

  void _maybeReverseGeocode({
    required double latitude,
    required double longitude,
    required String languageCode,
  }) {
    final key = '${widget.conversation.id}:${latitude.toStringAsFixed(4)},${longitude.toStringAsFixed(4)}:$languageCode';
    if (_requestedGeocodeKey == key) return;
    _requestedGeocodeKey = key;
    IosMapSnapshotService.reverseGeocode(
      latitude: latitude,
      longitude: longitude,
      languageCode: languageCode,
    ).then((address) {
      if (!mounted || _requestedGeocodeKey != key || address == null || address.isEmpty) return;
      setState(() => _resolvedAddress = address);
    });
  }

  Future<void> _edit(String? label, String fieldLabel) async {
    final edited = await showOmiEditSheet<String>(
      context: context,
      builder: (_) => _EditSceneSheet(title: fieldLabel, initialValue: label ?? ''),
    );
    if (!mounted || edited == null || edited == (label ?? '').trim()) return;
    setState(() => _saving = true);
    try {
      if (!await updateConversationScene(widget.conversation.id, edited)) throw StateError('Scene update failed');
      if (mounted) setState(() => _scene = getConversationScene(widget.conversation.id));
    } catch (_) {
      if (mounted) OmiFeedback.error(context, context.l10n.somethingWentWrong);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final sceneTitle = chinese ? '录音场景' : 'Recording scene';
    final editTitle = chinese ? '修改场景' : 'Edit scene';
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(top: OmiSpacing.md),
      child: FutureBuilder(
        future: _scene,
        builder: (context, snapshot) {
          final scene = snapshot.data;
          final rawBackendLabel = scene?.label ?? widget.conversation.geolocation?.address;
          final backendLabel =
              rawBackendLabel != null && rawBackendLabel.trim().isNotEmpty ? rawBackendLabel.trim() : null;
          final geolocation = widget.conversation.geolocation;
          final hasCoordinates = geolocation?.latitude != null && geolocation?.longitude != null;
          final languageCode = Localizations.localeOf(context).languageCode;
          if (hasCoordinates && backendLabel == null && snapshot.connectionState == ConnectionState.done) {
            _maybeReverseGeocode(
              latitude: geolocation!.latitude!,
              longitude: geolocation.longitude!,
              languageCode: languageCode,
            );
          }
          final label = backendLabel ?? _resolvedAddress;
          final memories = scene?.memories ?? const [];
          if (!hasCoordinates && label == null && memories.isEmpty) {
            return const SizedBox.shrink();
          }
          final locationText = label ??
              (hasCoordinates
                  ? (chinese ? '已定位，暂无地址' : 'Located, address unavailable')
                  : (chinese ? '未获取录音位置' : 'Recording location unavailable'));
          return HmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(sceneTitle, style: HmType.cardTitle),
                if (hasCoordinates) ...[
                  const SizedBox(height: OmiSpacing.sm),
                  _LocationSceneCanvas(
                    latitude: geolocation!.latitude!,
                    longitude: geolocation.longitude!,
                    locationType: geolocation.locationType,
                    onOpenMap: () {
                      final opener = widget.onOpenMap ?? MapsUtil.launchMap;
                      opener(geolocation.latitude!, geolocation.longitude!);
                    },
                  ),
                ] else if (label != null) ...[
                  const SizedBox(height: OmiSpacing.sm),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.sm, vertical: OmiSpacing.xs),
                    decoration: BoxDecoration(
                      color: HmColors.primarySoft,
                      borderRadius: OmiRadius.mdAll,
                    ),
                    child: Row(
                      children: [
                        ExcludeSemantics(child: Icon(Icons.place_outlined, size: 16, color: HmColors.primary)),
                        const SizedBox(width: OmiSpacing.xs),
                        Expanded(
                          child: Text(
                            label,
                            style: HmType.secondary.copyWith(color: HmColors.text, fontWeight: FontWeight.w500),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (snapshot.connectionState == ConnectionState.waiting || _saving)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: OmiSpacing.xs),
                      child: OmiSpinner(size: OmiSpinnerSize.small),
                    ),
                  ),
                if (snapshot.hasError)
                  TextButton(
                    onPressed: () => setState(() => _scene = getConversationScene(widget.conversation.id)),
                    child: Text(l10n.tryAgain),
                  )
                else if (snapshot.connectionState == ConnectionState.done)
                  Padding(
                    padding: const EdgeInsets.only(top: OmiSpacing.xs),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final textScale = MediaQuery.textScalerOf(context).scale(1);
                        final stackVertically = textScale >= 1.5 || constraints.maxWidth < 260;
                        final details = Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(locationText, style: HmType.secondary),
                            if (hasCoordinates && label == null) ...[
                              const SizedBox(height: OmiSpacing.xxs),
                              Text(
                                '${geolocation!.latitude!.toStringAsFixed(5)}, ${geolocation.longitude!.toStringAsFixed(5)}',
                                style: HmType.caption,
                              ),
                            ],
                          ],
                        );
                        final editButton = ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: kOmiMinTapTarget),
                          child: TextButton(
                            onPressed: _saving ? null : () => _edit(label, editTitle),
                            child: Text(editTitle),
                          ),
                        );
                        if (stackVertically) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              details,
                              const SizedBox(height: OmiSpacing.xxs),
                              editButton,
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(child: details),
                            const SizedBox(width: OmiSpacing.xs),
                            editButton,
                          ],
                        );
                      },
                    ),
                  ),
                if (memories.isNotEmpty)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(chinese ? '已保存到记忆星云' : 'Saved to Memory', style: HmType.secondary),
                    children: [
                      for (final memory in memories)
                        ListTile(
                          key: ValueKey(memory.id),
                          contentPadding: EdgeInsets.zero,
                          title: Text(memory.content, style: HmType.secondary),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => routeToPage(
                            context,
                            MemoryGraphSources(title: l10n.memories, ids: [memory.id]),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _EditSceneSheet extends StatefulWidget {
  const _EditSceneSheet({required this.title, required this.initialValue});

  final String title;
  final String initialValue;

  @override
  State<_EditSceneSheet> createState() => _EditSceneSheetState();
}

class _EditSceneSheetState extends State<_EditSceneSheet> {
  late final TextEditingController _controller = TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _controller,
      builder: (context, value, _) {
        final trimmed = value.text.trim();
        return OmiEditSheet(
          title: widget.title,
          isDirty: trimmed != widget.initialValue.trim(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _controller,
                autofocus: true,
                maxLength: 160,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => Navigator.pop(context, trimmed),
              ),
              const SizedBox(height: OmiSpacing.md),
              OmiButton(
                label: context.l10n.save,
                expand: true,
                onPressed: () => Navigator.pop(context, trimmed),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _LocationSceneCanvas extends StatefulWidget {
  const _LocationSceneCanvas({
    required this.latitude,
    required this.longitude,
    this.locationType,
    this.onOpenMap,
  });

  final double latitude;
  final double longitude;
  final String? locationType;
  final VoidCallback? onOpenMap;

  @override
  State<_LocationSceneCanvas> createState() => _LocationSceneCanvasState();
}

class _LocationSceneCanvasState extends State<_LocationSceneCanvas> {
  Uint8List? _snapshotBytes;
  String? _requestedKey;

  void _maybeFetchSnapshot({
    required double width,
    required double height,
    required double scale,
    required bool dark,
  }) {
    final key =
        '${widget.latitude.toStringAsFixed(4)},${widget.longitude.toStringAsFixed(4)}:${width.round()}x${height.round()}:${dark ? 'd' : 'l'}';
    if (_requestedKey == key) return;
    _requestedKey = key;
    IosMapSnapshotService.renderSnapshot(
      latitude: widget.latitude,
      longitude: widget.longitude,
      width: width,
      height: height,
      scale: scale,
      dark: dark,
    ).then((bytes) {
      if (!mounted || _requestedKey != key) return;
      if (bytes != null) {
        setState(() => _snapshotBytes = bytes);
      }
    });
  }

  @override
  void didUpdateWidget(covariant _LocationSceneCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.latitude != widget.latitude || oldWidget.longitude != widget.longitude) {
      _snapshotBytes = null;
      _requestedKey = null;
    }
  }

  String _formatCoordinates() {
    final latHem = widget.latitude >= 0 ? 'N' : 'S';
    final lonHem = widget.longitude >= 0 ? 'E' : 'W';
    return '${widget.latitude.abs().toStringAsFixed(4)}° $latHem, ${widget.longitude.abs().toStringAsFixed(4)}° $lonHem';
  }

  IconData _glyphForType(String? rawType) {
    final type = rawType?.toLowerCase() ?? '';
    if (type.contains('cafe') || type.contains('coffee')) return Icons.local_cafe_outlined;
    if (type.contains('restaurant') || type.contains('food')) return Icons.restaurant_outlined;
    if (type.contains('office') || type.contains('work')) return Icons.work_outline_rounded;
    if (type.contains('home')) return Icons.home_outlined;
    if (type.contains('park') || type.contains('nature')) return Icons.park_outlined;
    if (type.contains('transit') || type.contains('station')) return Icons.directions_transit_outlined;
    return Icons.my_location_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final coordsLabel = _formatCoordinates();
    final typeLabel = widget.locationType?.trim();
    final isDark = HmColors.isDark;
    final scale = MediaQuery.devicePixelRatioOf(context);
    final hasSnapshot = _snapshotBytes != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0 ? constraints.maxWidth : 340.0;
        const height = 156.0;
        _maybeFetchSnapshot(width: width, height: height, scale: scale, dark: isDark);

        return ClipRRect(
          borderRadius: OmiRadius.mdAll,
          child: GestureDetector(
            onTap: widget.onOpenMap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: hasSnapshot ? height : 124),
              child: SizedBox(
                height: hasSnapshot ? height : null,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: HmColors.primarySoft,
                    borderRadius: OmiRadius.mdAll,
                    border: Border.all(color: HmColors.divider, width: 0.5),
                  ),
                  child: Stack(
                    fit: StackFit.passthrough,
                    children: [
                      if (hasSnapshot)
                        Positioned.fill(
                          child: Image.memory(
                            _snapshotBytes!,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                          ),
                        )
                      else
                        Positioned.fill(
                          child: ExcludeSemantics(
                            child: CustomPaint(
                              painter: _TopographicScenePainter(
                                latitude: widget.latitude,
                                longitude: widget.longitude,
                                gridColor: HmColors.recordingLink.withValues(alpha: 0.16),
                                contourColor: HmColors.recordingLink.withValues(alpha: 0.28),
                                markerColor: HmColors.recordingLink,
                              ),
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.all(OmiSpacing.sm),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: HmColors.card.withValues(alpha: 0.9),
                                      borderRadius: OmiRadius.pillAll,
                                    ),
                                    child: Padding(
                                      padding:
                                          const EdgeInsets.symmetric(horizontal: OmiSpacing.xs, vertical: OmiSpacing.xxs),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          ExcludeSemantics(
                                            child: Icon(_glyphForType(typeLabel), size: 14, color: HmColors.primary),
                                          ),
                                          if (typeLabel != null && typeLabel.isNotEmpty) ...[
                                            const SizedBox(width: OmiSpacing.xxs),
                                            Flexible(
                                              child: Text(
                                                typeLabel,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: HmType.caption
                                                    .copyWith(color: HmColors.text, fontWeight: FontWeight.w500),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                if (hasSnapshot && widget.onOpenMap != null) ...[
                                  const SizedBox(width: OmiSpacing.xs),
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: HmColors.card.withValues(alpha: 0.92),
                                      borderRadius: OmiRadius.pillAll,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            chinese ? '打开地图' : 'Open Map',
                                            style: HmType.caption.copyWith(
                                              color: HmColors.text,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          const SizedBox(width: 3),
                                          Icon(Icons.open_in_new_rounded, size: 12, color: HmColors.textSecondary),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: OmiSpacing.xs),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: HmColors.card.withValues(alpha: 0.92),
                                borderRadius: OmiRadius.pillAll,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.sm, vertical: OmiSpacing.xxs),
                                child: Text(
                                  coordsLabel,
                                  style: HmType.caption.copyWith(
                                    color: HmColors.text,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: HmType.recordingDigits,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TopographicScenePainter extends CustomPainter {
  const _TopographicScenePainter({
    required this.latitude,
    required this.longitude,
    required this.gridColor,
    required this.contourColor,
    required this.markerColor,
  });

  final double latitude;
  final double longitude;
  final Color gridColor;
  final Color contourColor;
  final Color markerColor;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    final shiftX = ((longitude * 1000) % 24).abs();
    final shiftY = ((latitude * 1000) % 24).abs();
    const step = 24.0;

    for (var x = shiftX - step; x < size.width + step; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (var y = shiftY - step; y < size.height + step; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final fx = 0.55 + 0.25 * math.sin(longitude * 17.3);
    final fy = 0.45 + 0.2 * math.cos(latitude * 13.7);
    final center = Offset(size.width * fx, size.height * fy);

    final contourPaint = Paint()
      ..color = contourColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25;
    for (final radius in [22.0, 42.0, 68.0, 98.0]) {
      canvas.drawCircle(center, radius, contourPaint);
    }

    final haloPaint = Paint()..color = markerColor.withValues(alpha: 0.22);
    canvas.drawCircle(center, 12, haloPaint);
    final dotPaint = Paint()..color = markerColor;
    canvas.drawCircle(center, 5, dotPaint);
  }

  @override
  bool shouldRepaint(covariant _TopographicScenePainter oldDelegate) =>
      oldDelegate.latitude != latitude ||
      oldDelegate.longitude != longitude ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.contourColor != contourColor ||
      oldDelegate.markerColor != markerColor;
}
