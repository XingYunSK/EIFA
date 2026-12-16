import 'package:omi/branding/app_brand.dart';
import 'package:omi/services/es100/bridge.dart';

enum Es100HealthMetric {
  heart,
  oxygen,
  bloodPressure,
  stress,
  mood,
  hrv,
  steps,
  calories,
  sleep;

  static final _enabled = AppBrand.chinaRelease
      ? const String.fromEnvironment('HOLLAMUSE_ES100_HEALTH_METRICS').split(',').toSet()
      : values.map((metric) => metric.name).toSet();

  bool get enabled => _enabled.contains(name);
  static bool get anyEnabled => values.any((metric) => metric.enabled);
}

typedef Es100HealthReading = ({String value, int? timestamp});
typedef Es100HealthSample = ({int timestamp, int value, int? secondary});
typedef Es100SleepSegment = ({int timestamp, int minutes, int stage});

class Es100HealthSnapshot {
  int? activeCaloriesMilliKcal;
  final readings = <Es100HealthMetric, Es100HealthReading>{};
  final errors = <Es100HealthMetric, Exception>{};
  final _samples = <Es100HealthMetric, Map<int, Es100HealthSample>>{};
  List<Es100SleepSegment> sleep = const [];
  int? sleepEndedAt;

  List<Es100HealthSample> samplesFor(Es100HealthMetric metric) =>
      (_samples[metric]?.values.toList() ?? <Es100HealthSample>[])..sort((a, b) => a.timestamp.compareTo(b.timestamp));

  Es100HealthSnapshot withPrevious(Es100HealthSnapshot? previous, {required bool partial}) {
    if (previous == null && !partial) return this;
    final merged = Es100HealthSnapshot()..errors.addAll(errors);
    merged.activeCaloriesMilliKcal = activeCaloriesMilliKcal ??
        (partial || errors.containsKey(Es100HealthMetric.calories) ? previous?.activeCaloriesMilliKcal : null);
    for (final metric in Es100HealthMetric.values) {
      final keepPrevious = partial || errors.containsKey(metric);
      final oldReading = keepPrevious ? previous?.readings[metric] : null;
      final reading = readings[metric];
      final latest =
          reading == null || (oldReading?.timestamp ?? -1) > (reading.timestamp ?? -1) ? oldReading : reading;
      if (latest != null) merged.readings[metric] = latest;
      final samples = {
        if (keepPrevious) ...?previous?._samples[metric],
        ...?_samples[metric],
      };
      if (samples.isNotEmpty) merged._samples[metric] = samples;
      if (metric == Es100HealthMetric.steps && samples.isNotEmpty) {
        final total = samples.values.fold(0, (sum, sample) => sum + sample.value);
        merged.readings[metric] = (value: '$total', timestamp: null);
      }
    }
    final sleepSource = sleep.isEmpty && (partial || errors.containsKey(Es100HealthMetric.sleep)) ? previous : this;
    merged.sleep = sleepSource?.sleep ?? const [];
    merged.sleepEndedAt = sleepSource?.sleepEndedAt;
    return merged;
  }

  void _recordSample(Es100HealthMetric metric, int timestamp, int value, [int? secondary]) {
    (_samples[metric] ??= {})[timestamp] = (timestamp: timestamp, value: value, secondary: secondary);
  }
}

Future<Es100HealthSnapshot> readEs100Health(
  String id, {
  required bool Function() isCurrent,
  DateTime? day,
  Future<void> Function()? beforeRead,
  void Function(Es100HealthSnapshot)? onProgress,
}) =>
    runEs100Operation(() async {
      final result = Es100HealthSnapshot();
      if (!Es100HealthMetric.anyEnabled || !isCurrent()) return result;
      await verifyEs100Access(id);
      if (!isCurrent()) return result;
      if (beforeRead != null) await beforeRead();
      if (!isCurrent()) return result;
      void publish() {
        if (isCurrent()) onProgress?.call(result);
      }

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final selected = day == null ? today : DateTime(day.year, day.month, day.day);
      final nextDay = DateTime(selected.year, selected.month, selected.day + 1);
      int seconds(DateTime date) => date.millisecondsSinceEpoch ~/ 1000;
      final end = selected == today ? seconds(now) + 1 : seconds(nextDay);
      Map<String, int> window(DateTime start) => {'start': seconds(start), 'end': end};

      Future<T?> call<T>(String method, [Map<String, int> arguments = const {}]) {
        if (!isCurrent()) throw const FormatException('ES100 health request ended');
        return es100Channel.invokeMethod<T>(method, {'id': id, ...arguments}).timeout(const Duration(seconds: 10));
      }

      Future<void> read(Set<Es100HealthMetric> metrics, Future<void> Function() operation) async {
        final enabled = metrics.where((metric) => metric.enabled).toList();
        if (enabled.isEmpty || !isCurrent()) return;
        try {
          await operation();
        } on Exception catch (error) {
          for (final metric in enabled) {
            result.errors[metric] = error;
          }
        }
        publish();
      }

      void record(Es100HealthMetric metric, String value, [int? timestamp]) {
        if (!metric.enabled) return;
        final previous = result.readings[metric]?.timestamp;
        if (previous != null && (timestamp == null || previous > timestamp)) return;
        result.readings[metric] = (value: value, timestamp: timestamp);
        result.errors.remove(metric);
      }

      void sample(Es100HealthMetric metric, int timestamp, int value, String label, [int? secondary]) {
        if (!metric.enabled) return;
        result._recordSample(metric, timestamp, value, secondary);
        record(metric, label, timestamp);
      }

      final activityMetrics = {Es100HealthMetric.calories, Es100HealthMetric.heart};
      if (selected == today) {
        await read(activityMetrics, () async {
          final summary = await call<Map<Object?, Object?>>('healthActivity');
          if (summary case {'calories': final int calories} when calories >= 0) {
            result.activeCaloriesMilliKcal = calories;
            record(Es100HealthMetric.calories, '${calories / 1000} kcal');
          }
          if (summary case {'heart': final int heart, 'timestamp': final int time}
              when heart > 0 && time >= seconds(today) && time < end) {
            sample(Es100HealthMetric.heart, time, heart, '$heart BPM');
          }
        });
      }

      const frameMetrics = {
        Es100HealthMetric.heart,
        Es100HealthMetric.oxygen,
        Es100HealthMetric.bloodPressure,
        Es100HealthMetric.mood,
        Es100HealthMetric.hrv,
        Es100HealthMetric.steps,
      };
      await read(frameMetrics, () async {
        final range = window(selected);
        final count = await call<int>('healthFrameCount', range);
        if (count == null || count < 0 || count > 1440) {
          throw const FormatException('Invalid ES100 health frame count');
        }
        final steps = <int, int>{};
        FormatException? incomplete;
        for (var index = 0; index < count; index++) {
          final rows = await call<List<Object?>>('healthFrame', {...range, 'index': index});
          if (rows == null) {
            incomplete = const FormatException('Missing ES100 health frame');
            continue;
          }
          for (final row in rows.whereType<Map>()) {
            final timestamp = row['timestamp'];
            if (timestamp is! int || timestamp < range['start']! || timestamp >= end) continue;
            final heart = row['heart'];
            final oxygen = row['oxygen'];
            final systolic = row['systolic'];
            final diastolic = row['diastolic'];
            final mood = row['mood'];
            final hrv = row['hrv'];
            final step = row['steps'];
            if (heart is int && heart > 0) sample(Es100HealthMetric.heart, timestamp, heart, '$heart BPM');
            if (oxygen is int && oxygen > 0 && oxygen <= 100) {
              sample(Es100HealthMetric.oxygen, timestamp, oxygen, '$oxygen%');
            }
            if (systolic is int && diastolic is int && systolic > 0 && diastolic > 0) {
              sample(Es100HealthMetric.bloodPressure, timestamp, systolic, '$systolic/$diastolic mmHg', diastolic);
            }
            if (mood is int && mood >= 1 && mood <= 3) sample(Es100HealthMetric.mood, timestamp, mood, '$mood');
            if (hrv is int && hrv > 0) sample(Es100HealthMetric.hrv, timestamp, hrv, '$hrv');
            if (Es100HealthMetric.steps.enabled && step is int && step > 0) {
              final minute = timestamp ~/ 60;
              steps[minute] = step;
              result._recordSample(Es100HealthMetric.steps, minute * 60, step);
            }
          }
          if (steps.isNotEmpty) {
            record(Es100HealthMetric.steps, '${steps.values.reduce((a, b) => a + b)}');
          }
          if (index == 0 || index % 8 == 7) publish();
        }
        if (incomplete != null) throw incomplete;
      });

      final recent = day == null ? window(DateTime(today.year, today.month, today.day - 7)) : window(selected);
      await read({Es100HealthMetric.stress}, () async {
        final rows = await call<List<Object?>>('healthStress', recent);
        for (final row in (rows ?? const []).whereType<Map>()) {
          if (row case {'timestamp': final int time, 'stress': final int value}
              when time >= recent['start']! && time < end && value > 0) {
            sample(Es100HealthMetric.stress, time, value, '$value');
          }
        }
      });
      await read({Es100HealthMetric.sleep}, () async {
        final sleepRange = day == null
            ? recent
            : {
                'start': seconds(DateTime(selected.year, selected.month, selected.day - 1, 20)),
                'end': seconds(DateTime(selected.year, selected.month, selected.day, 20))
                    .clamp(0, seconds(now) + 1)
                    .toInt(),
              };
        final rows = await call<List<Object?>>('healthSleep', sleepRange);
        // The SDK assigns a sleep day to the local 20:00-to-20:00 window.
        final days = <int, Map<(int, int), Es100SleepSegment>>{};
        final sleepEnds = <int, int>{};
        for (final row in (rows ?? const []).whereType<Map>()) {
          if (row case {'timestamp': final int time, 'minutes': final int minutes, 'type': final int stage}
              when time >= sleepRange['start']! && time < sleepRange['end']!) {
            final date = DateTime.fromMillisecondsSinceEpoch(time * 1000);
            final day = DateTime(date.year, date.month, date.day + (date.hour >= 20 ? 1 : 0));
            final dayKey = seconds(day);
            if (stage == 8) {
              sleepEnds.update(dayKey, (previous) => time > previous ? time : previous, ifAbsent: () => time);
            } else if (minutes > 0 && stage >= 1 && stage <= 5) {
              (days[dayKey] ??= {}).putIfAbsent((time, stage), () => (timestamp: time, minutes: minutes, stage: stage));
            }
          }
        }
        final sleepDays = days.keys.where((day) => days[day]!.values.any((segment) => segment.stage != 3));
        if (sleepDays.isNotEmpty) {
          final day = sleepDays.reduce((a, b) => a > b ? a : b);
          result.sleep = days[day]!.values.toList()..sort((a, b) => a.timestamp.compareTo(b.timestamp));
          result.sleepEndedAt = sleepEnds[day];
          final minutes = result.sleep.where((segment) => segment.stage != 3).fold(0, (sum, s) => sum + s.minutes);
          record(Es100HealthMetric.sleep, '$minutes', day);
        }
      });
      return result;
    });
