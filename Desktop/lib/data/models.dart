import '../core/l10n.dart';

enum MediaKind { movie, tv }

MediaKind? _kindOf(Object? value) => switch (value) {
      'movie' => MediaKind.movie,
      'tv' => MediaKind.tv,
      _ => null,
    };

/// A movie or a series in lists: shelves, search, recommendations.
class MediaSummary {
  final int id;
  final MediaKind kind;
  final String title;
  final String originalTitle;
  final String overview;
  final String? posterPath;
  final String? backdropPath;

  /// Release date of the movie or the first episode. TMDB sometimes sends "".
  final String? date;
  final double voteAverage;
  final int voteCount;
  final List<int> genreIds;

  const MediaSummary({
    required this.id,
    required this.kind,
    required this.title,
    required this.originalTitle,
    required this.overview,
    this.posterPath,
    this.backdropPath,
    this.date,
    this.voteAverage = 0,
    this.voteCount = 0,
    this.genreIds = const [],
  });

  int? get year {
    final d = date;
    if (d == null || d.length < 4) return null;
    return int.tryParse(d.substring(0, 4));
  }

  String get key => '${kind.name}-$id';

  /// From a TMDB list item. People and unknown kinds return null.
  static MediaSummary? fromJson(Map<String, dynamic> json, {MediaKind? kind}) {
    final resolved = kind ?? _kindOf(json['media_type']);
    if (resolved == null) return null;
    final isMovie = resolved == MediaKind.movie;
    final title = (isMovie ? json['title'] : json['name']) as String?;
    if (title == null || title.isEmpty) return null;
    final date = (isMovie ? json['release_date'] : json['first_air_date']) as String?;
    return MediaSummary(
      id: json['id'] as int,
      kind: resolved,
      title: title,
      originalTitle: (isMovie ? json['original_title'] : json['original_name']) as String? ?? title,
      overview: json['overview'] as String? ?? '',
      posterPath: json['poster_path'] as String?,
      backdropPath: json['backdrop_path'] as String?,
      date: (date == null || date.isEmpty) ? null : date,
      voteAverage: (json['vote_average'] as num?)?.toDouble() ?? 0,
      voteCount: (json['vote_count'] as num?)?.toInt() ?? 0,
      genreIds: ((json['genre_ids'] as List?) ?? const []).whereType<int>().toList(),
    );
  }

  /// In TMDB's own list format, so [fromJson] reads it back.
  Map<String, dynamic> toJson() {
    final isMovie = kind == MediaKind.movie;
    return {
      'id': id,
      'media_type': kind.name,
      isMovie ? 'title' : 'name': title,
      isMovie ? 'original_title' : 'original_name': originalTitle,
      'overview': overview,
      'poster_path': ?posterPath,
      'backdrop_path': ?backdropPath,
      isMovie ? 'release_date' : 'first_air_date': ?date,
      'vote_average': voteAverage,
      'vote_count': voteCount,
      'genre_ids': genreIds,
    };
  }

  @override
  bool operator ==(Object other) => other is MediaSummary && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

class CastMember {
  final int id;
  final String name;
  final String? character;
  final String? profilePath;

  const CastMember({required this.id, required this.name, this.character, this.profilePath});

  factory CastMember.fromJson(Map<String, dynamic> json) => CastMember(
        id: json['id'] as int,
        name: json['name'] as String? ?? '',
        character: (json['character'] as String?)?.trim().isEmpty ?? true ? null : json['character'] as String,
        profilePath: json['profile_path'] as String?,
      );
}

class SeasonSummary {
  final int number;
  final String name;
  final int episodeCount;
  final String? posterPath;
  final String? airDate;

  const SeasonSummary({
    required this.number,
    required this.name,
    required this.episodeCount,
    this.posterPath,
    this.airDate,
  });
}

/// Full card of a title: everything the title screen shows.
class TitleDetails {
  final MediaSummary summary;
  final String? tagline;

  /// Minutes: the movie length or a typical episode.
  final int? runtime;
  final List<String> genres;
  final String? imdbId;
  final int budget;
  final int revenue;
  final List<CastMember> cast;
  final String? logoPath;
  final List<String> stills;
  final List<SeasonSummary> seasons;

  const TitleDetails({
    required this.summary,
    this.tagline,
    this.runtime,
    this.genres = const [],
    this.imdbId,
    this.budget = 0,
    this.revenue = 0,
    this.cast = const [],
    this.logoPath,
    this.stills = const [],
    this.seasons = const [],
  });
}

class Episode {
  final int number;
  final String name;
  final String overview;
  final String? stillPath;
  final int? runtime;
  final String? airDate;
  const Episode({required this.number, required this.name, this.overview = '', this.stillPath, this.runtime, this.airDate});
}

class Trailer {
  final String key;
  final String name;
  const Trailer({required this.key, required this.name});
}

enum ProviderAccess { subscription, free, rent, buy }

class WatchService {
  final int id;
  final String name;
  final String? logoPath;
  final ProviderAccess access;
  const WatchService({required this.id, required this.name, this.logoPath, required this.access});
}

class PersonSummary {
  final int id;
  final String name;
  final String? profilePath;
  final String? knownFor;
  const PersonSummary({required this.id, required this.name, this.profilePath, this.knownFor});
}

class SearchResults {
  final List<MediaSummary> media;
  final List<PersonSummary> people;
  const SearchResults(this.media, this.people);
}

/// Genre names for card captions, in the nominative: "Drama", "Sci-Fi".
String? genreLabel(int id) {
  final ru = switch (id) {
    28 => 'Боевик',
    10759 => 'Экшен',
    12 => 'Приключения',
    16 => 'Мультфильм',
    35 => 'Комедия',
    80 => 'Криминал',
    99 => 'Документальный',
    18 => 'Драма',
    10751 => 'Семейный',
    14 => 'Фэнтези',
    36 => 'История',
    27 => 'Ужасы',
    10402 => 'Музыка',
    9648 => 'Детектив',
    10749 => 'Мелодрама',
    878 || 10765 => 'Фантастика',
    53 => 'Триллер',
    10752 || 10768 => 'Военный',
    37 => 'Вестерн',
    10762 => 'Детский',
    10764 => 'Реалити',
    10767 => 'Ток-шоу',
    10766 => 'Мыльная опера',
    10770 => 'Телефильм',
    _ => null,
  };
  return ru == null ? null : tr(ru);
}
