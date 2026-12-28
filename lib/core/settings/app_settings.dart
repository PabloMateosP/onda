import 'package:shared_preferences/shared_preferences.dart';

class AppSettings {
  AppSettings({SharedPreferencesAsync? prefs})
      : _prefs = prefs ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _prefs;

  static const String _keyStorageLimitGb = 'storage_limit_gb';
  static const String _keyPreferredCodec = 'preferred_codec';
  static const String _keyWifiOnlyDownloads = 'wifi_only_downloads';
  static const String _keyLoudnessEnabled = 'loudness_enabled';
  static const String _keyLoudnessGainDb = 'loudness_gain_db';
  static const String _keyEqualizerEnabled = 'equalizer_enabled';
  static const String _keyEqualizerBandGains = 'equalizer_band_gains';

  static const int minStorageLimitGb = 1;
  static const int defaultStorageLimitGb = 10;
  static const int maxStorageLimitGb = 32;
  static const int bytesPerGb = 1024 * 1024 * 1024;
  static const int minFreeDeviceBytes = 2 * bytesPerGb;
  static const double warningThreshold = 0.80;

  static const double minLoudnessGainDb = 0.0;
  static const double maxLoudnessGainDb = 12.0;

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

  Future<bool> getWifiOnlyDownloads() async {
    return (await _prefs.getBool(_keyWifiOnlyDownloads)) ?? false;
  }

  Future<void> setWifiOnlyDownloads(bool enabled) async {
    await _prefs.setBool(_keyWifiOnlyDownloads, enabled);
  }

  Future<bool> getLoudnessEnabled() async {
    return (await _prefs.getBool(_keyLoudnessEnabled)) ?? false;
  }

  Future<void> setLoudnessEnabled(bool enabled) async {
    await _prefs.setBool(_keyLoudnessEnabled, enabled);
  }

  Future<double> getLoudnessGainDb() async {
    final stored = await _prefs.getDouble(_keyLoudnessGainDb);
    if (stored == null) return 0.0;
    return stored.clamp(minLoudnessGainDb, maxLoudnessGainDb).toDouble();
  }

  Future<void> setLoudnessGainDb(double gainDb) async {
    final clamped = gainDb.clamp(minLoudnessGainDb, maxLoudnessGainDb).toDouble();
    await _prefs.setDouble(_keyLoudnessGainDb, clamped);
  }

  Future<bool> getEqualizerEnabled() async {
    return (await _prefs.getBool(_keyEqualizerEnabled)) ?? false;
  }

  Future<void> setEqualizerEnabled(bool enabled) async {
    await _prefs.setBool(_keyEqualizerEnabled, enabled);
  }

  Future<List<double>> getEqualizerBandGains() async {
    final raw = await _prefs.getString(_keyEqualizerBandGains);
    if (raw == null || raw.trim().isEmpty) return const <double>[];
    final parsed = <double>[];
    for (final part in raw.split(',')) {
      final v = double.tryParse(part.trim());
      if (v != null && v.isFinite) {
        parsed.add(v);
      }
    }
    return parsed;
  }

  Future<void> setEqualizerBandGains(List<double> gains) async {
    final serialized = gains.map((g) => g.toStringAsFixed(2)).join(',');
    await _prefs.setString(_keyEqualizerBandGains, serialized);
  }
}
