import 'package:flutter/material.dart';

import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:provider/provider.dart';

import 'package:omi/backend/preferences.dart';
import 'package:omi/branding/app_brand.dart';
import 'package:omi/pages/settings/settings_destinations.dart';
import 'package:omi/pages/settings/settings_groups.dart';
import 'package:omi/providers/usage_provider.dart';
import 'package:omi/pages/settings/widgets/plans/plan_display_name.dart';
import 'package:omi/pages/settings/settings_search_index.dart';
import 'package:omi/providers/device_provider.dart';
import 'package:omi/services/es100/bridge.dart';
import 'package:omi/providers/capture_provider.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/platform/platform_service.dart';

/// The Settings sheet: Account, then eight groups (Device, Recording & Transcription, Voice,
/// Notifications & Display, Integrations, Privacy & Data, Help & About, Developer Settings), plus
/// search over every row in Settings and its pages ([settingsSearchEntries]).
///
/// Every setting is at most one tap below the sheet: a group row opens its group page
/// (settings_groups.dart), whose rows open the same pages the sheet used to open directly.
/// Developer Settings keeps only developer tools.
class SettingsDrawer extends StatefulWidget {
  const SettingsDrawer({super.key, this.standalone = false});

  final bool standalone;

  @override
  State<SettingsDrawer> createState() => _SettingsDrawerState();

  /// Opens Settings; resolves when the sheet closes (callers compare settings after that).
  static Future<void> show(BuildContext context) {
    // Settings is a grouped list: surface1 rows on the page colour, so the sheet itself is surface0
    // (showOmiSheet paints surface1). Same shell otherwise: framework drag handle, own header with
    // a trailing close X. The surface is read on every rebuild, so switching Light/Dark from a page
    // opened here repaints the sheet too.
    return showOmiSurfaceSheet<void>(
      context: context,
      surface: () => OmiColors.surface0,
      builder: (context) => const FractionallySizedBox(heightFactor: 0.92, child: SettingsDrawer()),
    );
  }
}

class _SettingsDrawerState extends State<SettingsDrawer> {
  bool _isSearching = false;
  String _searchQuery = '';
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  Future<void> _open(SettingsDestination destination) async {
    final prefs = SharedPreferencesUtil();
    final before = (prefs.userPrimaryLanguage, prefs.hasSpeakerProfile, prefs.transcriptionModel);
    await openSettingsDestination(context, destination);
    if (mounted &&
        widget.standalone &&
        before != (prefs.userPrimaryLanguage, prefs.hasSpeakerProfile, prefs.transcriptionModel)) {
      context.read<CaptureProvider>().onRecordProfileSettingChanged();
    }
    // The Account row shows the name, which may have changed on the page just closed.
    if (mounted) setState(() {});
  }

  void _startSearch() {
    setState(() => _isSearching = true);
    Future.microtask(() => _searchFocusNode.requestFocus());
  }

  void _stopSearch() {
    setState(() {
      _isSearching = false;
      _searchQuery = '';
      _searchController.clear();
    });
    _searchFocusNode.unfocus();
  }

  SettingsSearchScope _searchScope(BuildContext context) => SettingsSearchScope(
        deviceConnected: context.read<DeviceProvider>().isConnected,
        supportLinks: AppBrand.supportUrl.isNotEmpty,
        android: PlatformService.isAndroid,
        rememberedDevice: context.read<DeviceProvider>().hasRememberedDevice,
      );

  // ---------------------------------------------------------------------------------------------
  // Rows

  /// A top-level row; [key] is the widget key a UI harness taps (`settings_account`,
  /// `settings_group_<group>`).
  Widget _row(
    SettingsDestination destination, {
    required String key,
    required FaIconData icon,
    required String title,
    String? subtitle,
    String? value,
    Widget? tag,
  }) {
    return OmiSettingsRow(
      key: ValueKey(key),
      leading: FaIcon(icon),
      title: title,
      subtitle: subtitle,
      value: value,
      trailing: tag,
      showChevron: true,
      onTap: () => _open(destination),
    );
  }

  /// Show the subscriber's actual tier on the Plan & Usage row.
  String? _planValue(UsageProvider usage) {
    final plan = usage.subscription?.subscription.plan;
    if (plan == null || !plan.isPaid) return null;
    return currentPlanDisplayName(context, usage.subscription);
  }

  /// Free readers who can still start a trial get Pocket's Upgrade row above Plan & Usage.
  bool _showUpgradeRow(UsageProvider usage) {
    final subscription = usage.subscription;
    if (subscription == null || subscription.subscription.plan.isPaid) return false;
    if (subscription.trialEligible != true) return false;
    return usage.showSubscriptionUI;
  }

  Widget _buildSettings(BuildContext context) {
    final l10n = context.l10n;
    final usage = context.watch<UsageProvider>();
    final planValue = _planValue(usage);
    final showUpgrade = _showUpgradeRow(usage);
    final prefs = SharedPreferencesUtil();
    final name = prefs.givenName;
    final email = prefs.email;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OmiSettingsGroup(
          children: [
            _row(
              SettingsDestination.profile,
              key: 'settings_account',
              icon: FontAwesomeIcons.solidUser,
              title: name.isEmpty ? l10n.account : name,
              subtitle: email.isEmpty ? null : email,
            ),
          ],
        ),
        const SizedBox(height: OmiSpacing.xl),
        // Plan, referrals and feedback stay one tap from the sheet (David, 2026-09-24).
        OmiSettingsGroup(
          children: [
            if (showUpgrade)
              _row(
                SettingsDestination.upgrade,
                key: 'settings_row_upgrade',
                icon: FontAwesomeIcons.crown,
                title: l10n.upgrade,
                subtitle: l10n.settingsUpgradeTrialSubtitle(7),
              ),
            _row(
              SettingsDestination.planAndUsage,
              key: 'settings_row_planAndUsage',
              icon: FontAwesomeIcons.chartLine,
              title: l10n.planAndUsage,
              value: planValue,
            ),
          ],
        ),
        const SizedBox(height: OmiSpacing.xl),
        OmiSettingsGroup(
          children: [
            _row(
              SettingsDestination.deviceGroup,
              key: 'settings_group_device',
              icon: FontAwesomeIcons.bluetooth,
              title: l10n.device,
            ),
            _row(
              SettingsDestination.recordingGroup,
              key: 'settings_group_recording',
              icon: FontAwesomeIcons.microphone,
              title: l10n.recordingAndTranscription,
            ),
            _row(
              SettingsDestination.voice,
              key: 'settings_group_voice',
              icon: FontAwesomeIcons.volumeHigh,
              title: l10n.assistantVoiceSettingsTitle,
            ),
            _row(
              SettingsDestination.notificationsGroup,
              key: 'settings_group_notifications',
              icon: FontAwesomeIcons.solidBell,
              title: l10n.notificationsAndDisplay,
            ),
            _row(
              SettingsDestination.integrations,
              key: 'settings_group_integrations',
              icon: FontAwesomeIcons.networkWired,
              title: l10n.integrations,
              tag: SettingsTag(l10n.beta, OmiColors.warning),
            ),
            _row(
              SettingsDestination.connectAgent,
              key: 'settings_row_connect_agent',
              icon: FontAwesomeIcons.terminal,
              title: l10n.connectAnAgent,
            ),
            _row(
              SettingsDestination.privacyGroup,
              key: 'settings_group_privacy',
              icon: FontAwesomeIcons.shield,
              title: l10n.dataAndPrivacy,
            ),
          ],
        ),
        const SizedBox(height: OmiSpacing.xl),
        // Memories and Goals left the Home tabs (David, 2026-09-29): one tap from the sheet.
        OmiSettingsGroup(
          children: [
            _row(
              SettingsDestination.memories,
              key: 'settings_row_memories',
              icon: FontAwesomeIcons.brain,
              title: l10n.memories,
            ),
            _row(
              SettingsDestination.goals,
              key: 'settings_row_goals',
              icon: FontAwesomeIcons.bullseye,
              title: l10n.goals,
            ),
          ],
        ),
        const SizedBox(height: OmiSpacing.xl),
        OmiSettingsGroup(
          children: [
            _row(
              SettingsDestination.helpGroup,
              key: 'settings_group_help',
              icon: FontAwesomeIcons.circleQuestion,
              title: l10n.helpAndAbout,
            ),
            if (AppBrand.supportUrl.isNotEmpty)
              _row(
                SettingsDestination.feedback,
                key: 'settings_row_feedback',
                icon: FontAwesomeIcons.solidEnvelope,
                title: l10n.feedbackBug,
              ),
          ],
        ),
        const SizedBox(height: OmiSpacing.xl),
        OmiSettingsGroup(
          children: [
            _row(
              SettingsDestination.developer,
              key: 'settings_group_developer',
              icon: FontAwesomeIcons.code,
              title: l10n.developerSettings,
            ),
          ],
        ),
        const SizedBox(height: OmiSpacing.xl),
      ],
    );
  }

  // ---------------------------------------------------------------------------------------------
  // Profile tab (iOS)

  Widget _hmRow(
    SettingsDestination destination, {
    required String key,
    required IconData icon,
    required Color color,
    required String title,
    String? subtitle,
    String? value,
    Widget? trailing,
  }) =>
      HmRow(
        key: ValueKey(key),
        icon: icon,
        color: color,
        title: title,
        subtitle: subtitle,
        value: value,
        trailing: trailing,
        showChevron: true,
        onTap: () => _open(destination),
      );

  Widget _profileHeader(BuildContext context, String name, String email) {
    final l10n = context.l10n;
    final initial = name.trim().isEmpty ? null : name.trim().characters.first.toUpperCase();
    return HmCard(
      key: const ValueKey('settings_account'),
      onTap: () => _open(SettingsDestination.profile),
      semanticLabel: name.isEmpty ? l10n.account : name,
      padding: const EdgeInsets.all(OmiSpacing.lg),
      child: Row(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF5AA8FF), Color(0xFF2FC6D6)],
              ),
              boxShadow: HmColors.cardShadow,
            ),
            alignment: Alignment.center,
            child: initial == null
                ? const Icon(Icons.person_rounded, size: 34, color: Colors.white)
                : Text(initial, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: Colors.white)),
          ),
          const SizedBox(width: OmiSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name.isEmpty ? l10n.account : name,
                    style: HmType.section, maxLines: 1, overflow: TextOverflow.ellipsis),
                if (email.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(email, style: HmType.secondary, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: HmColors.textTertiary),
        ],
      ),
    );
  }

  /// Plan name and this month's chat use, when the plan has a limit.
  Widget _quotaCard(BuildContext context, UsageProvider usage) {
    final l10n = context.l10n;
    final subscription = usage.subscription;
    final plan = subscription == null ? null : currentPlanDisplayName(context, subscription);
    double? share;
    String? detail;
    if (subscription != null) {
      final used = subscription.chatQuotaUsed;
      final limits = subscription.subscription.limits;
      if (subscription.chatQuotaUnit == 'cost_usd') {
        final limit = limits.chatCostUsdPerMonth;
        if (limit != null && limit > 0) share = (used / limit).clamp(0.0, 1.0);
        if (share != null) detail = '${(share * 100).round()}%';
      } else {
        final limit = limits.chatQuestionsPerMonth;
        if (limit != null && limit > 0) {
          share = (used / limit).clamp(0.0, 1.0);
          detail = '${used.toInt()} / $limit';
        }
      }
    }
    return HmCard(
      key: const ValueKey('settings_row_planAndUsage'),
      onTap: () => _open(SettingsDestination.planAndUsage),
      semanticLabel: l10n.planAndUsage,
      padding: const EdgeInsets.all(OmiSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(l10n.planAndUsage, style: HmType.cardTitle),
              if (plan != null) ...[
                const SizedBox(width: OmiSpacing.xs),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: const BoxDecoration(color: HmColors.primarySoft, borderRadius: BorderRadius.all(Radius.circular(12))),
                  child: Text(plan,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: HmColors.primary)),
                ),
              ],
              const Spacer(),
              const Icon(Icons.chevron_right_rounded, color: HmColors.textTertiary),
            ],
          ),
          if (share != null) ...[
            const SizedBox(height: OmiSpacing.md),
            Row(
              children: [
                Expanded(child: Text(l10n.usageChatThisMonth, style: HmType.secondary)),
                Text(detail ?? '', style: HmType.secondary.copyWith(color: HmColors.text)),
              ],
            ),
            const SizedBox(height: OmiSpacing.xs),
            ClipRRect(
              borderRadius: const BorderRadius.all(Radius.circular(4)),
              child: LinearProgressIndicator(
                value: share,
                minHeight: 6,
                color: share > .9 ? HmColors.danger : HmColors.primary,
                backgroundColor: HmColors.track,
              ),
            ),
          ],
          if (_showUpgradeRow(usage)) ...[
            const SizedBox(height: OmiSpacing.md),
            HmPrimaryButton(
              key: const ValueKey('settings_row_upgrade'),
              label: '${l10n.upgrade} · ${l10n.settingsUpgradeTrialSubtitle(7)}',
              onPressed: () => _open(SettingsDestination.upgrade),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildProfile(BuildContext context) {
    final l10n = context.l10n;
    final usage = context.watch<UsageProvider>();
    final prefs = SharedPreferencesUtil();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _profileHeader(context, prefs.givenName, prefs.email),
        _quotaCard(context, usage),
        const SizedBox(height: OmiSpacing.xs),
        HmGroup(children: [
          ListenableBuilder(
            listenable: Listenable.merge([pairedEs100, es100LinkState]),
            builder: (context, _) {
              final paired = pairedEs100.value != null;
              final connected = es100LinkState.value == Es100LinkState.connected;
              return _hmRow(
                SettingsDestination.deviceGroup,
                key: 'settings_group_device',
                icon: Icons.watch_rounded,
                color: HmColors.primary,
                title: l10n.device,
                subtitle: paired ? 'ES100' : null,
                trailing: paired
                    ? Row(mainAxisSize: MainAxisSize.min, children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: connected ? HmColors.success : HmColors.textTertiary,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          switch (es100LinkState.value) {
                            Es100LinkState.connected => l10n.connected,
                            Es100LinkState.connecting => l10n.deviceConnecting,
                            Es100LinkState.disconnected => l10n.disconnected,
                            Es100LinkState.unknown => l10n.unknown,
                          },
                          style: HmType.secondary,
                        ),
                      ])
                    : null,
              );
            },
          ),
          _hmRow(SettingsDestination.recordingGroup,
              key: 'settings_group_recording',
              icon: Icons.mic_rounded,
              color: const Color(0xFFFF6B6B),
              title: l10n.recordingAndTranscription),
          _hmRow(SettingsDestination.voice,
              key: 'settings_group_voice',
              icon: Icons.graphic_eq_rounded,
              color: HmColors.oxygen,
              title: l10n.assistantVoiceSettingsTitle),
          _hmRow(SettingsDestination.notificationsGroup,
              key: 'settings_group_notifications',
              icon: Icons.notifications_rounded,
              color: HmColors.bloodPressure,
              title: l10n.notificationsAndDisplay),
        ]),
        const SizedBox(height: OmiSpacing.xs),
        HmGroup(children: [
          _hmRow(SettingsDestination.memories,
              key: 'settings_row_memories',
              icon: Icons.psychology_rounded,
              color: HmColors.stress,
              title: l10n.memories),
          _hmRow(SettingsDestination.goals,
              key: 'settings_row_goals',
              icon: Icons.flag_rounded,
              color: HmColors.steps,
              title: l10n.goals),
        ]),
        const SizedBox(height: OmiSpacing.xs),
        HmGroup(children: [
          _hmRow(SettingsDestination.integrations,
              key: 'settings_group_integrations',
              icon: Icons.hub_rounded,
              color: HmColors.primary,
              title: l10n.integrations,
              trailing: SettingsTag(l10n.beta, HmColors.warning)),
          _hmRow(SettingsDestination.connectAgent,
              key: 'settings_row_connect_agent',
              icon: Icons.terminal_rounded,
              color: HmColors.text,
              title: l10n.connectAnAgent),
          _hmRow(SettingsDestination.privacyGroup,
              key: 'settings_group_privacy',
              icon: Icons.shield_rounded,
              color: HmColors.success,
              title: l10n.dataAndPrivacy),
        ]),
        const SizedBox(height: OmiSpacing.xs),
        HmGroup(children: [
          _hmRow(SettingsDestination.helpGroup,
              key: 'settings_group_help',
              icon: Icons.help_rounded,
              color: HmColors.mood,
              title: l10n.helpAndAbout),
          if (AppBrand.supportUrl.isNotEmpty)
            _hmRow(SettingsDestination.feedback,
                key: 'settings_row_feedback',
                icon: Icons.mail_rounded,
                color: HmColors.sleep,
                title: l10n.feedbackBug),
          _hmRow(SettingsDestination.developer,
              key: 'settings_group_developer',
              icon: Icons.code_rounded,
              color: HmColors.textSecondary,
              title: l10n.developerSettings),
        ]),
        const SizedBox(height: OmiSpacing.xl),
      ],
    );
  }

  Widget _buildProfileTab(BuildContext context) {
    final l10n = context.l10n;
    final searching = _isSearching && _searchQuery.trim().isNotEmpty;
    return Scaffold(
      backgroundColor: HmColors.page,
      body: HmBackground(
        child: SafeArea(
          bottom: false,
          child: ListView(
            padding: const EdgeInsets.only(bottom: OmiSpacing.xxl),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              if (_isSearching)
                Padding(
                  padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xs, OmiSpacing.xs, OmiSpacing.xs),
                  child: Row(children: [
                    Expanded(
                      child: OmiSearchField(
                        placeholder: l10n.searchSettings,
                        controller: _searchController,
                        focusNode: _searchFocusNode,
                        autofocus: true,
                        onChanged: (value) => setState(() => _searchQuery = value),
                      ),
                    ),
                    OmiButton.tertiary(label: l10n.cancel, size: OmiButtonSize.compact, onPressed: _stopSearch),
                  ]),
                )
              else
                HmPageHeader(
                  title: l10n.profile,
                  actions: [HmCircleButton(icon: Icons.search_rounded, tooltip: l10n.search, onTap: _startSearch)],
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.sm, OmiSpacing.md, 0),
                child: searching ? _buildSearchResults(context) : _buildProfile(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchResults(BuildContext context) {
    final results = searchSettings(context.l10n, _searchQuery, _searchScope(context));
    if (results.isEmpty) {
      return OmiEmptyState(icon: Icons.search, title: context.l10n.noResultsFound);
    }
    return OmiSettingsGroup(
      children: [
        for (final entry in results)
          OmiSettingsRow(
            title: entry.title(context.l10n),
            isDestructive: entry.destination == SettingsDestination.signOut,
            onTap: () => _open(entry.destination),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------------------------
  // Header

  Widget _buildHeader(BuildContext context) {
    final l10n = context.l10n;
    if (_isSearching) {
      // One header height (48 pt) and 20 pt left padding (OmiSpacing.lg) so opening search
      // never shifts the settings rows below it and the field aligns with the cards (#19241).
      return SizedBox(
        key: const ValueKey('search-header'),
        height: 48,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(OmiSpacing.lg, 0, OmiSpacing.xs, 0),
          child: Row(
            children: [
              Expanded(
                child: OmiSearchField(
                  placeholder: l10n.searchSettings,
                  controller: _searchController,
                  focusNode: _searchFocusNode,
                  autofocus: true,
                  onChanged: (value) => setState(() => _searchQuery = value),
                ),
              ),
              OmiButton.tertiary(label: l10n.cancel, size: OmiButtonSize.compact, onPressed: _stopSearch),
            ],
          ),
        ),
      );
    }
    return SizedBox(
      key: const ValueKey('normal-header'),
      height: 48,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.xxs),
        child: Row(
          children: [
            OmiIconButton(icon: const Icon(Icons.search), label: l10n.search, onPressed: _startSearch),
            Expanded(
              child: Semantics(
                header: true,
                child: Text(widget.standalone ? l10n.profile : l10n.settings,
                    textAlign: TextAlign.center, style: OmiType.headline),
              ),
            ),
            if (widget.standalone) const SizedBox(width: 44) else const OmiCloseButton(),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.standalone) return _buildProfileTab(context);
    final motion = OmiMotion.of(context);
    return Column(
      children: [
        AnimatedSwitcher(duration: motion.quick, child: _buildHeader(context)),
        const SizedBox(height: OmiSpacing.xs),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.lg),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child:
                _isSearching && _searchQuery.trim().isNotEmpty ? _buildSearchResults(context) : _buildSettings(context),
          ),
        ),
      ],
    );
  }
}
