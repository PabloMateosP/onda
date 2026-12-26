import 'package:shared_preferences/shared_preferences.dart';

class AppSettings {
  AppSettings({SharedPreferencesAsync? prefs})
      : _prefs = prefs ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _prefs;

  static const String _keyStorageLimitGb = 'storage_limit_gb';
  static const String _keyPreferredCodec = 'preferred_codec';

  static const int minStorageLimitGb = 1;
  static const int defaultStorageLimitGb = 10;
  static const int maxStorageLimitGb = 32;
  static const int bytesPerGb = 1024 * 1024 * 1024;
  static const int minFreeDeviceBytes = 2 * bytesPerGb;
  static const double warningThreshold = 0.80;

  Future<int> getStorageLimitGb() async {
    final stored = await _prefs.getInt(_keyStorageLimitGb);
    if (stored == null) return defaultStorageLimitGb;
    return stored.clamp(minStorageLimitGb, maxStorageLimitGb);
  }

  Future<void> setStorageLimitGb(int gb) async {
    final clamped = gb.clamp(minStorageLimitGb, maxStorageLimitGb);
    await _prefs.setInt(_keyStorageLimitGb, clamped);
  }

  Future<String> getPreferredCodec() async {
    return (await _prefs.getString(_keyPreferredCodec)) ?? 'opus';
  }

  Future<void> setPreferredCodec(String codec) async {
    await _prefs.setString(_keyPreferredCodec, codec);
  }
}
