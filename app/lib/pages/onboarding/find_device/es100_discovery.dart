import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:omi/services/devices/bluetooth_readiness.dart';
import 'package:omi/services/es100/bridge.dart';
import 'package:omi/utils/logger.dart';

mixin Es100Discovery<T extends StatefulWidget> on State<T> {
  final es100Devices = <String, String>{};
  StreamSubscription<MethodCall>? _events;
  Timer? _timer;
  bool es100Scanning = false;

  @override
  void initState() {
    super.initState();
    if (!Platform.isIOS) return;
    es100DiscoveryOpen = true;
    _events = es100Events.listen((event) {
      if (event.method == 'discovered' && event.arguments is Map) {
        _addDevice(event.arguments as Map);
      }
    });
  }

  void _addDevice(Map data) {
    if (!mounted || !es100Scanning) return;
    final id = data['id'];
    final name = data['name'];
    if (id is String && id.isNotEmpty && name is String && es100Devices[id] != name) {
      setState(() => es100Devices[id] = name);
    }
  }

  Future<void> scanEs100() async {
    if (!Platform.isIOS || es100Scanning || !mounted) return;
    setState(() {
      es100Scanning = true;
      es100Devices.clear();
    });
    try {
      if (!await BluetoothReadiness.instance.ensureReady(BluetoothUse.discovery) || !mounted) return;
      await es100Channel.invokeMethod<void>('scan');
      if (!mounted) return;
      _timer = Timer(const Duration(seconds: 12), () => unawaited(stopEs100Scan()));
      final connected = await es100Channel.invokeMapMethod<String, dynamic>('current');
      if (connected?['connected'] == true) _addDevice(connected!);
    } catch (error) {
      Logger.warning('ES100 discovery failed: ${error.runtimeType}');
      await stopEs100Scan();
    } finally {
      if (mounted && es100Scanning && _timer == null) setState(() => es100Scanning = false);
    }
  }

  Future<void> stopEs100Scan() async {
    if (!es100Scanning) return;
    _timer?.cancel();
    _timer = null;
    es100Scanning = false;
    if (mounted) setState(() {});
    await _stopNativeScan();
  }

  Future<void> _stopNativeScan() async {
    try {
      await es100Channel.invokeMethod<void>('stopScan');
    } catch (error) {
      Logger.debug('ES100 stop scan failed: ${error.runtimeType}');
    }
  }

  @override
  void dispose() {
    if (Platform.isIOS) es100DiscoveryOpen = false;
    unawaited(_events?.cancel());
    _timer?.cancel();
    if (es100Scanning) unawaited(_stopNativeScan());
    super.dispose();
  }
}
