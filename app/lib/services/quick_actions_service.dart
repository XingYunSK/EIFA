import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_actions/quick_actions.dart';

import 'package:omi/app_globals.dart';
import 'package:omi/pages/action_items/widgets/action_item_form_sheet.dart';
import 'package:omi/pages/chat/chat_route.dart';
import 'package:omi/pages/chat/page.dart';
import 'package:omi/pages/es100/device_page.dart';
import 'package:omi/pages/settings/device_settings.dart';
import 'package:omi/providers/capture_provider.dart';
import 'package:omi/providers/device_provider.dart';
import 'package:omi/providers/home_provider.dart';
import 'package:omi/services/es100/bridge.dart';
import 'package:omi/utils/enums.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/other/temp.dart';

const _kAddTask = 'add_task';
const _kAskOmi = 'ask_omi';
const _kVoiceMode = 'voice_mode';
const _kMute = 'mute';
const _kUnmute = 'unmute';
const _kConnectDevice = 'connect_device';
const _kDeviceSettings = 'device_settings';

class QuickActionsService {
  static final QuickActionsService _instance = QuickActionsService._();
  QuickActionsService._();
  static QuickActionsService get instance => _instance;

  final QuickActions _quickActions = const QuickActions();
  bool _initialized = false;

  bool get _isIos => defaultTargetPlatform == TargetPlatform.iOS;

  @visibleForTesting
  bool get isInitializedForTest => _initialized;

  void initialize(BuildContext context) {
    if (!_isIos || _initialized) return;
    _initialized = true;

    _quickActions.initialize((shortcutType) {
      unawaited(_handleShortcut(shortcutType));
    });

    _updateShortcuts(context);
    unawaited(
      loadPairedEs100().then((_) {
        if (context.mounted) _updateShortcuts(context);
      }).catchError((Object _) {}),
    );
  }

  // Called from HomePage.dispose() so a rebuilt HomePage can re-register the callback.
  void reset() {
    _initialized = false;
  }

  void updateShortcuts(BuildContext context) {
    if (!_isIos) return;
    _updateShortcuts(context);
  }

  List<ShortcutItem> _buildShortcutItems(BuildContext context) {
    final deviceProvider = Provider.of<DeviceProvider>(context, listen: false);
    final captureProvider = Provider.of<CaptureProvider>(context, listen: false);

    final es100Id = _isIos ? pairedEs100.value : null;
    final isEs100Connected = es100Id != null && es100LinkState.value == Es100LinkState.connected;
    final isDeviceConnected = deviceProvider.isConnected || isEs100Connected;
    final canMute = deviceProvider.isConnected || (isEs100Connected && captureProvider.liveCaptureSource != null);
    final isMuted = captureProvider.recordingState == RecordingState.pause;

    final l10n = context.l10n;

    // iOS displays items in reverse array order (last = top of menu).
    // Desired display (top→bottom): Add Task / Ask Omi Anything / Voice Mode / [Mute|Unmute] / Connect Device|Device Settings
    return <ShortcutItem>[
      ShortcutItem(
        type: isDeviceConnected ? _kDeviceSettings : _kConnectDevice,
        localizedTitle: isDeviceConnected ? l10n.deviceSettings : l10n.connectDevice,
      ),
      if (canMute)
        ShortcutItem(
          type: isMuted ? _kUnmute : _kMute,
          localizedTitle: isMuted ? l10n.phoneUnmute : l10n.mute,
        ),
      ShortcutItem(type: _kVoiceMode, localizedTitle: l10n.voiceMode),
      ShortcutItem(type: _kAskOmi, localizedTitle: l10n.quickActionAskOmi),
      ShortcutItem(type: _kAddTask, localizedTitle: l10n.addTask),
    ];
  }

  void _updateShortcuts(BuildContext context) {
    _quickActions.setShortcutItems(_buildShortcutItems(context));
  }

  @visibleForTesting
  List<ShortcutItem> computeShortcutsForTest(BuildContext context) => _buildShortcutItems(context);

  @visibleForTesting
  Future<void> handleShortcutForTest(String shortcutType) => _handleShortcut(shortcutType);

  Future<void> _handleShortcut(String shortcutType) async {
    final navigator = globalNavigatorKey.currentState;
    final context = globalNavigatorKey.currentContext;
    if (navigator == null || context == null) return;

    switch (shortcutType) {
      case _kAddTask:
        _navigateToTasksAndOpenSheet(navigator, context);
        break;
      // D1: chat is a normal pushed page everywhere.
      case _kAskOmi:
      case _kVoiceMode:
        final homeProvider = Provider.of<HomeProvider>(context, listen: false);
        if (_isIos && !navigator.canPop() && homeProvider.isStandaloneChatTabActive) {
          if (shortcutType == _kAskOmi) {
            homeProvider.onFocusStandaloneChatInput?.call();
          } else {
            homeProvider.onActivateStandaloneChatVoice?.call();
          }
          break;
        }
        var topIsChatSheet = false;
        navigator.popUntil((route) {
          topIsChatSheet = route is ChatSheetRoute;
          return true;
        });
        if (topIsChatSheet) break;
        openChatSheet(
          context,
          ChatPage(isPivotBottom: false, autoStartVoice: shortcutType == _kVoiceMode),
        );
        break;
      case _kMute:
        _toggleMute(context, mute: true);
        break;
      case _kUnmute:
        _toggleMute(context, mute: false);
        break;
      case _kConnectDevice:
      case _kDeviceSettings:
        final deviceProvider = Provider.of<DeviceProvider>(context, listen: false);
        if (_isIos &&
            pairedEs100.value == null &&
            !deviceProvider.isConnected &&
            !deviceProvider.hasRememberedDevice) {
          try {
            await loadPairedEs100();
          } catch (_) {}
          if (!context.mounted) return;
        }
        final es100Id = _isIos ? pairedEs100.value : null;
        final isEs100Connected = es100Id != null && es100LinkState.value == Es100LinkState.connected;
        if (es100Id != null && !deviceProvider.isConnected && (isEs100Connected || !deviceProvider.hasRememberedDevice)) {
          routeToPage(context, Es100DevicePage(deviceId: es100Id));
        } else {
          if (shortcutType == _kConnectDevice) {
            deviceProvider.initiateConnection('QuickActions');
          }
          routeToPage(context, const DeviceSettings());
        }
        break;
    }
  }

  void _navigateToTasksAndOpenSheet(NavigatorState navigator, BuildContext context) {
    // The Tasks tab lives in the Home underneath; show it before opening the sheet over it.
    navigator.popUntil((route) => route.isFirst);
    Provider.of<HomeProvider>(context, listen: false).selectTodayTab(innerIndex: HomeProvider.tasksTab);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = globalNavigatorKey.currentContext;
      if (ctx == null) return;
      // The guarded editor: swipe-down with an unsaved draft asks before discarding.
      showActionItemFormSheet(ctx);
    });
  }

  void _toggleMute(BuildContext context, {required bool mute}) {
    final captureProvider = Provider.of<CaptureProvider>(context, listen: false);
    if (mute) {
      captureProvider.pauseCapture();
    } else {
      captureProvider.resumeCapture();
    }
  }
}
