import 'package:omi/pages/chat/widgets/chat_budget_pause.dart';
import 'dart:async';

import 'package:omi/utils/platform/platform_manager.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import 'package:collection/collection.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:provider/provider.dart';
import 'package:pull_down_button/pull_down_button.dart';
import 'package:uuid/uuid.dart';
import 'package:visibility_detector/visibility_detector.dart';

import 'package:omi/backend/http/api/messages.dart';
import 'package:omi/backend/http/api/chat_sessions.dart';
import 'package:omi/backend/http/api_result.dart';
import 'package:omi/backend/schema/chat_session.dart';
import 'package:omi/backend/preferences.dart';
import 'package:omi/backend/schema/app.dart';
import 'package:omi/backend/schema/conversation.dart';
import 'package:omi/backend/schema/message.dart';
import 'package:omi/pages/apps/widgets/capability_apps_page.dart';
import 'package:omi/pages/chat/chat_scroll_policy.dart';
import 'package:omi/pages/chat/widgets/ai_message.dart';
import 'package:omi/pages/chat/widgets/jump_to_latest_button.dart';
import 'package:omi/pages/paywall/paywall_router.dart';
import 'package:omi/pages/settings/widgets/plans_sheet.dart';
import 'package:omi/pages/settings/settings_drawer.dart';
import 'package:omi/pages/chat/widgets/user_message.dart';
import 'package:omi/pages/chat/widgets/voice_recorder_widget.dart';
import 'package:omi/pages/settings/integrations_page.dart';
import 'package:omi/providers/app_provider.dart';
import 'package:omi/providers/connectivity_provider.dart';
import 'package:omi/providers/conversation_provider.dart';
import 'package:omi/providers/integration_provider.dart';
import 'package:omi/providers/message_provider.dart';
import 'package:omi/providers/memories_provider.dart';
import 'package:omi/pages/chat/widgets/chat_starters.dart';
import 'package:omi/providers/usage_provider.dart';
import 'package:omi/providers/voice_recorder_provider.dart';
import 'package:omi/services/integrations/apple_health_service.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/other/temp.dart';
import 'package:omi/pages/apps/widgets/app_actions.dart';
import 'package:omi/pages/chat/widgets/chat_apps_drawer.dart';
import 'package:omi/pages/chat/widgets/chat_composer_parts.dart';
import 'package:omi/pages/chat/widgets/chat_chrome.dart';
import 'package:omi/pages/chat/widgets/chat_entrance.dart';
import 'package:omi/pages/chat/widgets/chat_followup_chip.dart';
import 'package:omi/pages/chat/widgets/chat_recording_picker.dart';
import 'package:omi/ui/hm/hm_style.dart';
import 'package:omi/ui/ui.dart';

class ChatPage extends StatefulWidget {
  final bool isPivotBottom;
  final String? autoMessage;
  final String? initialDraft;
  final bool autoStartVoice;
  final ChatPageContext? initialChatContext;
  final bool standalone;
  final String? standaloneTitle;
  final bool visible;
  final VoidCallback? onOpenRecordings;
  final VoidCallback? onExit;
  final VoidCallback? onOpenProfile;
  final Future<bool> Function(BuildContext context, String text)? onSaveGeneratedDraft;

  const ChatPage({
    super.key,
    this.isPivotBottom = false,
    this.autoMessage,
    this.initialDraft,
    this.autoStartVoice = false,
    this.initialChatContext,
    this.standalone = false,
    this.standaloneTitle,
    this.visible = true,
    this.onOpenRecordings,
    this.onExit,
    this.onOpenProfile,
    this.onSaveGeneratedDraft,
  });

  @override
  State<ChatPage> createState() => ChatPageState();
}

class ChatPageState extends State<ChatPage> with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  TextEditingController textController = TextEditingController();
  late ScrollController scrollController;
  late FocusNode textFieldFocusNode;

  bool _isInitialLoad = true;
  bool _hasInitialScrolled = false;
  double _lastBottomInset = 0;
  MessageProvider? _messageProvider;

  ChatScrollMode _chatScrollMode = ChatScrollMode.followingBottom;
  bool _showLatestJump = false;
  Timer? _latestJumpIdleTimer;
  final List<Timer> _pendingScrollTimers = [];
  bool _postFrameScrollPending = false;
  bool _postFrameScrollAnimated = false;
  bool _postFrameScrollForce = false;
  final List<Timer> _ownedLifecycleTimers = [];
  bool _isProgrammaticScroll = false;
  int _lastObservedMessageCount = 0;
  int _sendTurn = 0;
  String? _lastObservedMessageId;
  int _lastObservedTextLength = 0;
  int _lastObservedContentBlockCount = 0;

  var prefs = SharedPreferencesUtil();
  late List<App> apps;

  final scaffoldKey = GlobalKey<ScaffoldState>();

  String? _selectedContext;
  bool _quotaSheetShown = false;
  ChatPageContext? _chatScope;
  ServerMessage? _generatedDraftReply;
  bool _savingGeneratedDraft = false;
  Timer? _draftSaveTimer;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    WidgetsBinding.instance.addObserver(this);
    if (widget.initialDraft != null) {
      textController.text = widget.initialDraft!;
    } else if (prefs.chatMessageDraft.isNotEmpty) {
      // Keep typed input across app close/kill; cleared only after a send is
      // accepted (see _sendMessageUtil).
      textController.text = prefs.chatMessageDraft;
    }
    textController.addListener(_scheduleDraftSave);
    apps = prefs.appsList;
    scrollController = ScrollController();
    textFieldFocusNode = FocusNode();
    textFieldFocusNode.addListener(() {
      if (textFieldFocusNode.hasFocus) {
        // Keep the live edge visible when the keyboard opens only if the reader is following.
        _scheduleModeAwareScroll(delayMs: 300, animated: true);
      }
    });

    SchedulerBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      var provider = context.read<MessageProvider>();
      _messageProvider = provider;
      _updateReadAloudVisibility();
      // Listen for quota exceeded from any send path (text or voice)
      provider.addListener(_onMessageProviderChanged);
      _observeMessagesForAutoScroll(provider);
      // Every entry resumes the current conversation, including while a reply or voice send is active.
      if (provider.messages.isEmpty && !provider.isFreshChat) {
        provider.refreshMessages();
      }
      // Fetch enabled chat apps
      provider.fetchChatApps();
      if (widget.initialChatContext != null) {
        setState(() => _chatScope = widget.initialChatContext);
      }
      // Sync Apple Health data if connected (ensures fresh data for health queries)
      _syncAppleHealthIfConnected();
      // Auto-start voice recording if requested (e.g., from home chat bar mic button)
      if (widget.autoStartVoice && _isInitialLoad) {
        _runLater(const Duration(milliseconds: 300), () {
          context.read<VoiceRecorderProvider>().startRecording();
        });
      } else if (_isInitialLoad && widget.initialDraft != null) {
        // Auto-focus the text field only on initial load, not on app switches
        _runLater(const Duration(milliseconds: 300), () {
          final voiceRecorderProvider = context.read<VoiceRecorderProvider>();
          if (!voiceRecorderProvider.isActive && _isInitialLoad) {
            textFieldFocusNode.requestFocus();
          }
        });
      }
      // Handle auto-message from notification (e.g., daily reflection or goal advice)
      // This sends a message FROM Omi AI, not from the user
      if (widget.autoMessage != null && widget.autoMessage!.isNotEmpty && mounted) {
        // Wait for messages to load first, then add auto-message
        _runLater(const Duration(milliseconds: 800), () {
          final aiMessage = ServerMessage(
            const Uuid().v4(),
            DateTime.now(),
            widget.autoMessage!,
            MessageSender.ai,
            MessageType.text,
            null,
            false,
            [],
            [],
            [],
            askForNps: false,
          );
          context.read<MessageProvider>().addMessage(aiMessage);
          // Scroll after the message is added and rendered only while following.
          _scheduleModeAwareScroll(delayMs: 100);
        });
      }
    });
    super.initState();
  }

  @override
  void didUpdateWidget(covariant ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) {
      _updateReadAloudVisibility();
      if (!widget.visible) {
        textFieldFocusNode.unfocus();
      } else if (_chatScrollMode == ChatScrollMode.followingBottom) {
        _schedulePostFrameModeAwareScroll();
      }
      if (widget.visible) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.visible) _onMessageProviderChanged();
        });
      }
    }
  }

  bool get _canPresentChatUi => mounted && widget.visible && ModalRoute.of(context)?.isCurrent != false;

  void focusComposer() {
    if (!mounted) return;
    textFieldFocusNode.requestFocus();
  }

  void startVoiceMode() {
    if (!mounted) return;
    textFieldFocusNode.unfocus();
    context.read<VoiceRecorderProvider>().startRecording();
  }

  void _updateReadAloudVisibility() {
    _messageProvider?.readAloud.setChatVisible(
      this,
      widget.visible && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
    );
  }

  void _onMessageProviderChanged() {
    final provider = context.read<MessageProvider>();
    _observeMessagesForAutoScroll(provider);
    if (_canPresentChatUi && provider.isChatQuotaExceeded && !_quotaSheetShown) {
      _quotaSheetShown = true;
      if (provider.chatAtCap == null) _showPlansSheetOnQuotaExceeded();
    } else if (!provider.isChatQuotaExceeded) {
      _quotaSheetShown = false;
    }
  }

  /// Coalesce draft writes; SharedPreferences on every keystroke is wasteful.
  void _scheduleDraftSave() {
    _draftSaveTimer?.cancel();
    _draftSaveTimer = Timer(const Duration(milliseconds: 300), _persistDraft);
  }

  void _persistDraft() {
    if (!mounted) return;
    prefs.chatMessageDraft = textController.text;
  }

  /// The keyboard shrinks the viewport after the initial jump to the bottom,
  /// which leaves the transcript parked mid-way (the list keeps its pixel offset
  /// while maxScrollExtent grows). Re-pin to the live edge on every inset change
  /// while the reader is following, so opening chat always lands on the last
  /// message regardless of keyboard animation timing.
  @override
  void didChangeMetrics() {
    final view = View.of(context);
    final bottomInset = view.viewInsets.bottom / view.devicePixelRatio;
    if ((bottomInset - _lastBottomInset).abs() < 1) return;
    _lastBottomInset = bottomInset;
    if (_chatScrollMode != ChatScrollMode.followingBottom) return;
    _schedulePostFrameModeAwareScroll();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _updateReadAloudVisibility();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _messageProvider?.readAloud.setChatVisible(this, false);
    _messageProvider?.removeListener(_onMessageProviderChanged);
    _cancelOwnedLifecycleTimers();
    _latestJumpIdleTimer?.cancel();
    _cancelPendingScrolls();
    if (_draftSaveTimer?.isActive ?? false) _persistDraft();
    _draftSaveTimer?.cancel();
    textController.dispose();
    scrollController.dispose();
    textFieldFocusNode.dispose();
    super.dispose();
  }

  void _runLater(Duration delay, VoidCallback callback) {
    late final Timer timer;
    timer = Timer(delay, () {
      _ownedLifecycleTimers.remove(timer);
      if (!mounted) return;
      callback();
    });
    _ownedLifecycleTimers.add(timer);
  }

  void _cancelOwnedLifecycleTimers() {
    for (final timer in _ownedLifecycleTimers) {
      timer.cancel();
    }
    _ownedLifecycleTimers.clear();
  }

  void _syncAppleHealthIfConnected() async {
    final appleHealthService = AppleHealthService();
    if (appleHealthService.isAvailable) {
      final integrationProvider = context.read<IntegrationProvider>();
      await integrationProvider.ensureLoaded();
      if (!mounted) return;
      if (integrationProvider.isAppConnected(IntegrationApp.appleHealth)) {
        debugPrint('🍎 [Apple Health] Starting auto-sync on chat open…');
        final success = await appleHealthService.syncHealthDataToBackend(days: 7);
        debugPrint('🍎 [Apple Health] Auto-sync ${success ? "completed" : "failed"}');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    return ChatEntrance(
      child: Selector2<MessageProvider, ConnectivityProvider, Object>(
        // Streamed text belongs to its message slot, not the header, composer,
        // or transcript membership. Keep this key independent of reply text.
        selector: (_, provider, connectivity) => (
          provider,
          provider.messages,
          provider.messages.length,
          provider.messages.isEmpty ? null : _chatMessageRowKey(provider.messages.last),
          provider.isLoadingMessages,
          provider.hasCachedMessages,
          provider.isClearingChat,
          provider.firstTimeLoadingText,
          provider.historyProblem,
          provider.hasOlderMessages,
          provider.loadingOlderMessages,
          provider.canSwitchChat,
          provider.chatApps,
          provider.chatApps.length,
          provider.chatAtCap,
          provider.chatMutationInProgress,
          provider.canStopReply,
          provider.sendingMessage,
          provider.isUploadingFiles,
          provider.selectedFiles.length,
          // A follow-up is only shown after the reply finishes.
          provider.chatMutationInProgress || provider.messages.isEmpty ? null : provider.messages.last.followUpQuestion,
          connectivity.isConnected,
        ),
        builder: (context, _, child) {
          final provider = context.read<MessageProvider>();
          final connectivityProvider = context.read<ConnectivityProvider>();
          final ios = defaultTargetPlatform == TargetPlatform.iOS;
          final isPushed = widget.standaloneTitle != null || !(ModalRoute.of(context)?.isFirst ?? true);
          // Empty, the sheet is glass over the blurred page underneath (chat_route.dart); once there
          // is a transcript it turns solid so long answers stay readable.
          final isGlass = !widget.standalone &&
              provider.messages.isEmpty &&
              !provider.isLoadingMessages &&
              !provider.isClearingChat;
          final PreferredSizeWidget appBar;
          if (widget.standalone) {
            final selectedAppId = context.select<AppProvider?, String?>((a) => a?.selectedChatAppId);
            final selectedApp =
                selectedAppId == null ? null : provider.chatApps.firstWhereOrNull((app) => app.id == selectedAppId);
            final headerTitle = widget.standaloneTitle ?? selectedApp?.getName() ?? context.l10n.askOmi;
            final showBack = isPushed || widget.onExit != null;
            final headerContent = SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xxs, OmiSpacing.sm, 0),
                child: Row(
                  children: [
                    if (showBack) ...[
                      OmiBackButton.circled(
                        onPressed: isPushed ? null : widget.onExit,
                        color: HmColors.text,
                        fillColor: HmColors.isDark ? HmColors.tabBarGlass : HmColors.glassStrong,
                        border: Border.all(
                          color: HmColors.isDark ? HmColors.tabBarBorder : HmColors.glassBorder,
                          width: 1.0,
                        ),
                        boxShadow: HmColors.cardShadowForTheme,
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Row(
                          mainAxisAlignment: ios ? MainAxisAlignment.start : MainAxisAlignment.center,
                          children: [
                            if (selectedApp != null && widget.standaloneTitle == null)
                              ChatAppAvatar(app: selectedApp)
                            else
                              HmBreathingOrb(size: isPushed ? 28 : 32),
                            const SizedBox(width: 10),
                            Flexible(
                              child: ios && selectedApp == null
                                  ? ChatHeadingText(title: widget.standaloneTitle)
                                  : Text(
                                      headerTitle,
                                      style: HmType.section,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    HmGlassIconButton(
                      icon: Icon(Icons.history_rounded, size: 18, color: HmColors.text),
                      label: context.l10n.pastChats,
                      onPressed: provider.canSwitchChat ? () => _openPastChats(provider) : null,
                    ),
                    if (!isPushed)
                      HmGlassIconButton(
                        icon: Icon(Icons.person_outline_rounded, size: 18, color: HmColors.text),
                        label: context.l10n.settings,
                        onPressed: () => SettingsDrawer.show(context),
                      ),
                    const SizedBox(width: 2),
                    HmGlassIconButton(
                      icon: Icon(Icons.add_rounded, size: 20, color: HmColors.text),
                      label: context.l10n.newChat,
                      onPressed: provider.canSwitchChat
                          ? () {
                              if (provider.startFreshChat()) _resetStandaloneDraft();
                            }
                          : null,
                    ),
                  ],
                ),
              ),
            );
            appBar = PreferredSize(
              preferredSize: const Size.fromHeight(56),
              child: headerContent,
            );
          } else {
            appBar = ChatHeader(provider: provider);
          }
          final scaffold = Scaffold(
            key: scaffoldKey,
            backgroundColor: Colors.transparent,
            appBar: appBar,
            endDrawer: ChatAppsDrawer(
              onSelectApp: (id) => _handleAppSelection(id, context.read<AppProvider>()),
              onEnableApps: _navigateToChatAppsPage,
              onDisableApp: _disableChatApp,
              onClearChat: _showClearChatDialog,
            ),
            onEndDrawerChanged: (isOpened) {
              if (isOpened) {
                // Unfocus text field when drawer opens
                textFieldFocusNode.unfocus();
              }
            },
            body: GestureDetector(
              onTap: () {
                FocusScope.of(context).unfocus();
              },
              child: LayoutBuilder(builder: (context, constraints) {
                final fitKeyboard = ios && widget.standalone;
                // The inner Scaffold has already removed the keyboard and header.
                // Keep typing and send controls together, even with attachments.
                final height = constraints.maxHeight;
                final composer = _buildComposer(
                  context,
                  provider,
                  connectivityProvider,
                  availableHeight: fitKeyboard ? height : null,
                );
                return Column(
                  children: [
                    if (provider.historyProblem != null || provider.hasOlderMessages)
                      ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: fitKeyboard ? height * .25 : double.infinity),
                        child: SingleChildScrollView(
                          primary: false,
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            if (provider.historyProblem != null)
                              OmiErrorState(
                                  message: context.l10n.somethingWentWrong, onRetry: provider.refreshMessages),
                            if (provider.hasOlderMessages)
                              TextButton(
                                key: const Key('chat_load_older'),
                                onPressed: provider.loadingOlderMessages || !provider.canSwitchChat
                                    ? null
                                    : () => _loadOlderMessages(provider),
                                child: provider.loadingOlderMessages
                                    ? const OmiSpinner(size: OmiSpinnerSize.small)
                                    : Text(context.l10n.showMore),
                              ),
                          ]),
                        ),
                      ),
                    // Messages area - takes up remaining space
                    Expanded(
                      child: provider.isLoadingMessages && !provider.hasCachedMessages
                          ? OmiLoadingState(label: provider.firstTimeLoadingText)
                          : provider.isClearingChat
                              ? OmiLoadingState(label: context.l10n.deletingMessages)
                              : (provider.messages.isEmpty)
                                  ? ChatGreeting(
                                      isConnected: connectivityProvider.isConnected,
                                      name: prefs.givenName,
                                      standalone: widget.standalone,
                                      onOpenRecordings: widget.onOpenRecordings,
                                      onStarter: widget.standalone
                                          ? (prompt) {
                                              if (provider.canSwitchChat && !provider.isUploadingFiles) {
                                                _sendMessageUtil(prompt);
                                              }
                                            }
                                          : null,
                                    )
                                  : _buildTranscript(provider),
                    ),
                    if (fitKeyboard)
                      ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: height * .75),
                        child: SingleChildScrollView(
                          primary: false,
                          reverse: true,
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            const ChatBudgetPause(),
                            composer,
                          ]),
                        ),
                      )
                    else ...[
                      const ChatBudgetPause(),
                      composer,
                    ],
                  ],
                );
              }),
            ),
          );
          if (widget.standalone) {
            final page = HmBackground(washHeight: 420, child: scaffold);
            // The chat tab lives in an IndexedStack and has no route to swipe back.
            if (!ios || widget.onExit == null) return page;
            return _ChatTabBackSwipe(onExit: widget.onExit!, child: page);
          }
          return AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOut,
            color: isGlass ? Colors.transparent : (ios ? HmColors.page : OmiColors.surface0),
            child: scaffold,
          );
        },
      ),
    );
  }

  void _resetStandaloneDraft() {
    _draftSaveTimer?.cancel();
    textController.clear();
    textFieldFocusNode.unfocus();
    setState(() {
      _chatScope = null;
      _hasInitialScrolled = false;
      _chatScrollMode = ChatScrollMode.followingBottom;
    });
  }

  Future<void> _openPastChats(MessageProvider provider) async {
    textFieldFocusNode.unfocus();
    final session = await showOmiSurfaceSheet<ChatSessionSummary>(
      context: context,
      surface: () => defaultTargetPlatform == TargetPlatform.iOS ? HmColors.page : OmiColors.surface0,
      builder: (context) => FractionallySizedBox(heightFactor: .82, child: _PastChats(api: provider.chatSessionsApi)),
    );
    if (!mounted || session == null) return;
    if (await provider.openChatSession(session) && mounted) {
      _resetStandaloneDraft();
      _resumeFollowingAndScroll();
    }
  }

  Future<void> _loadOlderMessages(MessageProvider provider) async {
    final before = scrollController.hasClients ? scrollController.position.maxScrollExtent : 0.0;
    final offset = scrollController.hasClients ? scrollController.offset : 0.0;
    _chatScrollMode = ChatScrollMode.freeScrolling;
    await provider.loadOlderMessages();
    if (!mounted) return;
    if (provider.historyProblem != null) OmiFeedback.error(context, context.l10n.somethingWentWrong);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scrollController.hasClients) return;
      final max = scrollController.position.maxScrollExtent;
      scrollController.jumpTo((offset + max - before).clamp(0.0, max));
    });
  }

  Widget _buildTranscript(MessageProvider provider) {
    // Keyboard animation changes constraints, not transcript membership.
    final messageKeys = [for (final message in provider.messages) _chatMessageRowKey(message)];
    return LayoutBuilder(
      builder: (context, constraints) {
        return Theme(
          data: Theme.of(context).copyWith(
            textSelectionTheme: TextSelectionThemeData(
              selectionColor: OmiColors.textPrimary.withValues(alpha: 0.3),
              selectionHandleColor: OmiColors.accent,
            ),
          ),
          // Tight width: under the Column's loose constraints this Stack
          // otherwise shrink-wraps to its only non-positioned child (the
          // jump-to-latest chip, ~100pt), and every message collapses to a
          // character-wide column whenever that chip is visible.
          child: SizedBox(
            width: constraints.maxWidth,
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                Positioned.fill(
                  child: NotificationListener<ScrollNotification>(
                    onNotification: _handleScrollNotification,
                    child: ListView.custom(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(18, 16, 18, ChatScrollPolicy.transcriptBottomPadding),
                      childrenDelegate: _StableChatMessageDelegate(
                        messageKeys: messageKeys,
                        builder: (context, chatIndex) {
                          if (!_hasInitialScrolled && provider.messages.isNotEmpty) {
                            _hasInitialScrolled = true;
                            _schedulePostFrameModeAwareScroll();
                          }
                          return _ChatMessageSlot(
                            key: messageKeys[chatIndex],
                            standalone: widget.standalone,
                            index: chatIndex,
                            sendMessage: _sendMessageUtil,
                            onAskOmi: (text) {
                              setState(() {
                                _selectedContext = text;
                              });
                              textFieldFocusNode.requestFocus();
                            },
                            updateConversation: (ServerConversation conversation) {
                              context.read<ConversationProvider>().updateConversation(conversation);
                            },
                            onRetry: _retryReply,
                          );
                        },
                      ),
                    ),
                  ),
                ),
                if (_chatScrollMode == ChatScrollMode.freeScrolling && _showLatestJump) _buildJumpToLatestButton(),
              ],
            ),
          ),
        );
      },
    );
  }

  /// The composer card: the field (or the voice waveform) on top; attach, who answers, and the
  /// mic or send button underneath.
  Widget _buildComposer(
    BuildContext context,
    MessageProvider provider,
    ConnectivityProvider connectivityProvider, {
    double? availableHeight,
  }) {
    if (provider.chatAtCap != null) return const SizedBox.shrink();
    return Consumer<VoiceRecorderProvider>(
      builder: (context, voiceRecorderProvider, child) {
        final voiceActive = widget.visible && voiceRecorderProvider.isActive;
        final recording = voiceRecorderProvider.state == VoiceRecorderState.recording;
        final latest = provider.messages.isEmpty ? null : provider.messages.last;
        final followUp = latest != null &&
                latest.sender == MessageSender.ai &&
                !provider.isReplyFailed(latest) &&
                !provider.chatMutationInProgress &&
                !provider.isLoadingMessages &&
                !provider.isClearingChat
            ? latest.followUpQuestion
            : null;
        final compactFollowUp =
            (availableHeight ?? (MediaQuery.sizeOf(context).height - MediaQuery.viewInsetsOf(context).bottom)) < 400;
        final lineHeight = MediaQuery.textScalerOf(context).scale(OmiType.callout.fontSize!) * 1.3;
        final maxLines = availableHeight == null ? 8 : (availableHeight * .35 / lineHeight).floor().clamp(1, 8);
        final useHmComposer = widget.standalone || defaultTargetPlatform == TargetPlatform.iOS;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Selected images display above the composer
            const ChatSelectedFilesStrip(),
            if (!connectivityProvider.isConnected) const _OfflineHint(),
            if (widget.onSaveGeneratedDraft != null &&
                latest != null &&
                latest.id == _generatedDraftReply?.id &&
                !provider.chatMutationInProgress)
              Padding(
                padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xs, OmiSpacing.md, 0),
                child: OmiButton.secondary(
                  label: Localizations.localeOf(context).languageCode == 'zh' ? '将回复存为草稿' : 'Save reply as draft',
                  leading: const Icon(Icons.save_outlined, size: 16),
                  size: OmiButtonSize.compact,
                  isLoading: _savingGeneratedDraft,
                  onPressed: _savingGeneratedDraft
                      ? null
                      : () async {
                          setState(() => _savingGeneratedDraft = true);
                          try {
                            final saved = await widget.onSaveGeneratedDraft!(context, latest.text);
                            if (mounted && saved && _generatedDraftReply?.id == latest.id) {
                              setState(() => _generatedDraftReply = null);
                            }
                          } finally {
                            if (mounted) setState(() => _savingGeneratedDraft = false);
                          }
                        },
                ),
              ),
            // Scope chip (#4515) — clears an active conversation scope (Ask about this)
            Builder(
              builder: (context) {
                final scope = _chatScope;
                final hasConversation = scope?.type == 'conversation' && (scope?.id?.isNotEmpty ?? false);
                final showModes = !widget.standalone &&
                    defaultTargetPlatform == TargetPlatform.iOS &&
                    (scope == null || scope.title == null);
                if (!hasConversation && !showModes && scope?.title == null) return const SizedBox.shrink();
                final l10n = context.l10n;
                final zh = Localizations.localeOf(context).languageCode == 'zh';
                final modes = {
                  ChatRequestMode.memory: zh ? '记忆问答' : 'Memory Q&A',
                  ChatRequestMode.personalIp: zh ? 'IP 选题' : 'Content ideas',
                  ChatRequestMode.health: zh ? '健康数据' : 'Health data',
                };
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        if (hasConversation || scope?.title != null)
                          _ComposerChip(
                            label: l10n.chatScopeAbout(scope!.title ?? l10n.conversationTab),
                            onRemove: () => setState(() => _chatScope = null),
                          ),
                        if (showModes)
                          for (final entry in modes.entries)
                            Padding(
                              padding: const EdgeInsetsDirectional.only(end: OmiSpacing.xs),
                              child: OmiFilterChip(
                                label: entry.value,
                                selected: scope?.mode == entry.key,
                                selectedFill: HmColors.primarySoft,
                                selectedInk: HmColors.primary,
                                idleFill: HmColors.card,
                                idleInk: HmColors.textSecondary,
                                onSelected: () => setState(
                                  () => _chatScope = ChatPageContext(type: 'recap', mode: entry.key),
                                ),
                              ),
                            ),
                      ],
                    ),
                  ),
                );
              },
            ),
            if (!widget.standalone &&
                provider.messages.isEmpty &&
                !provider.isLoadingMessages &&
                !provider.isClearingChat)
              ChatSuggestions(
                isConnected: connectivityProvider.isConnected,
                hasExistingData: _chatScope != null ||
                    (context.watch<ConversationProvider?>()?.conversations.isNotEmpty ?? false) ||
                    (context.watch<MemoriesProvider?>()?.memories.isNotEmpty ?? false),
                onSelected: (prompt) {
                  textController.value = TextEditingValue(
                    text: prompt,
                    selection: TextSelection.collapsed(offset: prompt.length),
                  );
                  textFieldFocusNode.requestFocus();
                  OmiHaptics.selection();
                },
              ),
            if (followUp != null && connectivityProvider.isConnected && !voiceActive)
              Padding(
                key: const Key('chat_followup_suggestions'),
                padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.sm, vertical: OmiSpacing.xs),
                child: ChatFollowUpChip(
                  question: followUp,
                  onSend: _sendMessageUtil,
                  maxLines: compactFollowUp ? 1 : 2,
                ),
              ),
            ChatComposerEntrance(
              bottom: true,
              maintainBottomViewPadding: false,
              child: Container(
                margin: EdgeInsets.fromLTRB(
                  useHmComposer ? OmiSpacing.md : 10,
                  provider.selectedFiles.isNotEmpty ? 0 : 8,
                  useHmComposer ? OmiSpacing.md : 10,
                  10,
                ),
                padding: widget.standalone && !voiceActive
                    ? const EdgeInsets.symmetric(horizontal: 6, vertical: 4)
                    : EdgeInsets.fromLTRB(16, useHmComposer ? 6 : 8, 6, 4),
                decoration: useHmComposer
                    ? BoxDecoration(
                        color: HmColors.isDark ? HmColors.tabBarGlass : HmColors.glassStrong,
                        borderRadius: const BorderRadius.all(Radius.circular(26)),
                        border: Border.all(
                            color: HmColors.isDark ? HmColors.tabBarBorder : HmColors.glassBorder, width: 1.0),
                        boxShadow: HmColors.cardShadowForTheme,
                      )
                    : BoxDecoration(
                        color: OmiColors.surface1,
                        borderRadius: const BorderRadius.all(Radius.circular(24)),
                        border: Border.all(color: OmiColors.border),
                        boxShadow: kChatComposerShadow,
                      ),
                child: Builder(
                  builder: (context) {
                    final singleRowStandalone = widget.standalone && !voiceActive;
                    final composerField = Theme(
                      data: Theme.of(context).copyWith(
                        textSelectionTheme: TextSelectionThemeData(
                          selectionColor: OmiColors.textSecondary.withValues(alpha: 0.4),
                          selectionHandleColor: OmiColors.textPrimary,
                        ),
                      ),
                      child: TextField(
                        key: const ValueKey('omi.chat.input'),
                        enabled: true,
                        controller: textController,
                        focusNode: textFieldFocusNode,
                        obscureText: false,
                        textAlign: TextAlign.start,
                        decoration: InputDecoration(
                          hintText: widget.standalone
                              ? (Localizations.localeOf(context).languageCode == 'zh'
                                  ? '结合录音、心率与图谱随便问问'
                                  : 'Ask about recordings, heart rate, or your memories')
                              : context.l10n.askAnything,
                          hintStyle: OmiType.callout.copyWith(color: OmiColors.textTertiary),
                          border: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          contentPadding: singleRowStandalone
                              ? const EdgeInsets.symmetric(vertical: 11, horizontal: 4)
                              : const EdgeInsets.only(top: 6, bottom: 4, right: 10),
                          isDense: true,
                        ),
                        minLines: 1,
                        maxLines: maxLines,
                        keyboardType: TextInputType.multiline,
                        textCapitalization: TextCapitalization.sentences,
                        style: OmiType.callout.copyWith(height: 1.3),
                      ),
                    );
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_selectedContext != null && !voiceActive)
                          Padding(
                            padding: singleRowStandalone ? const EdgeInsets.fromLTRB(10, 4, 10, 2) : EdgeInsets.zero,
                            child: _SelectedTextChip(
                              text: _selectedContext!,
                              onRemove: () => setState(() => _selectedContext = null),
                            ),
                          ),
                        if (voiceActive)
                          Padding(
                            padding: const EdgeInsets.only(right: 10, top: 4),
                            child: VoiceRecorderWidget(
                              onTranscriptReady: (transcript, autoSend) {
                                if (!mounted) return;
                                textController.text = transcript;
                                voiceRecorderProvider.close();
                                this.context.read<MessageProvider>().setNextMessageOriginIsVoice(true);
                                if (autoSend && transcript.trim().isNotEmpty) {
                                  _sendMessageUtil(transcript.trim());
                                }
                              },
                              onClose: () {
                                voiceRecorderProvider.close();
                              },
                            ),
                          )
                        else if (!singleRowStandalone)
                          composerField,
                        Row(
                          crossAxisAlignment: singleRowStandalone ? CrossAxisAlignment.end : CrossAxisAlignment.center,
                          children: [
                            if (singleRowStandalone) ...[
                              _buildAttachButton(),
                              const SizedBox(width: 2),
                              Expanded(child: composerField),
                              const SizedBox(width: 4),
                            ] else ...[
                              Transform.translate(
                                // Line up the circle with the text inset, inside its 44pt target.
                                offset: const Offset(-10, 0),
                                child: voiceActive
                                    ? ChatComposerSideButton(
                                        key: const ValueKey('omi.chat.voice.discard'),
                                        icon: const Icon(Icons.close),
                                        label: context.l10n.chatDiscardRecording,
                                        onPressed: () {
                                          OmiHaptics.light();
                                          voiceRecorderProvider.discardRecording();
                                        },
                                      )
                                    : _buildAttachButton(),
                              ),
                              if (!voiceActive)
                                Expanded(
                                  child: Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: Transform.translate(
                                      offset: const Offset(-10, 0),
                                      child: _buildAppChip(context, provider),
                                    ),
                                  ),
                                )
                              else
                                const Spacer(),
                            ],
                            // Stop fills the draft; Send transcribes and sends.
                            if (recording)
                              ChatComposerRoundButton(
                                standalone: widget.standalone,
                                buttonKey: const ValueKey('omi.chat.voice.transcribe'),
                                icon: const Icon(Icons.stop),
                                label: context.l10n.stopRecording,
                                onPressed: () {
                                  OmiHaptics.light();
                                  voiceRecorderProvider.processRecording();
                                },
                              ),
                            if (recording)
                              ChatComposerRoundButton(
                                standalone: widget.standalone,
                                buttonKey: const ValueKey('omi.chat.voice.send'),
                                icon: const FaIcon(FontAwesomeIcons.arrowUp),
                                label: context.l10n.chatSendMessage,
                                onPressed: () {
                                  OmiHaptics.medium();
                                  voiceRecorderProvider.requestAutoSendOnNextTranscript();
                                  voiceRecorderProvider.processRecording();
                                },
                              ),
                            // Mic and send follow the draft. Keeping that listen local avoids
                            // rebuilding the transcript on every keystroke.
                            if (!voiceActive)
                              ValueListenableBuilder<TextEditingValue>(
                                valueListenable: textController,
                                builder: (context, value, child) {
                                  // While Omi answers, the empty composer offers Stop.
                                  if (value.text.isEmpty && provider.canStopReply) {
                                    return ChatComposerRoundButton(
                                      standalone: widget.standalone,
                                      buttonKey: const ValueKey('omi.chat.stop'),
                                      icon: const Icon(Icons.stop),
                                      label: context.l10n.stop,
                                      onPressed: () {
                                        OmiHaptics.light();
                                        provider.stopReply();
                                      },
                                    );
                                  }
                                  if (value.text.isEmpty) {
                                    return ChatComposerRoundButton(
                                      standalone: widget.standalone,
                                      icon: const FaIcon(FontAwesomeIcons.microphone),
                                      label: context.l10n.startVoiceRecording,
                                      onPressed: () {
                                        OmiHaptics.light();
                                        FocusScope.of(context).unfocus();
                                        voiceRecorderProvider.startRecording();
                                      },
                                    );
                                  }
                                  final hasText = value.text.trim().isNotEmpty;
                                  // A message sent while Omi answers replaces that reply.
                                  if (!hasText || (provider.sendingMessage && !provider.canStopReply)) {
                                    return const SizedBox.shrink();
                                  }
                                  final canSend = !provider.isUploadingFiles && connectivityProvider.isConnected;
                                  return ChatComposerRoundButton(
                                    standalone: widget.standalone,
                                    buttonKey: const ValueKey('omi.chat.send'),
                                    icon: const FaIcon(FontAwesomeIcons.arrowUp),
                                    label: context.l10n.chatSendMessage,
                                    onPressed: canSend
                                        ? () {
                                            OmiHaptics.medium();
                                            final message = value.text.trim();
                                            if (message.isEmpty) return;
                                            _sendMessageUtil(message);
                                          }
                                        : null,
                                  );
                                },
                              ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _pickRecording() async {
    if (!mounted) return;
    final owner = SharedPreferencesUtil().uid;
    final recording = await showOmiSheet<ServerConversation>(
      context: context,
      title: context.l10n.recordings,
      builder: (_) => const ChatRecordingPicker(),
    );
    if (!mounted || recording == null || owner != SharedPreferencesUtil().uid) return;
    final title = recording.structured.title.trim();
    setState(() => _chatScope = ChatPageContext(
          type: 'conversation',
          id: recording.id,
          title: title.isEmpty ? context.l10n.untitledConversation : title,
        ));
  }

  Widget _buildAttachButton() {
    void pickFile(void Function(MessageProvider) pick) {
      if (!mounted) return;
      OmiHaptics.selection();
      final messages = context.read<MessageProvider>();
      if (messages.selectedFiles.length >= 4) {
        OmiFeedback.info(context, context.l10n.maxFilesLimit);
        return;
      }
      pick(messages);
    }

    return PullDownButton(
      itemBuilder: (context) => [
        if (defaultTargetPlatform == TargetPlatform.iOS)
          PullDownMenuItem(
            title: context.l10n.recordings,
            iconWidget: const Icon(Icons.graphic_eq_rounded, size: 16),
            onTap: _pickRecording,
          ),
        PullDownMenuItem(
          title: context.l10n.takePhoto,
          iconWidget: const FaIcon(FontAwesomeIcons.camera, size: 16),
          onTap: () => pickFile((messages) => messages.captureImage()),
        ),
        PullDownMenuItem(
          title: context.l10n.photoLibrary,
          iconWidget: const FaIcon(FontAwesomeIcons.images, size: 16),
          onTap: () => pickFile((messages) => messages.selectImage()),
        ),
        PullDownMenuItem(
          title: context.l10n.chooseFile,
          iconWidget: const FaIcon(FontAwesomeIcons.folder, size: 16),
          onTap: () => pickFile((messages) => messages.selectFile()),
        ),
      ],
      position: PullDownMenuPosition.automatic,
      buttonBuilder: (context, showMenu) => ChatComposerSideButton(
        icon: const FaIcon(FontAwesomeIcons.paperclip),
        label: context.l10n.chatAddAttachment,
        onPressed: () async {
          OmiHaptics.light();
          if (textFieldFocusNode.hasFocus) {
            FocusScope.of(context).unfocus();
            await Future.delayed(const Duration(milliseconds: 280));
            if (!context.mounted) return;
          }
          showMenu();
        },
      ),
    );
  }

  /// Omi, or the chat app picked for this thread; opens the chat apps drawer.
  Widget _buildAppChip(BuildContext context, MessageProvider provider) {
    return Consumer<AppProvider>(
      builder: (context, appProvider, _) {
        final selectedApp = provider.chatApps.firstWhereOrNull((app) => app.id == appProvider.selectedChatAppId);
        return ChatAppChip(
          name: selectedApp != null ? selectedApp.getName() : context.l10n.omiAppName,
          avatar: selectedApp != null ? ChatAppAvatar(app: selectedApp) : const ChatOmiAvatar(),
          onPressed: _openChatAppsDrawer,
        );
      },
    );
  }

  void _openChatAppsDrawer() {
    OmiHaptics.selection();
    FocusScope.of(context).unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) => scaffoldKey.currentState?.openEndDrawer());
  }

  _sendMessageUtil(String text) async {
    final scope = _chatScope;
    var provider = context.read<MessageProvider>();
    // A new message while Omi is still answering stops that reply first. The
    // earlier message stays in the thread, so the next reply sees both.
    if (provider.canStopReply && !provider.isUploadingFiles) {
      final draft = textController.text;
      textController.clear();
      await provider.stopReply(superseded: true);
      if (!mounted) return;
      if (provider.chatMutationInProgress) {
        if (textController.text.isEmpty) textController.text = draft;
        return;
      }
    }
    // Guard against re-entry (rapid double-tap of send, voice→transcribeSuccess
    // race firing onTranscriptReady twice, etc.). Without this the chat could
    // submit the same text twice and the AI replies twice.
    // `isSwitchingChatApp` fences the whole app-switch window (raised when the
    // selection changes, cleared when the bootstrap read settles): a send in
    // that window would append the turn to the previous app's transcript while
    // the picker already shows the new app. Same-thread loading does not block
    // sending.
    if (provider.chatMutationInProgress || provider.isClearingChat || provider.isSwitchingChatApp) return;
    String? currentContext = _selectedContext;
    setState(() {
      _selectedContext = null;
    });
    // Remove focus from text field
    FocusManager.instance.primaryFocus?.unfocus();
    // Flush the composer draft synchronously: a pending debounce save must not
    // race the send. The persisted copy now provably holds this send's text,
    // so the post-send decision below can compare against it exactly.
    final draftText = textController.text;
    _draftSaveTimer?.cancel();
    prefs.chatMessageDraft = draftText;
    if (currentContext != null) {
      text = 'Context: "$currentContext"\n\n$text';
    }

    provider.setSendingMessage(true);
    provider.beginChatTurn();
    provider.addMessageLocally(text);
    textController.clear();
    // Clearing the composer for this send must not erase the recoverable draft.
    _draftSaveTimer?.cancel();

    _resumeFollowingAndScroll(delayMs: 300, animated: true);

    final turn = ++_sendTurn;
    final reply = await provider.sendMessageStreamToServer(text, context: scope);

    // Plans sheet is shown reactively via _onMessageProviderChanged listener

    // A newer message may already own the composer if this reply was replaced.
    if (turn != _sendTurn) return;
    provider.clearSelectedFiles();
    provider.setSendingMessage(false);
    // The persisted draft is cleared only once the server accepted the send: a
    // reply that arrived and did not fail. A failed reply, a quota refusal (no
    // reply at all) or an interrupted send keeps the draft so the text
    // survives a kill and is restored on reopen.
    final accepted = reply != null;
    _offerGeneratedDraft(reply);
    if (_draftSaveTimer?.isActive ?? false) _persistDraft();
    _draftSaveTimer?.cancel();
    // Never clobber a newer draft the user typed while this reply streamed:
    // the persisted copy is only replaced when it still holds this send's
    // composer text (accepted: clear it; failed: keep it restorable).
    final persisted = prefs.chatMessageDraft;
    if (persisted == draftText) {
      if (accepted) prefs.chatMessageDraft = '';
    } else if (persisted.isEmpty && !accepted) {
      prefs.chatMessageDraft = draftText;
    }
  }

  /// Sends the message behind a failed reply again (the reply's Try Again).
  Future<void> _retryReply(ServerMessage failed) async {
    final provider = context.read<MessageProvider>();
    if (provider.chatMutationInProgress || provider.isClearingChat || provider.isSwitchingChatApp) return;
    provider.setSendingMessage(true);
    _resumeFollowingAndScroll(animated: true);
    final turn = ++_sendTurn;
    final reply = await provider.retryFailedReply(failed);
    if (turn == _sendTurn) _offerGeneratedDraft(reply);
  }

  void _offerGeneratedDraft(ServerMessage? reply) {
    if (mounted && widget.onSaveGeneratedDraft != null && reply != null && reply.text.trim().isNotEmpty) {
      setState(() => _generatedDraftReply = reply);
    }
  }

  Future<void> _showPlansSheetOnQuotaExceeded() async {
    if (!_canPresentChatUi) return;
    final usage = context.read<UsageProvider>();
    // Refresh subscription data so the plans sheet is up-to-date
    usage.fetchSubscription();
    if (await PaywallRouter.openVariant(
      context,
      source: 'chat_quota_exceeded',
      canPresent: () => _canPresentChatUi,
    )) {
      return;
    }
    if (!mounted || !_canPresentChatUi) {
      _quotaSheetShown = false;
      return;
    }
    PlatformManager.instance.analytics.paywallOpened(
      'chat_quota_exceeded',
      currentPlan: usage.subscription?.subscription.plan.wireName ?? 'unknown',
    );
    final title = await plansSheetTitle(context);
    if (!mounted || !_canPresentChatUi) {
      _quotaSheetShown = false;
      return;
    }
    showOmiSheet<void>(
      context: context,
      title: title,
      padding: EdgeInsets.zero,
      builder: (_) => const _PlansSheetWrapper(analyticsSource: 'chat_quota_exceeded'),
    );
  }

  sendInitialAppMessage(App? app) async {
    // The provider outlives this page: release the composer even if the page closes mid-request.
    final provider = context.read<MessageProvider>();
    provider.setSendingMessage(true);
    _resumeFollowingAndScroll();
    try {
      final message = await getInitialAppMessage(app?.id);
      if (!mounted) return;
      provider.addMessage(message);
      _resumeFollowingAndScroll();
    } finally {
      provider.setSendingMessage(false);
    }
  }

  void _observeMessagesForAutoScroll(MessageProvider provider) {
    final messages = provider.messages;
    final count = messages.length;
    final lastMessage = messages.isNotEmpty ? messages.last : null;
    final lastId = lastMessage?.id;
    final textLength = lastMessage?.text.length ?? 0;
    final thinkingCount = lastMessage?.thinkings.length ?? 0;

    final addedMessages = count > _lastObservedMessageCount;
    final lastMessageChanged = lastId != _lastObservedMessageId;
    final streamedTextChanged = lastId == _lastObservedMessageId && textLength != _lastObservedTextLength;
    final streamedBlocksChanged = lastId == _lastObservedMessageId && thinkingCount != _lastObservedContentBlockCount;

    _lastObservedMessageCount = count;
    _lastObservedMessageId = lastId;
    _lastObservedTextLength = textLength;
    _lastObservedContentBlockCount = thinkingCount;

    if (count == 0) return;

    if (addedMessages && !_hasInitialScrolled) {
      _hasInitialScrolled = true;
      _schedulePostFrameModeAwareScroll();
      return;
    }

    if (_chatScrollMode == ChatScrollMode.followingBottom &&
        (addedMessages || lastMessageChanged || streamedTextChanged || streamedBlocksChanged)) {
      _schedulePostFrameModeAwareScroll(animated: streamedTextChanged || streamedBlocksChanged);
    }
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;

    final isUserScroll = notification is UserScrollNotification && notification.direction != ScrollDirection.idle;
    final isDragScroll = notification is ScrollUpdateNotification && notification.dragDetails != null;

    if (_isProgrammaticScroll && !isUserScroll && !isDragScroll) return false;

    final next = ChatScrollPolicy.nextMode(
      current: _chatScrollMode,
      isUserOrDragScroll: isUserScroll || isDragScroll,
      atLiveEdge: ChatScrollPolicy.atLiveEdge(notification.metrics),
    );
    if (next == null) {
      if (_chatScrollMode == ChatScrollMode.freeScrolling && (isUserScroll || isDragScroll)) {
        _showLatestJumpOnActivity();
      }
      return false;
    }

    _chatScrollMode = next;
    _cancelPendingScrolls();
    if (next == ChatScrollMode.freeScrolling) {
      _showLatestJumpOnActivity();
    } else {
      _latestJumpIdleTimer?.cancel();
      _showLatestJump = false;
    }
    if (mounted) setState(() {});
    return false;
  }

  void _showLatestJumpOnActivity() {
    _latestJumpIdleTimer?.cancel();
    if (!_showLatestJump) {
      _showLatestJump = true;
      if (mounted) setState(() {});
    }
    _latestJumpIdleTimer = Timer(const Duration(milliseconds: 2500), () {
      if (!mounted || _chatScrollMode != ChatScrollMode.freeScrolling) return;
      setState(() => _showLatestJump = false);
    });
  }

  Widget _buildJumpToLatestButton() {
    return ChatJumpToLatestButton(label: context.l10n.latest, onTap: () => _resumeFollowingAndScroll(animated: true));
  }

  void scrollToBottomOnSend() {
    _resumeFollowingAndScroll(animated: true);
  }

  void _resumeFollowingAndScroll({int delayMs = 0, bool animated = false}) {
    _cancelPendingScrolls();
    _latestJumpIdleTimer?.cancel();
    _showLatestJump = false;
    _chatScrollMode = ChatScrollMode.followingBottom;
    if (mounted) setState(() {});
    _scheduleModeAwareScroll(delayMs: delayMs, animated: animated, force: true);
  }

  void _schedulePostFrameModeAwareScroll({bool animated = false, bool force = false}) {
    _postFrameScrollAnimated = _postFrameScrollAnimated || animated;
    _postFrameScrollForce = _postFrameScrollForce || force;
    if (_postFrameScrollPending) return;
    _postFrameScrollPending = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _postFrameScrollPending = false;
      final shouldAnimate = _postFrameScrollAnimated;
      final shouldForce = _postFrameScrollForce;
      _postFrameScrollAnimated = false;
      _postFrameScrollForce = false;
      if (!mounted) return;
      _scheduleModeAwareScroll(delayMs: 0, animated: shouldAnimate, force: shouldForce);
    });
  }

  void _scheduleModeAwareScroll({int delayMs = 50, bool animated = false, bool force = false}) {
    final timer = Timer(Duration(milliseconds: delayMs), () {
      _pendingScrollTimers.removeWhere((candidate) => !candidate.isActive);
      if (!mounted) return;
      _scrollToBottom(animated: animated, force: force);
    });
    _pendingScrollTimers.add(timer);
  }

  void _cancelPendingScrolls() {
    _postFrameScrollAnimated = false;
    _postFrameScrollForce = false;
    for (final timer in _pendingScrollTimers) {
      timer.cancel();
    }
    _pendingScrollTimers.clear();
  }

  void scrollToBottom({bool animated = false}) {
    _scrollToBottom(animated: animated);
  }

  void _scrollToBottom({bool animated = false, bool force = false}) {
    if (!scrollController.hasClients) return;
    if (!force && _chatScrollMode != ChatScrollMode.followingBottom) return;

    final position = scrollController.position;
    final target = position.maxScrollExtent;
    final distance = (target - position.pixels).abs();
    if (distance <= 20) return;

    _isProgrammaticScroll = true;

    if (distance > 350 || !animated) {
      scrollController.jumpTo(target);
      _isProgrammaticScroll = false;
      return;
    }

    scrollController
        .animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOut)
        .whenComplete(() => _isProgrammaticScroll = false);
  }

  void _handleAppSelection(String? val, AppProvider provider) {
    if (val == null || val == provider.selectedChatAppId) {
      return;
    }

    // Unfocus the text field to prevent keyboard issues
    textFieldFocusNode.unfocus();

    // select app by id
    _selectApp(val, provider);
  }

  Future<void> _showClearChatDialog() async {
    if (!mounted) return;
    final l10n = context.l10n;
    // Clearing cannot be undone: confirm every time, with the verb on the button.
    final confirmed = await showOmiConfirm(
      context,
      title: l10n.clearChatQuestion,
      message: l10n.clearChatConfirm,
      confirmLabel: l10n.clearChat,
      destructive: true,
    );
    if (confirmed && mounted) context.read<MessageProvider>().clearChat();
  }

  Future<void> _navigateToChatAppsPage() async {
    if (!mounted) return;

    PlatformManager.instance.analytics.pageOpened('Chat Apps');
    // Navigate to chat capability apps page
    await routeToPage(
      context,
      CapabilityAppsPage(
        capability: AppCapability(id: 'chat', title: context.l10n.chatAssistantsTitle),
        apps: const [],
      ),
    );

    // Refresh chat apps when returning from the page
    if (mounted) {
      _refreshChatAppsFromLocal();
    }
  }

  void _refreshChatAppsFromLocal() {
    // Get enabled chat apps from local AppProvider immediately
    final appProvider = context.read<AppProvider>();
    final messageProvider = context.read<MessageProvider>();

    // Filter apps that are enabled and work with chat
    final localChatApps = appProvider.apps.where((app) => app.enabled && app.worksWithChat()).toList();

    // Update immediately with local data
    messageProvider.setChatApps(localChatApps);
  }

  /// Disables a chat app everywhere, with Undo (the same action as Disable on its detail page).
  Future<void> _disableChatApp(App app) async {
    final messageProvider = context.read<MessageProvider>();
    Navigator.of(context).maybePop(); // close the drawer so the Undo toast is visible
    await disableAppWithUndo(
      context,
      app,
      onHidden: () => messageProvider.removeChatApp(app.id),
      onRestored: () {
        if (messageProvider.chatApps.every((a) => a.id != app.id)) {
          messageProvider.setChatApps(List.of(messageProvider.chatApps)..add(app));
        }
      },
    );
  }

  void _selectApp(String appId, AppProvider appProvider) async {
    if (!mounted) return;

    // Mark that we're no longer on initial load to prevent auto-focus
    _isInitialLoad = false;

    // Store references before async operation
    final messageProvider = mounted ? context.read<MessageProvider>() : null;
    if (messageProvider == null || !messageProvider.canSwitchChat || context.read<VoiceRecorderProvider>().isActive) {
      return;
    }

    // Fence sends for the whole switch, starting here: after the selection
    // changes below there is a deliberate pre-read delay, and a send landing
    // in that window would target the new app while the old app's transcript
    // is still on screen (the later bootstrap read then returns early because
    // the send made chatMutationInProgress true, leaving the mixed transcript).
    messageProvider.markPendingAppSwitch();
    messageProvider.notifySwitchingChatApp();

    // Set the selected app
    appProvider.setSelectedChatAppId(appId);

    // Add a small delay to let the keyboard animation complete
    // This prevents the widget from being unmounted during the keyboard transition
    await Future.delayed(const Duration(milliseconds: 100));

    // Check if widget is still mounted after delay
    if (!mounted) return;

    // Perform async operation
    await messageProvider.refreshMessages(dropdownSelected: true);

    // Check if widget is still mounted before proceeding
    if (!mounted) return;

    // Get the selected app and send initial message if needed
    var app = appProvider.getSelectedApp();
    if (messageProvider.messages.isEmpty) {
      messageProvider.sendInitialAppMessage(app);
    }
  }
}

// Restrict the drag recognizer without placing a hit-test overlay over messages or controls.
class _ChatBackRecognizer extends HorizontalDragGestureRecognizer {
  double edgeWidth = 0;

  @override
  bool isPointerAllowed(PointerEvent event) => event.localPosition.dx <= edgeWidth && super.isPointerAllowed(event);
}

class _ChatTabBackSwipe extends StatefulWidget {
  const _ChatTabBackSwipe({required this.onExit, required this.child});

  final VoidCallback onExit;
  final Widget child;

  @override
  State<_ChatTabBackSwipe> createState() => _ChatTabBackSwipeState();
}

class _ChatTabBackSwipeState extends State<_ChatTabBackSwipe> with SingleTickerProviderStateMixin {
  late final _offset = AnimationController.unbounded(vsync: this, value: 0);
  bool _settling = false;

  Future<void> _finish(double width, {double velocity = 0, bool cancelled = false}) async {
    if (_settling) return;
    final distance = _offset.value;
    if (distance == 0) return;
    final exit = !cancelled && ((distance >= width * .22 && velocity > -400) || (distance >= 20 && velocity >= 500));
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    _settling = true;
    try {
      await _offset
          .animateTo(
            exit ? width : 0,
            duration: reduceMotion ? Duration.zero : Duration(milliseconds: exit ? 190 : 210),
            curve: Curves.easeOutCubic,
          )
          .orCancel;
    } on TickerCanceled {
      return;
    }
    if (!mounted) return;
    _settling = false;
    if (exit) widget.onExit();
    _offset.value = 0;
  }

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final width = media.size.width;
    return RawGestureDetector(
      gestures: {
        _ChatBackRecognizer: GestureRecognizerFactoryWithHandlers<_ChatBackRecognizer>(
          _ChatBackRecognizer.new,
          (gesture) => gesture
            ..edgeWidth = 32 + media.padding.left
            ..dragStartBehavior = DragStartBehavior.down
            ..onUpdate = (event) {
              if (!_settling) _offset.value = (_offset.value + event.delta.dx).clamp(0.0, width);
            }
            ..onEnd = (event) {
              unawaited(_finish(width, velocity: event.primaryVelocity ?? 0));
            }
            ..onCancel = () {
              unawaited(_finish(width, cancelled: true));
            },
        ),
      },
      child: ClipRect(
        child: AnimatedBuilder(
          animation: _offset,
          child: widget.child,
          builder: (context, child) => Transform.translate(offset: Offset(_offset.value, 0), child: child),
        ),
      ),
    );
  }
}

class _PastChats extends StatefulWidget {
  const _PastChats({required this.api});

  final ChatSessionsApi api;

  @override
  State<_PastChats> createState() => _PastChatsState();
}

class _PastChatsState extends State<_PastChats> {
  static const _pageSize = 50;
  final _sessions = <ChatSessionSummary>[];
  int _offset = 0;
  bool _loading = true;
  bool _failed = false;
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final result = await widget.api.list(offset: _offset, limit: _pageSize);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = result is ApiFailure<List<ChatSessionSummary>>;
      if (result case ApiSuccess(:final data, :final rejectedRows)) {
        _offset += data.length + rejectedRows;
        _hasMore = data.length + rejectedRows == _pageSize;
        _sessions.addAll(data.where((session) => !session.isChannelSession));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final locale = MaterialLocalizations.of(context);
    return SafeArea(
      child: Column(
        children: [
          ListTile(title: Text(l10n.pastChats, style: OmiType.headline), trailing: const OmiCloseButton()),
          Expanded(
            child: ListView(
              children: [
                for (final session in _sessions)
                  OmiSettingsRow(
                    title: session.hasTitle ? session.title : l10n.newChat,
                    subtitle: session.preview.isNotEmpty ? session.preview : locale.formatShortDate(session.updatedAt),
                    showChevron: true,
                    onTap: () => Navigator.pop(context, session),
                  ),
                if (_loading)
                  const Center(child: OmiSpinner(size: OmiSpinnerSize.small))
                else if (_failed)
                  OmiErrorState(message: l10n.somethingWentWrong, onRetry: _load)
                else if (_hasMore)
                  TextButton(onPressed: _load, child: Text(l10n.showMore))
                else if (_sessions.isEmpty)
                  OmiEmptyState(icon: Icons.history, title: l10n.noResultsFound),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "You're offline" above the composer; Send is disabled until the connection returns.
class _OfflineHint extends StatelessWidget {
  const _OfflineHint();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(OmiSpacing.md, OmiSpacing.xs, OmiSpacing.md, 0),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ExcludeSemantics(child: Icon(Icons.cloud_off_rounded, size: 14, color: OmiColors.textTertiary)),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                context.l10n.chatOfflineHint,
                style: OmiType.footnote.copyWith(color: OmiColors.textTertiary),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A small chip above or inside the composer with a remove control (the conversation scope).
class _ComposerChip extends StatelessWidget {
  const _ComposerChip({required this.label, required this.onRemove});

  final String label;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      hint: MaterialLocalizations.of(context).deleteButtonTooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onRemove,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kOmiMinTapTarget),
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: OmiSpacing.sm, vertical: 6),
              decoration: BoxDecoration(
                color: OmiColors.surface2,
                borderRadius: OmiRadius.lgAll,
                border: Border.all(color: OmiColors.textTertiary),
              ),
              child: ExcludeSemantics(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: OmiType.footnote.copyWith(fontWeight: FontWeight.w500),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(Icons.close, size: 14, color: OmiColors.textSecondary),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The quoted text the next message asks about ("Ask Omi" on a selection), with a remove control.
class _SelectedTextChip extends StatelessWidget {
  const _SelectedTextChip({required this.text, required this.onRemove});

  final String text;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: OmiSpacing.xxs, left: 2),
      child: Container(
        decoration: BoxDecoration(color: OmiColors.surface2, borderRadius: OmiRadius.lgAll),
        padding: const EdgeInsets.only(left: OmiSpacing.sm),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(child: Icon(Icons.subdirectory_arrow_right, size: 14, color: OmiColors.textSecondary)),
            const SizedBox(width: OmiSpacing.xs),
            Flexible(
              child: Text(
                text,
                style: OmiType.subhead.copyWith(color: OmiColors.textSecondary, fontWeight: FontWeight.w500),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            OmiIconButton(
              icon: const Icon(Icons.close, size: 16),
              label: context.l10n.chatRemoveSelectedText,
              color: OmiColors.textSecondary,
              onPressed: onRemove,
            ),
          ],
        ),
      ),
    );
  }
}

class _PlansSheetWrapper extends StatefulWidget {
  const _PlansSheetWrapper({this.analyticsSource = 'chat_quota_exceeded'});

  final String analyticsSource;

  @override
  State<_PlansSheetWrapper> createState() => _PlansSheetWrapperState();
}

class _PlansSheetWrapperState extends State<_PlansSheetWrapper> with TickerProviderStateMixin {
  late AnimationController _waveController;
  late AnimationController _arrowController;
  late AnimationController _notesController;
  late Animation<double> _arrowAnimation;

  @override
  void initState() {
    super.initState();
    _waveController = AnimationController(vsync: this, duration: const Duration(seconds: 2))..repeat();
    _arrowController = AnimationController(vsync: this, duration: const Duration(milliseconds: 800))..repeat();
    _notesController = AnimationController(vsync: this, duration: const Duration(seconds: 3))..repeat();
    _arrowAnimation = Tween<double>(
      begin: 0,
      end: 10,
    ).animate(CurvedAnimation(parent: _arrowController, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _waveController.dispose();
    _arrowController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PlansSheet(
      waveController: _waveController,
      notesController: _notesController,
      arrowController: _arrowController,
      arrowAnimation: _arrowAnimation,
      analyticsSource: widget.analyticsSource,
    );
  }
}

/// Row identity for the transcript sliver. Persisted messages use their id.
/// Placeholder replies all keep id `0000`, so those rows use the message object.
Key _chatMessageRowKey(ServerMessage message) => message.isEmpty ? ObjectKey(message) : ValueKey<String>(message.id);

/// Same identity as [_chatMessageRowKey], namespaced for persisted ids so the
/// visibility detector does not share a key with the row widget.
Key _chatMessageVisibilityKey(ServerMessage message) =>
    message.isEmpty ? ObjectKey(message) : ValueKey<String>('chat-result-visibility-${message.id}');

/// Keeps already-built chat rows when a reply is appended or an existing
/// identity stays put. Relocation looks up these keys, because placeholder
/// ids are not unique. Content changes reach the row through [_ChatMessageSlot].
class _StableChatMessageDelegate extends SliverChildBuilderDelegate {
  _StableChatMessageDelegate({required List<Key> messageKeys, required NullableIndexedWidgetBuilder builder})
      : _messageKeys = messageKeys,
        super(
          builder,
          childCount: messageKeys.length,
          findChildIndexCallback: (Key key) {
            final index = messageKeys.indexOf(key);
            return index < 0 ? null : index;
          },
        );

  final List<Key> _messageKeys;

  @override
  bool shouldRebuild(covariant _StableChatMessageDelegate oldDelegate) {
    if (identical(_messageKeys, oldDelegate._messageKeys)) return false;
    final previous = oldDelegate._messageKeys;
    if (_messageKeys.length < previous.length) return true;
    for (var i = 0; i < previous.length; i++) {
      if (_messageKeys[i] != previous[i]) return true;
    }
    return false;
  }
}

class _ChatMessageSlot extends StatelessWidget {
  const _ChatMessageSlot({
    super.key,
    required this.index,
    required this.standalone,
    required this.sendMessage,
    required this.onAskOmi,
    required this.updateConversation,
    required this.onRetry,
  });

  final int index;
  final bool standalone;
  final Function(String) sendMessage;
  final Function(String)? onAskOmi;
  final Function(ServerConversation) updateConversation;
  final Future<void> Function(ServerMessage message) onRetry;

  @override
  Widget build(BuildContext context) {
    context.select<MessageProvider, int>((provider) {
      if (index >= provider.messages.length) return -1;
      return _chatMessageSignature(provider, index);
    });
    final provider = context.read<MessageProvider>();
    if (index >= provider.messages.length) return const SizedBox.shrink();
    final message = provider.messages[index];
    final last = index == provider.messages.length - 1;
    final messageBody = message.sender == MessageSender.ai
        ? AIMessage(
            standalone: standalone,
            showTypingIndicator: provider.showTypingIndicator && last,
            showThinkingAfterText: provider.agentThinkingAfterText,
            message: message,
            sendMessage: sendMessage,
            onAskOmi: onAskOmi,
            displayOptions: provider.messages.length <= 1,
            appSender: provider.messageSenderApp(message.appId),
            updateConversation: updateConversation,
            setMessageNps: (int value, {String? reason}) => provider.setMessageNps(message, value, reason: reason),
            replyFailed: provider.isReplyFailed(message),
            replyFailure: provider.replyFailure(message),
            onRetry: provider.canRetryReply(message) ? () => onRetry(message) : null,
          )
        : HumanMessage(message: message, onAskOmi: onAskOmi, standalone: standalone);
    final sender = provider.messageSenderApp(message.appId);
    final content = standalone && message.sender == MessageSender.ai
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: OmiSpacing.xs,
                children: [
                  Text(
                    sender?.getName() ?? 'Hollamuse Advisor',
                    style: HmType.caption.copyWith(color: HmColors.methodologyInk, fontWeight: FontWeight.w600),
                  ),
                  if (!message.isEmpty)
                    Text('· ${OmiDateFormat.of(context).time(message.createdAt.toLocal())}', style: HmType.caption),
                ],
              ),
              const SizedBox(height: OmiSpacing.sm),
              messageBody,
            ],
          )
        : messageBody;
    return VisibilityDetector(
      key: _chatMessageVisibilityKey(message),
      onVisibilityChanged: (info) {
        if (message.sender == MessageSender.ai && !message.isEmpty && info.visibleFraction > 0 && context.mounted) {
          provider.markChatResultVisible(message.id);
        }
      },
      child: Padding(
        key: _chatMessageRowKey(message),
        padding: EdgeInsets.only(bottom: index == 0 ? 16 : 0, top: last ? 8 : 16),
        child: content,
      ),
    );
  }
}

int _chatMessageSignature(MessageProvider provider, int index) {
  final message = provider.messages[index];
  final last = index == provider.messages.length - 1;
  final app = provider.messageSenderApp(message.appId);
  return Object.hashAll([
    identityHashCode(message),
    message.id,
    message.text,
    message.sender,
    message.type,
    message.appId,
    message.rating,
    message.askForNps,
    message.memoryAction,
    message.thinkings.length,
    message.thinkings.isEmpty ? '' : message.thinkings.last,
    message.files.length,
    message.files.map((file) => '${file.id}:${file.thumbnail != null}').join('|'),
    message.memories.length,
    message.contentBlocks.length,
    identityHashCode(message.chartData),
    identityHashCode(message.evidenceEnvelope),
    app?.id,
    app?.name,
    last && provider.showTypingIndicator,
    last && provider.agentThinkingAfterText,
    provider.messages.length <= 1,
    provider.isReplyFailed(message),
    provider.replyFailure(message),
    provider.canRetryReply(message),
    last,
  ]);
}
