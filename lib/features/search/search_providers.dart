import '../../core/utils/error_formatter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di/providers.dart';
import '../player/player_providers.dart';
import 'models/search_result.dart';
import 'services/download_manager.dart';
import 'services/newpipe_query_client.dart';

typedef SearchItemList = List<SearchResultItem>;
typedef StringSet = Set<String>;

class SearchUiState {
  const SearchUiState({
    this.query = '',
    this.musicOnly = true,
    this.isLoading = false,
    this.hasSearched = false,
    this.results = const <SearchResultItem>[],
    this.errorMessage,
  });

  final String query;
  final bool musicOnly;
  final bool isLoading;
  final bool hasSearched;
  final SearchItemList results;
  final String? errorMessage;

  SearchUiState copyWith({
    String? query,
    bool? musicOnly,
    bool? isLoading,
    bool? hasSearched,
    SearchItemList? results,
    String? errorMessage,
    bool clearError = false,
  }) {
    return SearchUiState(
      query: query ?? this.query,
      musicOnly: musicOnly ?? this.musicOnly,
      isLoading: isLoading ?? this.isLoading,
      hasSearched: hasSearched ?? this.hasSearched,
      results: results ?? this.results,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

final newPipeQueryClientProvider = Provider<NewPipeQueryClient>((ref) {
  return NewPipeQueryClient();
});

final downloadManagerProvider =
    NotifierProvider<DownloadManager, DownloadTaskMap>(
  DownloadManager.new,
);

final searchControllerProvider =
    NotifierProvider<SearchController, SearchUiState>(
  SearchController.new,
);

final completedTrackIdsProvider = Provider<StringSet>((ref) {
  final tracks = ref.watch(completedTracksProvider).asData?.value ?? const [];
  return tracks.map((t) => t.id).toSet();
});

class SearchController extends Notifier<SearchUiState> {
  int _searchToken = 0;
  bool _disposed = false;

  @override
  SearchUiState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
    });
    return const SearchUiState();
  }

  void setMusicOnly(bool musicOnly) {
    if (state.musicOnly == musicOnly) return;
    state = state.copyWith(musicOnly: musicOnly);
    if (state.query.trim().isNotEmpty &&
        !NewPipeQueryClient.isYouTubeUrl(state.query)) {
      submitSearch(state.query);
    }
  }

  void clear() {
    _searchToken++;
    state = SearchUiState(musicOnly: state.musicOnly);
  }

  Future<void> submitSearch(String rawQuery) async {
    final query = rawQuery.trim();
    if (query.isEmpty) {
      clear();
      return;
    }

    final token = ++_searchToken;
    state = state.copyWith(
      query: query,
      isLoading: true,
      hasSearched: true,
      clearError: true,
    );

    final client = ref.read(newPipeQueryClientProvider);

    try {
      if (NewPipeQueryClient.isYouTubeUrl(query)) {
        final preferredCodec =
            await ref.read(appSettingsProvider).getPreferredCodec();
        final resolved = await client.resolveAudioStream(
          query,
          preferredCodec: preferredCodec,
        );
        if (_disposed || token != _searchToken) return;

        state = state.copyWith(
          isLoading: false,
          results: <SearchResultItem>[
            SearchResultItem(
              videoId: resolved.videoId,
              url: query,
              title: resolved.title,
              artist: resolved.artist,
              durationMs: resolved.durationMs,
              thumbnailUrl: resolved.thumbnailUrl,
              isMusic: true,
            ),
          ],
          clearError: true,
        );
        return;
      }

      final items = await client.search(query, musicOnly: state.musicOnly);
      if (_disposed || token != _searchToken) return;

      state = state.copyWith(
        isLoading: false,
        results: items,
        clearError: true,
      );
    } catch (e) {
      if (_disposed || token != _searchToken) return;
      state = state.copyWith(
        isLoading: false,
        results: const <SearchResultItem>[],
        errorMessage: formatUserError(e),
      );
    }
  }
}
