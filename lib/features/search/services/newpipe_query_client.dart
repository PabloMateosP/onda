import 'package:flutter/services.dart';

import '../../playlists/models/playlist_search_item.dart';
import '../models/resolved_audio_stream.dart';
import '../models/search_result.dart';

class NewPipeQueryException implements Exception {
  const NewPipeQueryException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

class NewPipeQueryClient {
  NewPipeQueryClient({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('com.pablo.onda/extractor');

  final MethodChannel _channel;

  Future<List<SearchResultItem>> search(
    String query, {
    bool musicOnly = true,
    int limit = 20,
  }) async {
    try {
      final rawList = await _channel.invokeListMethod<Object?>(
        'search',
        <String, Object>{
          'query': query.trim(),
          'musicOnly': musicOnly,
          'limit': limit,
        },
      );
      if (rawList == null) return const [];

      final items = <SearchResultItem>[];
      for (final entry in rawList) {
        if (entry is Map<Object?, Object?>) {
          final item = SearchResultItem.fromMap(entry, isMusic: musicOnly);
          if (item.videoId.isNotEmpty && item.url.isNotEmpty) {
            items.add(item);
          }
        }
      }
      return List.of(items, growable: false);
    } on PlatformException catch (e) {
      throw NewPipeQueryException(
        e.code,
        e.message ?? 'Error al buscar en YouTube.',
      );
    }
  }

  Future<ResolvedAudioStream> resolveAudioStream(
    String url, {
    String preferredCodec = 'opus',
  }) async {
    try {
      final rawMap = await _channel.invokeMapMethod<Object?, Object?>(
        'resolveAudioStream',
        <String, Object>{
          'url': url.trim(),
          'preferredCodec': preferredCodec,
        },
      );
      if (rawMap == null) {
        throw const NewPipeQueryException(
          'EMPTY_RESPONSE',
          'No se recibieron datos del stream de audio.',
        );
      }
      final stream = ResolvedAudioStream.fromMap(rawMap);
      if (stream.streamUrl.isEmpty) {
        throw const NewPipeQueryException(
          'EMPTY_STREAM',
          'No se encontró URL directa para descargar el audio.',
        );
      }
      return stream;
    } on PlatformException catch (e) {
      throw NewPipeQueryException(
        e.code,
        e.message ?? 'Error al resolver el stream de audio.',
      );
    }
  }

  Future<List<PlaylistSearchItem>> searchPlaylists(
    String query, {
    int limit = 15,
  }) async {
    try {
      final rawList = await _channel.invokeListMethod<Object?>(
        'searchPlaylists',
        <String, Object>{
          'query': query.trim(),
          'limit': limit,
        },
      );
      if (rawList == null) return const [];

      final items = <PlaylistSearchItem>[];
      for (final entry in rawList) {
        if (entry is Map<Object?, Object?>) {
          final item = PlaylistSearchItem.fromMap(entry);
          if (item.url.isNotEmpty) {
            items.add(item);
          }
        }
      }
      return List.of(items, growable: false);
    } on PlatformException catch (e) {
      throw NewPipeQueryException(
        e.code,
        e.message ?? 'Error al buscar playlists en YouTube.',
      );
    }
  }

  Future<List<String>> getSuggestions(
    String query, {
    int limit = 8,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    try {
      final rawList = await _channel.invokeListMethod<Object?>(
        'getSuggestions',
        <String, Object>{
          'query': trimmed,
          'limit': limit,
        },
      );
      if (rawList == null) return const [];
      return rawList
          .whereType<String>()
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  static bool isYouTubeUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) return false;
    final host = uri.host.toLowerCase();
    return host == 'youtu.be' ||
        host.endsWith('youtube.com') ||
        host.endsWith('youtube-nocookie.com');
  }
}
