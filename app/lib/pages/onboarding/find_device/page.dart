import 'dart:async';
import 'dart:io';

import 'package:omi/utils/platform/platform_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:omi/branding/app_brand.dart';
import 'package:omi/providers/home_provider.dart';
import 'package:omi/providers/onboarding_provider.dart';
import 'package:omi/services/devices/bluetooth_readiness.dart';
import 'package:omi/services/es100/bridge.dart';
import 'package:omi/ui/ui.dart';
import 'package:omi/utils/l10n_extensions.dart';
import 'package:omi/utils/logger.dart';
import 'package:omi/widgets/connection_guide_sheet.dart';
import 'found_devices.dart';

class FindDevicesPage extends StatefulWidget {
  final bool isFromOnboarding;
  final VoidCallback goNext;
  final VoidCallback? onSkip;
  final bool includeSkip;
  final VoidCallback? onEs100Connected;

  const FindDevicesPage({
    super.key,
    required this.goNext,
    this.includeSkip = true,
    this.onEs100Connected,
    this.isFromOnboarding = false,
    this.onSkip,
  });

  @override
  State<FindDevicesPage> createState() => _FindDevicesPageState();
}

class _FindDevicesPageState extends State<FindDevicesPage> {
  OnboardingProvider? _provider;
  final _es100Devices = <String, String>{};
  StreamSubscription<MethodCall>? _es100Events;
  Timer? _es100ScanTimer;
  bool _es100Scanning = false;
  int _es100ScanGeneration = 0;

  @override
  void initState() {
    super.initState();
    _provider = Provider.of<OnboardingProvider>(context, listen: false);
    if (Platform.isIOS) {
      es100DiscoveryOpen = true;
      _es100Events = es100Events.listen(_handleEs100Event);
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.isFromOnboarding) {
        context.read<HomeProvider>().setupHasSpeakerProfile();
      }
      _scanDevices();
    });
  }

  @override
  dispose() {
    if (Platform.isIOS) es100DiscoveryOpen = false;
    unawaited(_es100Events?.cancel());
    _es100ScanTimer?.cancel();
    if (_es100Scanning) {
      _es100ScanGeneration++;
      unawaited(_stopEs100Scan());
    }
    _provider?.cancelActiveScan();
    _provider = null;

    super.dispose();
  }

  /// A missing Bluetooth (or, on Android 11 and older, location) permission goes through the one
  /// global recovery prompt, [BluetoothGuidanceListener]: "Permissions required" with Open
  /// Settings. This page never draws its own Bluetooth dialog (onboarding-home #12).
  Future<void> _scanDevices() async {
    void publishGuidance() {
      if (mounted) unawaited(BluetoothReadiness.instance.ensureReady(BluetoothUse.discovery));
    }

    if (Platform.isIOS) unawaited(_scanEs100());
    await _provider?.scanDevices(onShowDialog: publishGuidance, onShowLocationDialog: publishGuidance);
  }

  void _handleEs100Event(MethodCall event) {
    if (!mounted || !_es100Scanning || event.method != 'discovered' || event.arguments is! Map) return;
    final data = event.arguments as Map;
    final id = data['id'];
    if (id is! String || id.isEmpty) return;
    final name = data['name'];
    final displayName = name is String && name.isNotEmpty ? name : context.l10n.appTitle;
    if (_es100Devices[id] == displayName) return;
    setState(() => _es100Devices[id] = displayName);
  }

  Future<void> _scanEs100() async {
    final generation = ++_es100ScanGeneration;
    await _stopEs100Scan(invalidate: false);
    if (!mounted ||
        generation != _es100ScanGeneration ||
        !await BluetoothReadiness.instance.ensureReady(BluetoothUse.discovery) ||
        !mounted ||
        generation != _es100ScanGeneration) {
      return;
    }
    setState(() {
      _es100Devices.clear();
      _es100Scanning = true;
    });
    _es100ScanTimer = Timer(const Duration(seconds: 8), () {
      if (generation == _es100ScanGeneration) unawaited(_stopEs100Scan());
    });
    try {
      await es100Channel.invokeMethod<void>('scan');
      final connected = await es100Channel.invokeMapMethod<String, dynamic>('current');
      if (mounted &&
          generation == _es100ScanGeneration &&
          _es100Scanning &&
          connected?['connected'] == true &&
          connected?['id'] is String) {
        final id = connected!['id'] as String;
        final name = connected['name'];
        final displayName = name is String && name.isNotEmpty ? name : context.l10n.appTitle;
        if (_es100Devices[id] != displayName) setState(() => _es100Devices[id] = displayName);
      }
    } on PlatformException catch (error) {
      Logger.debug('ES100 discovery failed: ${error.code}');
      if (generation == _es100ScanGeneration) await _stopEs100Scan();
    } on MissingPluginException catch (error) {
      Logger.debug('ES100 discovery unavailable: ${error.runtimeType}');
      if (generation == _es100ScanGeneration) await _stopEs100Scan();
    }
  }

  Future<void> _stopEs100Scan({bool invalidate = true}) async {
    if (invalidate) _es100ScanGeneration++;
    _es100ScanTimer?.cancel();
    _es100ScanTimer = null;
    if (!_es100Scanning) return;
    _es100Scanning = false;
    if (mounted) setState(() {});
    try {
      await es100Channel.invokeMethod<void>('stopScan');
    } on PlatformException catch (error) {
      Logger.debug('ES100 stop scan failed: ${error.code}');
    } on MissingPluginException catch (error) {
      Logger.debug('ES100 stop scan unavailable: ${error.runtimeType}');
    }
  }

  Future<void> _scanAgain() async {
    OmiHaptics.selection();
    _provider?.cancelActiveScan();
    _provider?.enableInstructions = false;
    setState(() {});
    await _scanDevices();
  }

  void _showConnectionGuide() {
    PlatformManager.instance.analytics.connectionGuideOpened();
    ConnectionGuideSheet.show(context);
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<OnboardingProvider>(
      builder: (context, provider, child) {
        final cantFind = provider.deviceList.isEmpty &&
            _es100Devices.isEmpty &&
            !_es100Scanning &&
            provider.enableInstructions &&
            provider.pairingFailureReason == null;
        final notNow = widget.includeSkip
            ? OmiButton.tertiary(
                key: const Key('find_devices_not_now'),
                label: context.l10n.notNow,
                onPressed: () {
                  if (widget.isFromOnboarding) {
                    widget.onSkip!();
                  } else {
                    widget.goNext();
                  }
                  PlatformManager.instance.analytics.useWithoutDeviceOnboardingFindDevices();
                },
              )
            : null;
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Stays mounted: it owns the connection listener. Once the scan has ended with nothing
            // found it draws nothing, so "Searching for devices" does not sit above "No Omi Found".
            FoundDevices(
              goNext: widget.goNext,
              isFromOnboarding: widget.isFromOnboarding,
              onRescan: _scanAgain,
              es100Devices: _es100Devices,
              onEs100Selected: _stopEs100Scan,
              onEs100Connected: widget.onEs100Connected,
              showStatus: !cantFind && provider.pairingFailureReason == null,
            ),
            // Pairing instructions stay available without a configured support destination.
            if (cantFind)
              OmiEmptyState(
                key: const Key('find_devices_none'),
                glyph: Image.asset('assets/images/hollamuse-es100-hero.jpg', width: 112, height: 112),
                title: context.l10n.findDeviceNoneTitle,
                message: context.l10n.findDeviceNoneMessage,
                action: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    OmiButton(
                      key: const Key('find_devices_scan_again'),
                      labelStyle: OmiType.callout.copyWith(
                          fontWeight: FontWeight.w600, fontFamily: Theme.of(context).textTheme.labelLarge?.fontFamily),
                      label: context.l10n.scanAgain,
                      icon: Icons.refresh,
                      onPressed: _scanAgain,
                    ),
                    const SizedBox(height: OmiSpacing.xs),
                    OmiButton(
                      variant: OmiButtonVariant.secondary,
                      labelStyle: OmiType.callout.copyWith(
                          fontWeight: FontWeight.w600, fontFamily: Theme.of(context).textTheme.labelLarge?.fontFamily),
                      key: const Key('find_devices_how_to_pair'),
                      label: context.l10n.howToPair,
                      onPressed: _showConnectionGuide,
                    ),
                    if (notNow != null) notNow,
                    if (AppBrand.supportUrl.isNotEmpty)
                      Center(
                        child: TextButton(
                          key: const Key('find_devices_contact_support'),
                          onPressed: () async {
                            final opened = await launchUrl(Uri.parse(AppBrand.supportUrl));
                            if (!opened && context.mounted) OmiFeedback.error(context, context.l10n.couldNotOpenUrl);
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: OmiColors.textSecondary,
                            minimumSize: const Size(kOmiMinTapTarget, kOmiMinTapTarget),
                            textStyle: OmiType.footnote
                                .copyWith(fontFamily: Theme.of(context).textTheme.labelLarge?.fontFamily),
                          ),
                          child: Text(context.l10n.contactSupportAction),
                        ),
                      ),
                  ],
                ),
              )
            else if (notNow != null)
              notNow,
          ],
        );
      },
    );
  }
}
