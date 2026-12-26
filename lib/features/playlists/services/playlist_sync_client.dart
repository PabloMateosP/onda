import 'package:flutter/services.dart';

import '../../search/models/search_result.dart';
import '../models/remote_playlist.dart';

typedef RawMap = Map<Object?, Object?>;

class PlaylistSyncException implements Exception {
  const PlaylistSyncException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

class PlaylistSyncClient {
  PlaylistSyncClient({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('com.pablo.onda/extractor');

  final MethodChannel _channel;

  static String? normalizePlaylistUrl(String raw) {
    final trimmed = raw.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) return null;
    final host = uri.host.toLowerCase();
    final isYt = host == 'youtu.be' ||
        host.endsWith('youtube.com') ||
        host.endsWith('youtube-nocookie.com');
    if (!isYt) return null;

    final listId = uri.queryParameters['list'];
    if (listId != null && listId.isNotEmpty) {
      return 'https://www.youtube.com/playlist?list=$listId';
    }
    return null;
  }

  Future<RemotePlaylistInfo> fetchPlaylist(
    String rawUrl, {
    int maxItems = 300,
  }) async {
    final normalized = normalizePlaylistUrl(rawUrl) ?? rawUrl.trim();
    if (normalizePlaylistUrl(normalized) == null) {
      throw const PlaylistSyncException(
        'INVALID_URL',
        'Pega una URL válida de playlist de YouTube (debe incluir list=...).',
      );
    }

    try {
      final rawMap = await _channel.invokeMapMethod<Object?, Object?>(
        'fetchPlaylist',
        <String, Object>{
          'url': normalized,
          'maxItems': maxItems,
        },
      );
      if (rawMap == null) {
        throw const PlaylistSyncException(
          'EMPTY_RESPONSE',
          'No se recibieron datos de la playlist.',
        );
      }

      final rawItems = rawMap['items'];
      final items = <SearchResultItem>[];
      if (rawItems is List<Object?>) {
        for (final entry in rawItems) {
          if (entry is RawMap) {
            final item = SearchResultItem.fromMap(entry, isMusic: true);
            if (item.videoId.isNotEmpty && item.url.isNotEmpty) {
              items.add(item);
            }
          }
        }
      }

      final rawThumb = (rawMap['thumbnailUrl'] as String?)?.trim() ?? '';
      return RemotePlaylistInfo(
        playlistId: (rawMap['playlistId'] as String?)?.trim() ?? normalized,
        sourceUrl: normalized,
        title: (rawMap['title'] as String?)?.trim() ?? 'Playlist de YouTube',
        uploader: (rawMap['uploader'] as String?)?.trim() ?? 'Desconocido',
        thumbnailUrl: rawThumb.isNotEmpty ? rawThumb : null,
        streamCount: (rawMap['streamCount'] as num?)?.toInt() ?? items.length,
        items: List.of(items, growable: false),
      );
    } on PlatformException catch (e) {
      throw PlaylistSyncException(
        e.code,
        e.message ?? 'Error al leer la playlist de YouTube.',
      );
    }
  }
}
