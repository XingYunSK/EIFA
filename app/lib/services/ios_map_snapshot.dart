import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridges native iOS MapKit snapshots (`MKMapSnapshotter`) and on-device reverse geocoding
/// (`CLGeocoder`), working in Mainland China without external API keys.
class IosMapSnapshotService {
  IosMapSnapshotService._();

  static const MethodChannel _channel = MethodChannel('com.omi.ios/map_snapshot');
  static const int _maxCacheEntries = 64;

  static final LinkedHashMap<String, Uint8List> _snapshotCache = LinkedHashMap<String, Uint8List>();
  static final LinkedHashMap<String, String> _geocodeCache = LinkedHashMap<String, String>();

  static void _putBounded<V>(LinkedHashMap<String, V> cache, String key, V value) {
    cache.remove(key);
    cache[key] = value;
    while (cache.length > _maxCacheEntries) {
      cache.remove(cache.keys.first);
    }
  }

  /// Renders a MapKit PNG snapshot centered on ([latitude], [longitude]) with a native blue pin.
  /// Returns `null` on non-iOS platforms, errors, or unavailable channels.
  static Future<Uint8List?> renderSnapshot({
    required double latitude,
    required double longitude,
    required double width,
    required double height,
    required double scale,
    required bool dark,
  }) async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return null;
    final key =
        '${latitude.toStringAsFixed(4)},${longitude.toStringAsFixed(4)}:${width.round()}x${height.round()}:${dark ? 'd' : 'l'}';
    final cached = _snapshotCache[key];
    if (cached != null) return cached;

    try {
      final bytes = await _channel.invokeMethod<Uint8List>('renderSnapshot', {
        'latitude': latitude,
        'longitude': longitude,
        'width': width,
        'height': height,
        'scale': scale,
        'dark': dark,
      });
      if (bytes != null && bytes.isNotEmpty) {
        _putBounded(_snapshotCache, key, bytes);
        return bytes;
      }
      return null;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Reverse-geocodes ([latitude], [longitude]) using `CLGeocoder` on iOS.
  /// Returns `null` on non-iOS platforms, errors, or unavailable channels.
  static Future<String?> reverseGeocode({
    required double latitude,
    required double longitude,
    required String languageCode,
  }) async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return null;
    final key = '${latitude.toStringAsFixed(4)},${longitude.toStringAsFixed(4)}:$languageCode';
    final cached = _geocodeCache[key];
    if (cached != null) return cached;

    try {
      final result = await _channel.invokeMethod<String>('reverseGeocode', {
        'latitude': latitude,
        'longitude': longitude,
        'languageCode': languageCode,
      });
      final trimmed = result?.trim();
      if (trimmed != null && trimmed.isNotEmpty) {
        _putBounded(_geocodeCache, key, trimmed);
        return trimmed;
      }
      return null;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @visibleForTesting
  static void clearCacheForTesting() {
    _snapshotCache.clear();
    _geocodeCache.clear();
  }
}
