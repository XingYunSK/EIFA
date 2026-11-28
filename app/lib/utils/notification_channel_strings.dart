import 'dart:ui' show Locale;

import 'package:shared_preferences/shared_preferences.dart';
import 'package:omi/branding/app_brand.dart';
import 'package:omi/l10n/app_localizations.dart';

/// Localized labels for Android / desktop notification *channels*.
///
/// These strings appear in the OS settings UI (Android: Settings → Apps →
/// Omi → Notifications) and are passed to `awesome_notifications` at
/// channel-registration time. Because `awesome_notifications` registers
/// channels eagerly — sometimes before Flutter's widgets binding has a
/// `BuildContext` available — we cannot use `AppLocalizations` /
/// `context.l10n` here.
///
/// Use the in-app locale saved by LocaleProvider (`app_locale`), or Chinese
/// on a fresh install. Call [loadAppLocale] before the first
/// channel registration so the SharedPreferences read is warm.
class NotificationChannelStrings {
  NotificationChannelStrings._();

  /// Same key as `LocaleProvider._localeKey`.
  static const String _appLocaleKey = 'app_locale';

  static String? _appLocale;

  /// Load the in-app locale override. Safe in background isolates.
  static Future<void> loadAppLocale() async {
    final prefs = await SharedPreferences.getInstance();
    _appLocale = prefs.getString(_appLocaleKey);
  }

  static AppLocalizations get _l10n {
    final code = (_appLocale ?? 'zh').split(RegExp('[-_]')).first;
    final locale = AppLocalizations.supportedLocales.firstWhere(
      (locale) => locale.languageCode == code,
      orElse: () => const Locale('zh'),
    );
    return lookupAppLocalizations(locale);
  }

  /// Public channel identity; the underlying channel ID stays unchanged.
  static String get omiChannelName {
    return '${AppBrand.name} · ${_l10n.notifications}';
  }

  /// Description of the main Omi notification channel.
  static String get omiChannelDescription {
    return omiChannelName;
  }

  /// Display name of the foreground-transcription notification channel.
  static String get foregroundServiceChannelName {
    return _l10n.recordingAndTranscription;
  }

  /// Description of the foreground-transcription notification channel.
  static String get foregroundServiceChannelDescription {
    return _l10n.backgroundActivityDesc;
  }
}
