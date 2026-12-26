class SearchResultItem {
  const SearchResultItem({
    required this.videoId,
    required this.url,
    required this.title,
    required this.artist,
    required this.durationMs,
    this.thumbnailUrl,
    this.isMusic = false,
  });

  factory SearchResultItem.fromMap(
    Map<Object?, Object?> map, {
    bool isMusic = false,
  }) {
    final url = (map['url'] as String?) ?? '';
    final rawId = (map['videoId'] as String?) ?? '';
    final videoId = rawId.isNotEmpty ? rawId : extractVideoId(url);
    final durationSec = (map['durationSeconds'] as num?)?.toInt() ?? 0;
    final rawTitle = (map['title'] as String?)?.trim() ?? '';
    final rawArtist = (map['artist'] as String?)?.trim() ?? '';
    final rawThumb = (map['thumbnailUrl'] as String?)?.trim() ?? '';

    return SearchResultItem(
      videoId: videoId,
      url: url,
      title: rawTitle.isNotEmpty ? rawTitle : 'Sin título',
      artist: rawArtist.isNotEmpty ? rawArtist : 'Desconocido',
      durationMs: durationSec > 0 ? durationSec * 1000 : 0,
      thumbnailUrl: rawThumb.isNotEmpty ? rawThumb : null,
      isMusic: isMusic,
    );
  }

  final String videoId;
  final String url;
  final String title;
  final String artist;
  final int durationMs;
  final String? thumbnailUrl;
  final bool isMusic;

  static String extractVideoId(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    final v = uri.queryParameters['v'];
    if (v != null && v.isNotEmpty) return v;
    if (uri.host.contains('youtu.be') && uri.pathSegments.isNotEmpty) {
      return uri.pathSegments.first;
    }
    final shortsIdx = uri.pathSegments.indexOf('shorts');
    if (shortsIdx != -1 && shortsIdx + 1 < uri.pathSegments.length) {
      return uri.pathSegments[shortsIdx + 1];
    }
    return url;
  }
}
