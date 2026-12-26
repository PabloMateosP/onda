class ResolvedAudioStream {
  const ResolvedAudioStream({
    required this.videoId,
    required this.title,
    required this.artist,
    required this.durationMs,
    required this.streamUrl,
    required this.codec,
    required this.bitrateKbps,
    required this.ext,
    this.thumbnailUrl,
  });

  factory ResolvedAudioStream.fromMap(Map<Object?, Object?> map) {
    final thumb = (map['thumbnailUrl'] as String?)?.trim() ?? '';
    return ResolvedAudioStream(
      videoId: (map['videoId'] as String?)?.trim() ?? '',
      title: (map['title'] as String?)?.trim() ?? 'Sin título',
      artist: (map['artist'] as String?)?.trim() ?? 'Desconocido',
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
      streamUrl: (map['streamUrl'] as String?)?.trim() ?? '',
      codec: (map['codec'] as String?)?.trim() ?? 'opus',
      bitrateKbps: (map['bitrateKbps'] as num?)?.toInt() ?? 0,
      ext: (map['ext'] as String?)?.trim() ?? 'webm',
      thumbnailUrl: thumb.isNotEmpty ? thumb : null,
    );
  }

  final String videoId;
  final String title;
  final String artist;
  final int durationMs;
  final String streamUrl;
  final String codec;
  final int bitrateKbps;
  final String ext;
  final String? thumbnailUrl;

  int get estimatedBytes {
    if (bitrateKbps <= 0 || durationMs <= 0) return 0;
    return ((bitrateKbps * 1000 / 8) * (durationMs / 1000)).round();
  }
}
