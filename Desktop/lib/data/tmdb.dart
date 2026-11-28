import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:http/http.dart' as http;

import '../core/config.dart';
import '../core/l10n.dart';
import 'models.dart';

/// A way to reach the catalog: API and image hosts.
class CatalogMirror {
  final String id;
  final Uri api;
  final Uri images;
  const CatalogMirror(this.id, this.api, this.images);

  static final direct = CatalogMirror(
    'direct',
    Uri.parse('https://api.themoviedb.org/3/'),
    Uri.parse('https://image.tmdb.org/t/p/'),
  );

  /// Own proxy: forwards requests to TMDB as is.
  static CatalogMirror? get grain {
    final base = Uri.tryParse(Config.catalogProxy);
    if (base == null || base.host.isEmpty) return null;
    final root = base.path.endsWith('/') ? base : base.replace(path: '${base.path}/');
    return CatalogMirror('grain', root.resolve('3/'), root.resolve('t/p/'));
  }

  /// Community mirrors — the last resort.
  static final lampa = CatalogMirror(
    'lampa',
    Uri.parse('https://apitmdb.cub.best/3/'),
    Uri.parse('https://imagetmdb.com/t/p/'),
  );

  static List<CatalogMirror> get all => [direct, ?grain, lampa];
}

enum ImageSize {
  posterSmall('w154'),
  poster('w342'),
  posterLarge('w500'),
  backdrop('w780'),
  backdropLarge('w1280'),
  original('original'),
  profile('w185'),
  still('w300'),
  logo('w92');

  final String path;
  const ImageSize(this.path);
}

class CatalogException implements Exception {
  final String message;
  const CatalogException(this.message);
  @override
  String toString() => message;
}

/// TMDB catalog client.
///
/// TMDB often does not open without a VPN in some countries: the request hangs
/// until the timeout. The client tries the routes in order — direct, own
/// proxy, mirror — and sticks to the one that answered, so images and the
/// next requests go straight there.
class Tmdb {
  Tmdb._();
  static final instance = Tmdb._();

  final _client = http.Client();
  final _mirrors = CatalogMirror.all;
  int _current = 0;
  bool _confirmed = false;

  CatalogMirror get mirror => _mirrors[_current];

  Uri? image(String? path, ImageSize size) {
    if (path == null || path.isEmpty) return null;
    final clean = path.startsWith('/') ? path.substring(1) : path;
    // TMDB's w1280 frames are progressive JPEGs, which Flutter on Linux
    // draws only as a strip at the top: take the baseline w780 there.
    final shown = size == ImageSize.backdropLarge && defaultTargetPlatform == TargetPlatform.linux ? ImageSize.backdrop : size;
    return mirror.images.resolve('${shown.path}/$clean');
  }

  // MARK: Shelves

  /// One page of a list, for "All".
  Future<List<MediaSummary>> page(String path, int page, {MediaKind? kind}) => _list(path, kind: kind, query: {'page': '$page'});

  Future<List<MediaSummary>> discoverQuery(MediaKind kind, Map<String, String> query) =>
      _list(kind == MediaKind.movie ? 'discover/movie' : 'discover/tv', kind: kind, query: query);

  Future<List<MediaSummary>> trendingWeek() => _list('trending/all/week');
  Future<List<MediaSummary>> trendingToday() => _list('trending/all/day');
  Future<List<MediaSummary>> popularMovies() => _list('movie/popular', kind: MediaKind.movie);
  Future<List<MediaSummary>> popularShows() => _list('tv/popular', kind: MediaKind.tv);
  Future<List<MediaSummary>> topMovies() => _list('movie/top_rated', kind: MediaKind.movie);
  Future<List<MediaSummary>> topShows() => _list('tv/top_rated', kind: MediaKind.tv);
  Future<List<MediaSummary>> nowPlaying() => _list('movie/now_playing', kind: MediaKind.movie);
  Future<List<MediaSummary>> airing() => _list('tv/on_the_air', kind: MediaKind.tv);

  /// Popular titles of a genre: titles with a handful of votes stay out.
  Future<List<MediaSummary>> discover(MediaKind kind, int genre, {int page = 1}) => _list(
        kind == MediaKind.movie ? 'discover/movie' : 'discover/tv',
        kind: kind,
        query: {
          'with_genres': '$genre',
          'sort_by': 'popularity.desc',
          'vote_count.gte': '150',
          'page': '$page',
        },
      );

  Future<List<MediaSummary>> recommendations(MediaSummary item) =>
      _list('${_segment(item.kind)}/${item.id}/recommendations', kind: item.kind);

  // MARK: Search

  /// Movies, series and notable people. A year at the end of the query
  /// ("Interstellar 2014") is cut off and lifts titles of that year.
  Future<SearchResults> search(String query) async {
    final (text, year) = splitYear(query);
    final page = await _get('search/multi', query: {'query': text});
    final results = (page['results'] as List? ?? const []).cast<Map<String, dynamic>>();
    var media = results.map(MediaSummary.fromJson).whereType<MediaSummary>().toList();
    if (year != null) {
      media = [...media.where((m) => m.year == year), ...media.where((m) => m.year != year)];
    }
    final people = results
        .where((r) => r['media_type'] == 'person')
        .where((r) => r['profile_path'] != null || ((r['popularity'] as num?) ?? 0) > 2)
        .map((r) => PersonSummary(
              id: r['id'] as int,
              name: r['name'] as String? ?? '',
              profilePath: r['profile_path'] as String?,
              knownFor: r['known_for_department'] as String?,
            ))
        .toList();
    return SearchResults(media, people);
  }

  static (String, int?) splitYear(String query) {
    final match = RegExp(r'^(.*\S)\s+((?:19|20)\d{2})$').firstMatch(query.trim());
    if (match == null) return (query.trim(), null);
    return (match.group(1)!, int.parse(match.group(2)!));
  }

  // MARK: Title

  Future<TitleDetails> details(MediaSummary item) async {
    final segment = _segment(item.kind);
    final raw = await _get('$segment/${item.id}', query: {
      'append_to_response': 'credits,external_ids,images',
      'include_image_language': _imageLanguages,
    });
    var overview = raw['overview'] as String? ?? '';
    if (overview.isEmpty && L10n.isRu) {
      try {
        final english = await _get('$segment/${item.id}', language: 'en-US');
        overview = english['overview'] as String? ?? '';
      } catch (_) {}
    }
    final summary = MediaSummary.fromJson({...raw, 'overview': overview}, kind: item.kind) ?? item;
    final images = raw['images'] as Map<String, dynamic>? ?? const {};
    final runtimes = (raw['episode_run_time'] as List?)?.whereType<int>().toList() ?? const [];
    return TitleDetails(
      summary: summary,
      tagline: (raw['tagline'] as String?)?.trim().isEmpty ?? true ? null : raw['tagline'] as String,
      runtime: item.kind == MediaKind.movie ? raw['runtime'] as int? : (runtimes.isEmpty ? null : runtimes.first),
      genres: ((raw['genres'] as List?) ?? const [])
          .map((g) => (g as Map<String, dynamic>)['name'] as String? ?? '')
          .where((n) => n.isNotEmpty)
          .map((n) => n[0].toUpperCase() + n.substring(1))
          .toList(),
      imdbId: (raw['external_ids'] as Map<String, dynamic>?)?['imdb_id'] as String? ?? raw['imdb_id'] as String?,
      budget: (raw['budget'] as num?)?.toInt() ?? 0,
      revenue: (raw['revenue'] as num?)?.toInt() ?? 0,
      cast: (((raw['credits'] as Map<String, dynamic>?)?['cast'] as List?) ?? const [])
          .take(20)
          .map((c) => CastMember.fromJson(c as Map<String, dynamic>))
          .toList(),
      logoPath: pickLogo((images['logos'] as List? ?? const []).cast<Map<String, dynamic>>()),
      stills: (images['backdrops'] as List? ?? const [])
          .cast<Map<String, dynamic>>()
          .where((b) => b['iso_639_1'] == null)
          .map((b) => b['file_path'] as String)
          .take(12)
          .toList(),
      seasons: (raw['seasons'] as List? ?? const [])
          .cast<Map<String, dynamic>>()
          .where((s) => (s['season_number'] as int? ?? 0) > 0)
          .map((s) => SeasonSummary(
                number: s['season_number'] as int,
                name: s['name'] as String? ?? '',
                episodeCount: s['episode_count'] as int? ?? 0,
                posterPath: s['poster_path'] as String?,
                airDate: s['air_date'] as String?,
              ))
          .toList(),
    );
  }

  Future<List<Episode>> season(int showId, int number) async {
    final raw = await _get('tv/$showId/season/$number');
    return (raw['episodes'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map((e) => Episode(
              number: e['episode_number'] as int? ?? 0,
              name: e['name'] as String? ?? '',
              overview: e['overview'] as String? ?? '',
              stillPath: e['still_path'] as String?,
              runtime: e['runtime'] as int?,
              airDate: e['air_date'] as String?,
            ))
        .toList();
  }

  final _logos = <String, String?>{};

  /// The title's logo for the showcase: interface language first, then English.
  Future<String?> logo(MediaSummary item) async {
    if (_logos.containsKey(item.key)) return _logos[item.key];
    try {
      final raw = await _get('${_segment(item.kind)}/${item.id}/images', query: {
        'include_image_language': _imageLanguages,
      }, language: null);
      final path = pickLogo((raw['logos'] as List? ?? const []).cast<Map<String, dynamic>>());
      _logos[item.key] = path;
      return path;
    } catch (_) {
      return null;
    }
  }

  static String? pickLogo(List<Map<String, dynamic>> logos) {
    final preferred = L10n.isRu ? 'ru' : 'en';
    int rank(Object? language) => language == preferred ? 0 : (language == 'en' ? 1 : (language == null ? 2 : 3));
    final usable = logos.where((l) => (l['file_path'] as String?)?.endsWith('.svg') == false).toList()
      ..sort((a, b) => rank(a['iso_639_1']).compareTo(rank(b['iso_639_1'])));
    if (usable.isEmpty || rank(usable.first['iso_639_1']) == 3) return null;
    return usable.first['file_path'] as String?;
  }

  Future<List<Trailer>> trailers(MediaSummary item) async {
    final raw = await _get('${_segment(item.kind)}/${item.id}/videos', query: {
      'include_video_language': '${L10n.isRu ? 'ru,' : ''}en,null',
    }, language: null);
    final videos = (raw['results'] as List? ?? const []).cast<Map<String, dynamic>>()
        .where((v) => v['site'] == 'YouTube' && (v['type'] == 'Trailer' || v['type'] == 'Teaser'))
        .toList();
    int rank(Map<String, dynamic> v) =>
        (v['iso_639_1'] == (L10n.isRu ? 'ru' : 'en') ? 0 : 2) + (v['type'] == 'Trailer' ? 0 : 1);
    videos.sort((a, b) => rank(a).compareTo(rank(b)));
    return videos.map((v) => Trailer(key: v['key'] as String, name: v['name'] as String? ?? '')).toList();
  }

  Future<List<WatchService>> watchProviders(MediaSummary item) async {
    final raw = await _get('${_segment(item.kind)}/${item.id}/watch/providers', language: null);
    final region = (raw['results'] as Map<String, dynamic>?)?[L10n.region] as Map<String, dynamic>?;
    if (region == null) return const [];
    final services = <WatchService>[];
    final seen = <int>{};
    for (final (key, access) in [
      ('flatrate', ProviderAccess.subscription),
      ('free', ProviderAccess.free),
      ('ads', ProviderAccess.free),
      ('rent', ProviderAccess.rent),
      ('buy', ProviderAccess.buy),
    ]) {
      for (final p in (region[key] as List? ?? const []).cast<Map<String, dynamic>>()) {
        final id = p['provider_id'] as int;
        if (!seen.add(id)) continue;
        services.add(WatchService(
          id: id,
          name: p['provider_name'] as String? ?? '',
          logoPath: p['logo_path'] as String?,
          access: access,
        ));
      }
    }
    return services;
  }

  // MARK: Transport

  String get _imageLanguages => '${L10n.isRu ? 'ru,' : ''}en,null';

  static String _segment(MediaKind kind) => kind == MediaKind.movie ? 'movie' : 'tv';

  Future<List<MediaSummary>> _list(String path, {MediaKind? kind, Map<String, String> query = const {}}) async {
    final page = await _get(path, query: query);
    return (page['results'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map((r) => MediaSummary.fromJson(r, kind: kind))
        .whereType<MediaSummary>()
        .where((m) => m.posterPath != null)
        .toList();
  }

  Future<Map<String, dynamic>> _get(
    String path, {
    Map<String, String> query = const {},
    String? language = '',
  }) async {
    if (Config.tmdbToken.isEmpty) throw CatalogException(tr('Не задан ключ каталога'));
    final params = {
      ...query,
      if (language != null) 'language': language.isEmpty ? L10n.tmdbLanguage : language,
    };
    Object? lastError;
    final order = [_current, for (var i = 0; i < _mirrors.length; i++) if (i != _current) i];
    for (final index in order) {
      final mirror = _mirrors[index];
      final uri = mirror.api.resolve(path).replace(queryParameters: params.isEmpty ? null : params);
      // An unconfirmed route gets a short timeout: a hanging TMDB should not
      // keep the whole screen waiting before the proxy is tried.
      final timeout = index == _current && _confirmed ? const Duration(seconds: 20) : const Duration(seconds: 7);
      try {
        final response = await _client.get(uri, headers: {
          'Authorization': 'Bearer ${Config.tmdbToken}',
          'Accept': 'application/json',
        }).timeout(timeout);
        if (response.statusCode == 401) throw const CatalogException('unauthorized');
        if (response.statusCode >= 500 || response.statusCode == 403) {
          lastError = CatalogException('HTTP ${response.statusCode}');
          continue;
        }
        if (response.statusCode != 200) throw CatalogException('HTTP ${response.statusCode}');
        _current = index;
        _confirmed = true;
        return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      } on CatalogException {
        rethrow;
      } catch (error) {
        lastError = error;
      }
    }
    throw CatalogException(lastError?.toString() ?? 'unreachable');
  }
}
