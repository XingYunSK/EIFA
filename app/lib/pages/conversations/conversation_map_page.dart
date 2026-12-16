import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/pages/conversation_detail/conversation_detail_provider.dart';
import 'package:omi/pages/conversation_detail/maps_util.dart';
import 'package:omi/pages/conversation_detail/page.dart';
import 'package:omi/providers/conversation_provider.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/analytics/registry/events.g.dart' show ConversationUntitledRenderedSurface;
import 'package:omi/utils/conversations/conversation_title.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/other/temp.dart';
import 'package:omi/widgets/omi_map_preview.dart';

const _mapClusterDistanceMeters = 100.0;
const _mapDistance = Distance(roundResult: false);

class ConversationMapGroup {
  const ConversationMapGroup({required this.latitude, required this.longitude, required this.conversations});

  final double latitude;
  final double longitude;
  final List<ServerConversation> conversations;

  /// Stable cluster membership identity for widget automation. Sorting makes
  /// this independent of fetch/group insertion order.
  String get membershipKey {
    final ids = conversations.map((conversation) => conversation.id).toList()..sort();
    return Uri.encodeComponent(ids.join(','));
  }
}

/// Builds stable ~100m clusters and drops malformed/missing coordinates without
/// affecting the surrounding conversation surface.
List<ConversationMapGroup> buildConversationMapGroups(Iterable<ServerConversation> conversations) {
  final located = <(ServerConversation, LatLng)>[];
  for (final conversation in conversations) {
    final latitude = conversation.geolocation?.latitude;
    final longitude = conversation.geolocation?.longitude;
    if (latitude == null ||
        longitude == null ||
        !latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      continue;
    }
    located.add((conversation, LatLng(latitude, longitude)));
  }

  // Sort before grouping so marker membership and row order do not depend on
  // the order in which paginated/provider data happened to arrive. Group by
  // actual distance rather than rounded coordinate strings: rounding creates
  // artificial boundaries where points only metres apart become separate pins.
  located.sort((a, b) => a.$1.id.compareTo(b.$1.id));
  final grouped = <({LatLng anchor, List<LatLng> points, List<ServerConversation> conversations})>[];
  for (final (conversation, point) in located) {
    final group =
        grouped.cast<({LatLng anchor, List<LatLng> points, List<ServerConversation> conversations})?>().firstWhere(
              (candidate) => candidate!.points.every(
                (member) => _mapDistance.as(LengthUnit.Meter, member, point) <= _mapClusterDistanceMeters,
              ),
              orElse: () => null,
            );
    if (group == null) {
      grouped.add((anchor: point, points: [point], conversations: [conversation]));
    } else {
      group.points.add(point);
      group.conversations.add(conversation);
    }
  }

  return [
    for (final group in grouped)
      ConversationMapGroup(
        latitude: group.anchor.latitude,
        longitude: group.anchor.longitude,
        conversations: group.conversations,
      ),
  ];
}

/// Conversations by place: a static map preview of every cluster anchor (tap
/// opens the native map app) above a grouped list of the conversations recorded
/// at each place. Single-conversation places open the conversation directly;
/// multi-conversation places keep the cluster bottom sheet.
class ConversationMapPage extends StatefulWidget {
  const ConversationMapPage({super.key, required this.conversations, this.loadLocations});

  final List<ServerConversation> conversations;
  final Future<List<ServerConversation>> Function()? loadLocations;

  @override
  State<ConversationMapPage> createState() => _ConversationMapPageState();
}

class _ConversationMapPageState extends State<ConversationMapPage> {
  late List<ConversationMapGroup> _groups = buildConversationMapGroups(widget.conversations);
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (_groups.isEmpty && widget.loadLocations != null) {
      unawaited(_loadRemoteLocations());
    }
  }

  @override
  void didUpdateWidget(covariant ConversationMapPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.conversations != widget.conversations || oldWidget.loadLocations != widget.loadLocations) {
      _groups = buildConversationMapGroups(widget.conversations);
      if (_groups.isEmpty && widget.loadLocations != null && !_loading) unawaited(_loadRemoteLocations());
    }
  }

  Future<void> _loadRemoteLocations() async {
    final loader = widget.loadLocations;
    if (loader == null) return;
    setState(() => _loading = true);
    try {
      final items = await loader();
      if (!mounted) return;
      if (items.isNotEmpty) {
        final merged = <ServerConversation>[...widget.conversations, ...items];
        setState(() => _groups = buildConversationMapGroups(merged));
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openConversation(BuildContext context, ServerConversation conversation) async {
    final timestamp = conversation.startedAt ?? conversation.createdAt;
    final day = conversationLocalDayKey(timestamp);
    context.read<ConversationDetailProvider>().updateConversation(conversation.id, day);
    await routeToPage(context, ConversationDetailPage(conversation: conversation));
  }

  void _openGroup(BuildContext context, ConversationMapGroup group) {
    if (group.conversations.length == 1) {
      _openConversation(context, group.conversations.single);
      return;
    }
    final dates = OmiDateFormat.of(context);
    showOmiSheet<void>(
      context: context,
      title: context.l10n.conversationCount(group.conversations.length),
      padding: EdgeInsets.zero,
      builder: (sheetContext) => ListView(
        shrinkWrap: true,
        children: [
          for (final conversation in group.conversations)
            ListTile(
              key: ValueKey('conversation_map_cluster_row_${conversation.id}'),
              title: Text(
                conversationDisplayTitle(
                  conversation,
                  context.l10n,
                  surface: ConversationUntitledRenderedSurface.map,
                  dates: OmiDateFormat.of(context),
                ),
              ),
              subtitle: Text(
                dates.dateTime(conversation.startedAt ?? conversation.createdAt),
                style: TextStyle(color: OmiColors.textSecondary),
              ),
              trailing: Icon(Icons.chevron_right, color: OmiColors.textTertiary),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _openConversation(context, conversation);
              },
            ),
        ],
      ),
    );
  }

  String _groupLabel(BuildContext context, ConversationMapGroup group) {
    if (group.conversations.length == 1) {
      final conversation = group.conversations.single;
      return conversationDisplayTitle(
        conversation,
        context.l10n,
        surface: ConversationUntitledRenderedSurface.map,
        dates: OmiDateFormat.of(context),
      );
    }
    return context.l10n.conversationCount(group.conversations.length);
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups;
    final ios = Platform.isIOS;
    final scaffold = Scaffold(
      backgroundColor: ios ? Colors.transparent : OmiColors.surface0,
      appBar: AppBar(
        backgroundColor: ios ? Colors.transparent : null,
        surfaceTintColor: ios ? Colors.transparent : null,
        elevation: ios ? 0 : null,
        scrolledUnderElevation: ios ? 0 : null,
        leading: ios
            ? Center(
                child: OmiBackButton.circled(
                  color: HmColors.text,
                  fillColor: HmColors.isDark ? HmColors.card : HmColors.glassStrong,
                  border: Border.all(
                    color: HmColors.isDark ? HmColors.cardBorder : HmColors.glassBorder,
                    width: 1,
                  ),
                  boxShadow: HmColors.cardShadowForTheme,
                ),
              )
            : const OmiBackButton(),
        leadingWidth: ios ? 56 : null,
        title: Text(context.l10n.conversationMap),
      ),
      body: _loading && groups.isEmpty
          ? const Center(child: OmiSpinner())
          : groups.isEmpty
              ? OmiEmptyState(
                  icon: Icons.map_outlined,
                  title: widget.conversations.isEmpty ? context.l10n.noConversationsYet : context.l10n.unknownLocation,
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                  children: [
                    Semantics(
                      button: true,
                      label: context.l10n.conversationMap,
                      child: GestureDetector(
                        onTap: () => MapsUtil.launchMap(groups.first.latitude, groups.first.longitude),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(24),
                          child: SizedBox(
                            key: const ValueKey('conversation_map_preview'),
                            height: 220,
                            child: OmiMapPreview(
                              key: ValueKey('conversation_map_preview_${groups.length}'),
                              pins: [
                                for (final group in groups)
                                  OmiMapPin(latitude: group.latitude, longitude: group.longitude),
                              ],
                              backgroundColor: ios ? Colors.transparent : OmiColors.surface0,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    for (final group in groups)
                      Semantics(
                        // The established per-place tappable key (this was the
                        // marker's); kept stable for automation that predates the
                        // static preview.
                        key: ValueKey('conversation_map_marker_${group.membershipKey}'),
                        button: true,
                        label: _groupLabel(context, group),
                        child: HmCard(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          margin: const EdgeInsets.only(bottom: 8),
                          onTap: () => _openGroup(context, group),
                          child: Row(
                            children: [
                              Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(color: HmColors.accent, shape: BoxShape.circle),
                                child: Center(
                                  child: group.conversations.length == 1
                                      ? Icon(Icons.location_on, color: OmiColors.onAccent, size: 20)
                                      : Text(
                                          '${group.conversations.length}',
                                          style: TextStyle(color: OmiColors.onAccent, fontWeight: FontWeight.w700),
                                        ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  _groupLabel(context, group),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: HmColors.text,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              Icon(Icons.chevron_right, color: HmColors.textSecondary),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
    );
    return ios ? HmBackground(washHeight: 280, child: scaffold) : scaffold;
  }
}
