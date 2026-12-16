import 'package:flutter_test/flutter_test.dart';
import 'package:omi/services/es100/bridge.dart';

void main() {
  test('ES100 hardware identity is independent of address formatting', () {
    expect(es100Digest('01:23:45:67:89:AB'), es100Digest('0123456789ab'));
    expect(es100Digest(' 0x01 23 45 67 89 AB '), es100Digest('0123456789ab'));
    expect(es100Digest('01-23-45-67-89-AB'), isNot(es100Digest('0123456789cd')));
    expect(es100Digest('0123456789ab'), matches(RegExp(r'^[0-9a-f]{64}$')));
  });
  test('missing address never falls back to a phone-specific identifier', () {
    for (final value in ['', '000000000000', 'FFFFFFFFFFFF', 'bad', '9ff979a6-c937-4485-b153-3d06a557624c']) {
      expect(() => es100Digest(value), throwsStateError);
    }
  });
}
