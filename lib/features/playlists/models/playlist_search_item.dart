class PlaylistSearchItem {
  const PlaylistSearchItem({
    required this.playlistId,
    required this.url,
    required this.title,
    required this.uploader,
    required this.streamCount,
    this.thumbnailUrl,
  });

  factory PlaylistSearchItem.fromMap(Map<Object?, Object?> map) {
    final rawUrl = (map['url'] as String?)?.trim() ?? '';
    final rawId = (map['playlistId'] as String?)?.trim() ?? '';
    final rawTitle = (map['title'] as String?)?.trim() ?? '';
    final rawUploader = (map['uploader'] as String?)?.trim() ?? '';
    final rawThumb = (map['thumbnailUrl'] as String?)?.trim() ?? '';
    final count = (map['streamCount'] as num?)?.toInt() ?? -1;

    return PlaylistSearchItem(
      playlistId: rawId.isNotEmpty ? rawId : rawUrl,
      url: rawUrl,
      title: rawTitle.isNotEmpty ? rawTitle : 'Playlist sin título',
      uploader: rawUploader.isNotEmpty ? rawUploader : 'Desconocido',
      streamCount: count,
      thumbnailUrl: rawThumb.isNotEmpty ? rawThumb : null,
    );
  }

  final String playlistId;
  final String url;
  final String title;
  final String uploader;
  final int streamCount;
  final String? thumbnailUrl;
}
