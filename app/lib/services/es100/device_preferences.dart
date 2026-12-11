import 'package:omi/services/es100/bridge.dart';

class Es100DevicePreferences {
  bool? incomingCalls;
  bool? sms;
  bool? otherApps;
  List<int>? alarms;
  final errors = <String, Exception>{};
}

Future<Es100DevicePreferences> readEs100DevicePreferences(
  String id, {
  required bool Function() isCurrent,
  bool incomingCallsOnly = false,
}) =>
    runEs100Operation(() async {
      final state = Es100DevicePreferences();
      Future<void> read<T>(String method, void Function(T) accept) async {
        if (!isCurrent()) return;
        try {
          final value = await es100Channel.invokeMethod<T>(method, {'id': id}).timeout(const Duration(seconds: 10));
          if (value == null) throw FormatException('ES100 returned no value for $method');
          accept(value);
        } on Exception catch (error) {
          state.errors[method] = error;
        }
      }

      await read<bool>('incomingCalls', (enabled) => state.incomingCalls = enabled);
      if (incomingCallsOnly) return state;
      await read<Map<Object?, Object?>>('notificationTypes', (values) {
        if (values['sms'] case final bool enabled) state.sms = enabled;
        if (values['other'] case final bool enabled) state.otherApps = enabled;
      });
      await read<List<Object?>>('alarms', (times) => state.alarms = times.cast<int>().toList());
      return state;
    });
