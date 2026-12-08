import 'package:flutter_test/flutter_test.dart';
import 'package:omi/backend/schema/bt_device/bt_device.dart';
import 'package:omi/gen/pigeon_communicator.g.dart';
import 'package:omi/services/devices/discovery/native_bluetooth_discoverer.dart';
import 'package:omi/services/devices/models.dart';

void main() {
  group('NativeBluetoothDiscoverer Hollamuse-only discovery', () {
    test('accepts the Hollamuse service UUID and assigns the Hollamuse device type', () {
      final peripheral = BlePeripheral(
        uuid: '0000-1111-2222',
        name: 'Hollamuse Device',
        rssi: -55,
        serviceUuids: [omiServiceUuid],
      );

      expect(NativeBluetoothDiscoverer.isSupportedPeripheral(peripheral), isTrue);

      final device = NativeBluetoothDiscoverer.peripheralToDevice(peripheral);
      expect(device.type, DeviceType.omi);
      expect(device.name, 'Hollamuse Device');
      expect(device.id, '0000-1111-2222');
    });

    test('matches the Hollamuse service UUID without case sensitivity', () {
      final peripheral = BlePeripheral(
        uuid: '0000-2222-3333',
        name: 'Device',
        rssi: -62,
        serviceUuids: [omiServiceUuid.toUpperCase()],
      );

      expect(NativeBluetoothDiscoverer.isSupportedPeripheral(peripheral), isTrue);
    });

    test('does not discover other device brands even when their names match', () {
      final peripheral = BlePeripheral(
        uuid: '0000-2222-3333',
        name: 'Bee',
        rssi: -62,
        serviceUuids: [],
      );

      expect(NativeBluetoothDiscoverer.isSupportedPeripheral(peripheral), isFalse);
      expect(NativeBluetoothDiscoverer.isPlaud(peripheral), isFalse);
    });
  });
}
