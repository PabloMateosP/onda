import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/settings/app_settings.dart';
import '../onda_audio_handler.dart';
import '../player_providers.dart';

Future<void> showAudioEffectsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF181818),
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const _AudioEffectsSheet(),
  );
}

class _AudioEffectsSheet extends ConsumerStatefulWidget {
  const _AudioEffectsSheet();

  @override
  ConsumerState<_AudioEffectsSheet> createState() => _AudioEffectsSheetState();
}

class _AudioEffectsSheetState extends ConsumerState<_AudioEffectsSheet> {
  static const Map<String, List<double>> _presets = {
    'Plana': [0.0, 0.0, 0.0, 0.0, 0.0],
    'Graves': [5.0, 3.0, 0.0, 1.0, 2.0],
    'Vocal': [-2.0, 0.0, 4.0, 3.0, 0.0],
    'Electrónica': [4.5, 2.0, -1.0, 2.0, 4.0],
    'Rock': [4.0, 1.5, -1.5, 2.5, 3.5],
  };

  late final OndaAudioHandler _handler;
  late final Future<AndroidEqualizerParameters>? _eqParamsFuture;
  String? _activePreset;

  @override
  void initState() {
    super.initState();
    _handler = ref.read(audioHandlerProvider);
    _eqParamsFuture = Platform.isAndroid
        ? _handler.equalizer.parameters.timeout(const Duration(seconds: 3))
        : null;
  }

  List<double> _interpolatePreset(List<double> anchors, int targetLength) {
    if (targetLength <= 0) return const [];
    if (targetLength == anchors.length) return anchors;
    if (targetLength == 1) return [anchors[anchors.length ~/ 2]];

    final out = <double>[];
    for (var i = 0; i < targetLength; i++) {
      final t = (i / (targetLength - 1)) * (anchors.length - 1);
      final low = t.floor();
      final high = t.ceil();
      final frac = t - low;
      out.add(anchors[low] * (1 - frac) + anchors[high] * frac);
    }
    return out;
  }

  String _formatHz(double hz) {
    if (hz >= 1000) {
      final khz = hz / 1000;
      return khz == khz.roundToDouble()
          ? '${khz.round()} kHz'
          : '${khz.toStringAsFixed(1)} kHz';
    }
    return '${hz.round()} Hz';
  }

  @override
  Widget build(BuildContext context) {
    if (!Platform.isAndroid) {
      return const SafeArea(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('Los efectos de audio nativos solo están disponibles en Android.'),
        ),
      );
    }

    final loudness = _handler.loudnessEnhancer;
    final equalizer = _handler.equalizer;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Audio y ecualizador',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 14),
            StreamBuilder<bool>(
              stream: loudness.enabledStream,
              initialData: loudness.enabled,
              builder: (context, enabledSnap) {
                final enabled = enabledSnap.data ?? false;
                return Card(
                  color: const Color(0xFF222222),
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Refuerzo / nivelador de volumen',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: const Text(
                            'Compensa canciones de YouTube grabadas a bajo volumen.',
                            style: TextStyle(fontSize: 12, color: Color(0xFFB3B3B3)),
                          ),
                          value: enabled,
                          onChanged: (v) => _handler.setLoudnessEnabled(v),
                        ),
                        StreamBuilder<double>(
                          stream: loudness.targetGainStream,
                          initialData: loudness.targetGain,
                          builder: (context, gainSnap) {
                            final gain = (gainSnap.data ?? 0.0).clamp(
                              AppSettings.minLoudnessGainDb,
                              AppSettings.maxLoudnessGainDb,
                            );
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text(
                                      'Ganancia objetivo',
                                      style: TextStyle(fontSize: 13),
                                    ),
                                    Text(
                                      '+${gain.toStringAsFixed(1)} dB',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: enabled
                                            ? const Color(0xFF1DB954)
                                            : const Color(0xFFB3B3B3),
                                      ),
                                    ),
                                  ],
                                ),
                                Slider(
                                  value: gain,
                                  min: AppSettings.minLoudnessGainDb,
                                  max: AppSettings.maxLoudnessGainDb,
                                  divisions: 24,
                                  activeColor: const Color(0xFF1DB954),
                                  onChanged: enabled
                                      ? (v) => _handler.setLoudnessGainDb(v)
                                      : null,
                                ),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    for (final preset in const [0.0, 3.0, 6.0, 9.0])
                                      ChoiceChip(
                                        label: Text('+${preset.round()} dB'),
                                        selected: (gain - preset).abs() < 0.25,
                                        onSelected: enabled
                                            ? (_) => _handler.setLoudnessGainDb(preset)
                                            : null,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  'Consejo: si una pista ya suena fuerte, evita pasar de +6 dB para no saturar.',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF9E9E9E),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 16),
            StreamBuilder<bool>(
              stream: equalizer.enabledStream,
              initialData: equalizer.enabled,
              builder: (context, eqEnabledSnap) {
                final eqEnabled = eqEnabledSnap.data ?? false;
                return Card(
                  color: const Color(0xFF222222),
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Ecualizador',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: const Text(
                            'Ajusta las bandas nativas del audio en Android.',
                            style: TextStyle(fontSize: 12, color: Color(0xFFB3B3B3)),
                          ),
                          value: eqEnabled,
                          onChanged: (v) => _handler.setEqualizerEnabled(v),
                        ),
                        const SizedBox(height: 4),
                        FutureBuilder<AndroidEqualizerParameters>(
                          future: _eqParamsFuture,
                          builder: (context, snap) {
                            if (snap.connectionState == ConnectionState.waiting) {
                              return const Padding(
                                padding: EdgeInsets.symmetric(vertical: 16),
                                child: Center(child: CircularProgressIndicator()),
                              );
                            }
                            if (snap.hasError || !snap.hasData || snap.data!.bands.isEmpty) {
                              return const Padding(
                                padding: EdgeInsets.symmetric(vertical: 12),
                                child: Text(
                                  'Reproduce una canción primero para cargar las bandas del ecualizador de tu dispositivo.',
                                  style: TextStyle(
                                    color: Color(0xFFB3B3B3),
                                    fontSize: 13,
                                  ),
                                ),
                              );
                            }

                            final params = snap.data!;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: [
                                    for (final entry in _presets.entries)
                                      ChoiceChip(
                                        label: Text(entry.key),
                                        selected: _activePreset == entry.key,
                                        onSelected: eqEnabled
                                            ? (_) async {
                                                setState(() => _activePreset = entry.key);
                                                final mapped = _interpolatePreset(
                                                  entry.value,
                                                  params.bands.length,
                                                );
                                                await _handler.applyEqualizerGains(mapped);
                                              }
                                            : null,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                for (final band in params.bands)
                                  StreamBuilder<double>(
                                    stream: band.gainStream,
                                    initialData: band.gain,
                                    builder: (context, bandSnap) {
                                      final rawVal = bandSnap.data ?? band.gain;
                                      final safeVal = rawVal
                                          .clamp(params.minDecibels, params.maxDecibels)
                                          .toDouble();
                                      final sign = safeVal > 0 ? '+' : '';
                                      return Row(
                                        children: [
                                          SizedBox(
                                            width: 56,
                                            child: Text(
                                              _formatHz(band.centerFrequency),
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: Color(0xFFB3B3B3),
                                              ),
                                            ),
                                          ),
                                          Expanded(
                                            child: Slider(
                                              value: safeVal,
                                              min: params.minDecibels,
                                              max: params.maxDecibels,
                                              activeColor: const Color(0xFF1DB954),
                                              onChanged: eqEnabled
                                                  ? (v) {
                                                      if (_activePreset != null) {
                                                        setState(() => _activePreset = null);
                                                      }
                                                      _handler.setEqualizerBandGain(
                                                        band.index,
                                                        v,
                                                      );
                                                    }
                                                  : null,
                                            ),
                                          ),
                                          SizedBox(
                                            width: 54,
                                            child: Text(
                                              '$sign${safeVal.toStringAsFixed(1)} dB',
                                              textAlign: TextAlign.right,
                                              style: const TextStyle(fontSize: 11),
                                            ),
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
