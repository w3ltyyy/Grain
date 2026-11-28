import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../core/l10n.dart';
import '../core/storage.dart';
import '../release/core.dart';
import '../release/parser.dart';
import '../release/ranker.dart';

enum SourceKind {
  jacred('JacRed'),
  torznab('Torznab'),
  stremio('Stremio');

  final String label;
  const SourceKind(this.label);
}

/// A source the user added. The app ships with none: what to search and
/// where is the user's choice. The type is detected from how the address
/// answers.
class SourceConfig {
  final String id;
  final SourceKind kind;
  final String name;
  final String address;
  final String? apiKey;
  final bool enabled;

  /// Trackers added to this source's magnets.
  final List<String> trackers;

  const SourceConfig({
    required this.id,
    required this.kind,
    required this.name,
    required this.address,
    this.apiKey,
    this.enabled = true,
    this.trackers = const [],
  });

  /// A UUID, like the Apple apps: sources are shared between devices.
  static String newId() {
    final rng = math.Random.secure();
    final b = List.generate(16, (_) => rng.nextInt(256));
    b[6] = (b[6] & 0x0F) | 0x40;
    b[8] = (b[8] & 0x3F) | 0x80;
    final hex = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  String get host => Uri.tryParse(address)?.host ?? address;

  SourceConfig copyWith({bool? enabled, String? id, String? apiKey}) => SourceConfig(
        id: id ?? this.id, kind: kind, name: name, address: address, apiKey: apiKey ?? this.apiKey,
        enabled: enabled ?? this.enabled, trackers: trackers,
      );

  /// In the Apple apps' SourceConfig form; the key travels separately.
  Map<String, dynamic> toShared() =>
      {'id': id, 'kind': kind.name, 'name': name, 'address': address, 'isEnabled': enabled, 'trackers': trackers};

  Map<String, dynamic> toJson() => {
        'id': id, 'kind': kind.name, 'name': name, 'address': address,
        if (apiKey != null) 'apiKey': apiKey, 'enabled': enabled, 'trackers': trackers,
      };

  static SourceConfig? fromJson(Map<String, dynamic> json) {
    final kind = SourceKind.values.where((k) => k.name == json['kind']).firstOrNull;
    if (kind == null) return null;
    return SourceConfig(
      id: json['id'] as String,
      kind: kind,
      name: json['name'] as String? ?? kind.label,
      address: json['address'] as String,
      apiKey: json['apiKey'] as String?,
      enabled: json['enabled'] as bool? ?? json['isEnabled'] as bool? ?? true,
      trackers: (json['trackers'] as List? ?? const []).whereType<String>().toList(),
    );
  }

  Indexer get indexer => switch (kind) {
        SourceKind.jacred => JacRedIndexer(this),
        SourceKind.torznab => TorznabIndexer(this),
        SourceKind.stremio => StremioIndexer(this),
      };
}

/// How a source answered its last check.
class SourceStatus {
  final bool ok;
  final int? milliseconds;
  final String? error;
  const SourceStatus.ok(this.milliseconds) : ok = true, error = null;
  const SourceStatus.failed(this.error) : ok = false, milliseconds = null;
}

/// The user's sources, saved between launches.
class SourceStore extends ChangeNotifier {
  SourceStore._();
  static final instance = SourceStore._();

  final _sources = <SourceConfig>[];
  final statuses = <String, SourceStatus>{};
  bool _loaded = false;

  /// When the list last changed: the newer list wins between devices.
  DateTime? changedAt;

  /// Called after a change worth syncing.
  VoidCallback? onChange;

  static final _uuid = RegExp(r'^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$');

  List<SourceConfig> get all => List.unmodifiable(_sources);
  List<SourceConfig> get enabled => _sources.where((s) => s.enabled).toList();
  bool get isEmpty => _sources.isEmpty;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final json = await Storage.read('sources');
    final list = (json?['sources'] as List?) ?? const [];
    _sources
      ..clear()
      ..addAll(list
          .whereType<Map<String, dynamic>>()
          .map(SourceConfig.fromJson)
          .whereType<SourceConfig>()
          // Ids from before sync become UUIDs.
          .map((s) => _uuid.hasMatch(s.id) ? s : s.copyWith(id: SourceConfig.newId())));
    final changed = json?['changedAt'];
    changedAt = changed is num ? fromAppleDate(changed) : null;
    notifyListeners();
    for (final source in _sources) {
      check(source);
    }
  }

  Future<void> _save() => Storage.write('sources', {
        'sources': _sources.map((s) => s.toJson()).toList(),
        if (changedAt != null) 'changedAt': appleDate(changedAt!),
      });

  Future<void> _touch() async {
    changedAt = DateTime.now();
    notifyListeners();
    await _save();
    onChange?.call();
  }

  /// The list for linked devices, keys included; sealed with the library.
  Map<String, dynamic>? get shared {
    final at = changedAt;
    if (at == null) return null;
    return {
      'list': _sources.map((s) => s.toShared()).toList(),
      'keys': {for (final s in _sources) if (s.apiKey != null && s.apiKey!.isNotEmpty) s.id: s.apiKey},
      'changedAt': appleDate(at),
    };
  }

  /// Another device's list, if it is newer.
  Future<void> absorbShared(Map other) async {
    final at = other['changedAt'];
    if (at is! num || (changedAt != null && !fromAppleDate(at).isAfter(changedAt!))) return;
    final keys = other['keys'] is Map ? other['keys'] as Map : const {};
    final list = (other['list'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => SourceConfig.fromJson(m.cast<String, dynamic>()))
        .whereType<SourceConfig>()
        .map((s) => s.copyWith(apiKey: keys[s.id] as String?))
        .toList();
    _sources
      ..clear()
      ..addAll(list);
    changedAt = fromAppleDate(at);
    notifyListeners();
    await _save();
    for (final source in _sources) {
      check(source);
    }
  }

  Future<void> add(SourceConfig source) async {
    _sources.removeWhere((s) => s.address == source.address);
    _sources.add(source);
    await _touch();
    check(source);
  }

  Future<void> remove(SourceConfig source) async {
    _sources.removeWhere((s) => s.id == source.id);
    statuses.remove(source.id);
    await _touch();
  }

  Future<void> toggle(SourceConfig source) async {
    final index = _sources.indexWhere((s) => s.id == source.id);
    if (index < 0) return;
    _sources[index] = source.copyWith(enabled: !source.enabled);
    await _touch();
  }

  /// A real search, timed: "answers" means it found something, not just
  /// that the host is up.
  Future<void> check(SourceConfig source) async {
    final watch = Stopwatch()..start();
    try {
      await source.indexer.ping();
      statuses[source.id] = SourceStatus.ok(watch.elapsedMilliseconds);
    } catch (error) {
      statuses[source.id] = SourceStatus.failed(describeError(error));
    }
    notifyListeners();
  }

  /// All enabled sources at once. A slow or broken source does not hold the
  /// others: each has its own timeout, and an error is not "nothing found".
  Future<SearchOutcome> search(IndexerQuery query) async {
    final sources = enabled;
    if (sources.isEmpty) return const SearchOutcome([], [], noSources: true);
    final errors = <String>[];
    final lists = await Future.wait(sources.map((source) async {
      try {
        return await source.indexer.search(query);
      } catch (error) {
        errors.add('${source.name}: ${describeError(error)}');
        return <TorrentCandidate>[];
      }
    }));
    final merged = const Deduplicator()(lists.expand((l) => l).toList());
    return SearchOutcome(merged, errors);
  }
}

class SearchOutcome {
  final List<TorrentCandidate> candidates;
  final List<String> errors;
  final bool noSources;
  const SearchOutcome(this.candidates, this.errors, {this.noSources = false});
}

class IndexerException implements Exception {
  final String message;
  const IndexerException(this.message);
  @override
  String toString() => message;
}

String describeError(Object error) {
  if (error is IndexerException) return error.message;
  if (error is TimeoutException) return tr('Источник не отвечает');
  return tr('Источник не отвечает');
}

/// What to search: external ids first — they spare transliterations and
/// alternative titles.
class IndexerQuery {
  final String? imdbId;
  final int? tmdbId;
  final String title;
  final String? originalTitle;
  final int? year;
  final int? season;
  final bool isSeries;
  final int? runtimeMinutes;
  final int? episodesInSeason;

  const IndexerQuery({
    this.imdbId,
    this.tmdbId,
    required this.title,
    this.originalTitle,
    this.year,
    this.season,
    this.isSeries = false,
    this.runtimeMinutes,
    this.episodesInSeason,
  });

  /// A popular title to check sources with.
  static const sample = IndexerQuery(imdbId: 'tt0816692', tmdbId: 157336, title: 'Интерстеллар', originalTitle: 'Interstellar', year: 2014);
}

abstract class Indexer {
  Future<List<TorrentCandidate>> search(IndexerQuery query);
  Future<void> ping();
}

final _http = http.Client();
const _parser = ReleaseParser();

Future<http.Response> _get(Uri url, {Duration timeout = const Duration(seconds: 20)}) async {
  final http.Response response;
  try {
    response = await _http.get(url).timeout(timeout);
  } on TimeoutException {
    throw IndexerException(tr('Источник не отвечает'));
  } catch (_) {
    throw IndexerException(tr('Источник не отвечает'));
  }
  if (response.statusCode == 401 || response.statusCode == 403) {
    throw IndexerException(tr('Источник не принял ключ доступа'));
  }
  return response;
}

Uri _join(String base, String path, [Map<String, String>? query]) {
  final root = base.endsWith('/') ? base : '$base/';
  return Uri.parse(root).resolve(path).replace(queryParameters: query);
}

// MARK: - JacRed

/// JacRed: search by id first (exact title), then by name — part of the
/// releases are linked to the id only.
class JacRedIndexer implements Indexer {
  final SourceConfig source;
  JacRedIndexer(this.source);

  Future<List<Map<String, dynamic>>> _fetch(String search, {bool exact = true}) async {
    final response = await _get(
      _join(source.address, 'api/v1.0/torrents', {
        'search': search,
        if (exact) 'exact': 'true',
        if (source.apiKey?.isNotEmpty ?? false) 'apikey': source.apiKey!,
      }),
      timeout: const Duration(seconds: 45),
    );
    if (response.statusCode != 200) throw IndexerException('${tr('Источник ответил ошибкой')} ${response.statusCode}');
    final body = jsonDecode(utf8.decode(response.bodyBytes));
    return body is List ? body.whereType<Map<String, dynamic>>().toList() : const [];
  }

  @override
  Future<List<TorrentCandidate>> search(IndexerQuery query) async {
    var found = <Map<String, dynamic>>[];
    for (final term in [?query.imdbId, if (query.tmdbId != null) 'tmdb${query.tmdbId}']) {
      found = await _fetch(term);
      if (found.isNotEmpty) break;
    }
    if (query.isSeries || found.length < 10) {
      final titles = {query.title, ?query.originalTitle}.where((t) => t.isNotEmpty);
      final byTitle = await Future.wait(titles.map((t) => _fetch(t).catchError((_) => <Map<String, dynamic>>[])));
      found = [
        ...found,
        ...byTitle.expand((l) => l).where((raw) => _plausible(raw, query)),
      ];
    }
    return found.map((raw) => _convert(raw, query)).whereType<TorrentCandidate>().toList();
  }

  static bool _plausible(Map<String, dynamic> raw, IndexerQuery query) {
    final year = query.year;
    if (year == null) return true;
    final released = (raw['relased'] as num?)?.toInt() ?? 0;
    if (query.isSeries) return released == 0 || released >= year - 1;
    if (released > 0) return (released - year).abs() <= 1;
    final title = raw['title'] as String? ?? '';
    return title.contains('$year') || title.contains('${year - 1}');
  }

  TorrentCandidate? _convert(Map<String, dynamic> raw, IndexerQuery query) {
    final magnet = raw['magnet'] as String?;
    final hash = InfoHash.fromMagnet(magnet);
    if (hash == null) return null;
    final title = raw['title'] as String? ?? '';
    final tracker = Tracker(raw['tracker'] as String? ?? source.name);
    final size = (raw['size'] as num?)?.toInt() ?? 0;
    final parsed = _parser.parse(title, tracker,
        hints: ParseHints(sizeBytes: size, runtimeMinutes: query.runtimeMinutes, episodeCount: _episodeCount(title, tracker, query)));
    // No season in the name: take the one the indexer worked out, or the
    // release disappears from an episode's list.
    final known = (raw['seasons'] as List?)?.whereType<int>().where((s) => s >= 1 && s <= 60).toList();
    if (query.isSeries && parsed.seasons.isEmpty && known != null && known.isNotEmpty) parsed.seasons = known..sort();
    return TorrentCandidate(
      infoHash: hash,
      title: title,
      tracker: tracker,
      magnet: magnet!,
      sizeBytes: size,
      seeders: math.max(0, (raw['sid'] as num?)?.toInt() ?? 0),
      leechers: math.max(0, (raw['pir'] as num?)?.toInt() ?? 0),
      publishedAt: _jacredDate(raw['createTime'] as String?),
      pageURL: raw['url'] as String?,
      parsed: parsed,
      sourceName: source.name,
    );
  }

  /// How many episodes share the size: a pack of five seasons divided by
  /// one season would give a fivefold bitrate.
  int? _episodeCount(String title, Tracker tracker, IndexerQuery query) {
    if (!query.isSeries) return 1;
    final perSeason = query.episodesInSeason;
    if (perSeason == null) return null;
    return perSeason * math.max(1, _parser.parse(title, tracker).seasons.length);
  }

  @override
  Future<void> ping() async {
    final found = await _fetch(IndexerQuery.sample.imdbId!);
    if (found.isEmpty) await _fetch(IndexerQuery.sample.originalTitle!);
  }
}

/// JacRed dates are UTC, with or without the Z.
DateTime? _jacredDate(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  return DateTime.tryParse(raw.endsWith('Z') ? raw : '${raw}Z');
}

// MARK: - Torznab

/// Jackett, Prowlarr and compatible: RSS with Torznab attributes.
class TorznabIndexer implements Indexer {
  final SourceConfig source;
  TorznabIndexer(this.source);

  Future<List<_TorznabItem>> _fetch(Map<String, String> params) async {
    final response = await _get(Uri.parse(source.address).replace(queryParameters: {
      ...params,
      'limit': '100',
      if (source.apiKey?.isNotEmpty ?? false) 'apikey': source.apiKey!,
    }));
    if (response.statusCode != 200) throw IndexerException('${tr('Источник ответил ошибкой')} ${response.statusCode}');
    return _parse(utf8.decode(response.bodyBytes, allowMalformed: true));
  }

  static List<_TorznabItem> _parse(String body) {
    final XmlDocument document;
    try {
      document = XmlDocument.parse(body);
    } catch (_) {
      throw IndexerException(tr('Источник вернул ответ в неизвестном формате'));
    }
    final error = document.findAllElements('error').firstOrNull;
    if (error != null) {
      final code = error.getAttribute('code');
      if (code == '100' || code == '101' || code == '102') throw IndexerException(tr('Источник не принял ключ доступа'));
      throw IndexerException(error.getAttribute('description') ?? tr('Источник вернул ответ в неизвестном формате'));
    }
    final items = <_TorznabItem>[];
    for (final element in document.findAllElements('item')) {
      final item = _TorznabItem(element.getElement('title')?.innerText.trim() ?? '');
      item.size = int.tryParse(element.getElement('size')?.innerText.trim() ?? '') ?? 0;
      void link(String? value) {
        if (value == null) return;
        if (value.toLowerCase().startsWith('magnet:')) {
          item.magnet = value;
        } else if (value.startsWith('http')) {
          item.download ??= value;
        }
      }

      link(element.getElement('link')?.innerText.trim());
      final guid = element.getElement('guid')?.innerText.trim();
      if (guid != null && guid.startsWith('magnet:')) link(guid);
      final enclosure = element.getElement('enclosure');
      link(enclosure?.getAttribute('url'));
      if (item.size == 0) item.size = int.tryParse(enclosure?.getAttribute('length') ?? '') ?? 0;
      for (final attr in element.childElements.where((e) => e.name.local == 'attr')) {
        final name = attr.getAttribute('name')?.toLowerCase();
        final value = attr.getAttribute('value') ?? '';
        switch (name) {
          case 'seeders':
            item.seeders = int.tryParse(value) ?? 0;
          case 'peers':
            item.peers = int.tryParse(value) ?? 0;
          case 'size':
            if (item.size == 0) item.size = int.tryParse(value) ?? 0;
          case 'infohash':
            item.infoHash = value;
          case 'magneturl':
            item.magnet = value;
        }
      }
      item.page = element.getElement('comments')?.innerText.trim();
      final date = element.getElement('pubDate')?.innerText.trim();
      if (date != null) item.published = _rfc822(date);
      item.indexer = element.getElement('jackettindexer')?.innerText.trim() ??
          element.getElement('prowlarrindexer')?.innerText.trim() ??
          element.getElement('indexer')?.innerText.trim();
      if (item.title.isNotEmpty) items.add(item);
    }
    return items;
  }

  Map<String, String> _params(IndexerQuery query, String title) => query.isSeries
      ? {'t': 'tvsearch', 'q': title, 'cat': '5000', if (query.season != null) 'season': '${query.season}'}
      : {'t': 'search', 'q': [title, if (query.year != null) '${query.year}'].join(' '), 'cat': '2000'};

  @override
  Future<List<TorrentCandidate>> search(IndexerQuery query) async {
    final titles = {query.originalTitle ?? query.title, query.title}.where((t) => t.isNotEmpty).toList();
    final results = await Future.wait(titles.map((t) => _fetch(_params(query, t)).then<Object>((v) => v, onError: (Object e) => e)));
    final items = results.whereType<List<_TorznabItem>>().expand((l) => l).toList();
    if (items.isEmpty) {
      final error = results.whereType<Object>().where((r) => r is! List).firstOrNull;
      if (error != null) throw error;
    }
    return items
        .where((item) => _matches(item.title, query, titles))
        .map((item) => _convert(item, query))
        .whereType<TorrentCandidate>()
        .toList();
  }

  static List<String> _words(String text) =>
      text.toLowerCase().replaceAll("'", '').replaceAll('’', '').split(RegExp(r'[^a-zа-яё0-9]+')).where((w) => w.isNotEmpty).toList();

  /// The release must contain one of the titles as a run of words; for a
  /// movie, a year in the name must be within one of the movie's year.
  static bool _matches(String release, IndexerQuery query, List<String> titles) {
    final words = _words(release);
    bool contains(List<String> wanted) {
      if (wanted.isEmpty || words.length < wanted.length) return false;
      for (var i = 0; i <= words.length - wanted.length; i++) {
        var all = true;
        for (var j = 0; j < wanted.length; j++) {
          if (words[i + j] != wanted[j]) {
            all = false;
            break;
          }
        }
        if (all) return true;
      }
      return false;
    }

    if (!titles.any((t) => contains(_words(t)))) return false;
    final year = query.year;
    if (query.isSeries || year == null) return true;
    final years = words.map(int.tryParse).whereType<int>().where((y) => y >= 1900 && y <= 2100);
    return years.isEmpty || years.any((y) => (y - year).abs() <= 1);
  }

  TorrentCandidate? _convert(_TorznabItem item, IndexerQuery query) {
    final hash = InfoHash.parse(item.infoHash) ?? InfoHash.fromMagnet(item.magnet);
    if (hash == null) return null;
    final tracker = Tracker(item.indexer ?? source.name);
    return TorrentCandidate(
      infoHash: hash,
      title: item.title,
      tracker: tracker,
      magnet: item.magnet ?? TorrentCandidate.magnetFor(hash, item.title),
      sizeBytes: item.size,
      seeders: math.max(0, item.seeders),
      leechers: math.max(0, item.peers - item.seeders),
      publishedAt: item.published,
      pageURL: item.page,
      parsed: _parser.parse(item.title, tracker,
          hints: ParseHints(sizeBytes: item.size, runtimeMinutes: query.runtimeMinutes, episodeCount: query.isSeries ? null : 1)),
      sourceName: source.name,
    );
  }

  @override
  Future<void> ping() async {
    await _fetch(_params(IndexerQuery.sample, IndexerQuery.sample.originalTitle!));
  }
}

DateTime? _rfc822(String text) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final m = RegExp(r'(\d{1,2}) (\w{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2})').firstMatch(text);
  if (m == null) return null;
  final month = months.indexOf(m.group(2)!) + 1;
  if (month == 0) return null;
  return DateTime.utc(int.parse(m.group(3)!), month, int.parse(m.group(1)!), int.parse(m.group(4)!), int.parse(m.group(5)!),
      int.parse(m.group(6)!));
}

class _TorznabItem {
  final String title;
  int size = 0;
  int seeders = 0;
  int peers = 0;
  String? infoHash;
  String? magnet;
  String? download;
  String? indexer;
  String? page;
  DateTime? published;
  _TorznabItem(this.title);
}

// MARK: - Stremio

/// A Stremio add-on: knows titles by their IMDb number.
class StremioIndexer implements Indexer {
  final SourceConfig source;
  StremioIndexer(this.source);

  Future<List<Map<String, dynamic>>> _fetch(String path) async {
    final response = await _get(_join(source.address, path));
    if (response.statusCode == 404) return const [];
    if (response.statusCode != 200) throw IndexerException('${tr('Источник ответил ошибкой')} ${response.statusCode}');
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      return ((body['streams'] as List?) ?? const []).whereType<Map<String, dynamic>>().toList();
    } catch (_) {
      throw IndexerException(tr('Источник вернул ответ в неизвестном формате'));
    }
  }

  @override
  Future<List<TorrentCandidate>> search(IndexerQuery query) async {
    final imdb = query.imdbId;
    if (imdb == null || !imdb.startsWith('tt')) return const [];
    if (!query.isSeries) {
      return (await _fetch('stream/movie/$imdb.json')).map((s) => _convert(s, query)).whereType<TorrentCandidate>().toList();
    }
    // For a series: the first episode's streams — season packs show up there.
    final season = query.season ?? 1;
    return (await _fetch('stream/series/$imdb:$season:1.json'))
        .map((s) => _convert(s, query, season: season))
        .whereType<TorrentCandidate>()
        .toList();
  }

  static bool _isDetails(String line) => line.contains('👤') || line.contains('💾') || line.contains('⚙️');

  static String? _after(String mark, String text) {
    final start = text.indexOf(mark);
    if (start < 0) return null;
    final rest = text.substring(start + mark.length).split('\n').first;
    final value = rest.split(RegExp(r'[\u{1F000}-\u{1FFFF}⚙]', unicode: true)).first.trim();
    return value.isEmpty ? null : value;
  }

  static int? _size(String text) {
    final value = _after('💾', text);
    if (value == null) return null;
    final parts = value.split(' ');
    final number = double.tryParse(parts.first.replaceAll(',', '.'));
    if (number == null) return null;
    final unit = parts.length > 1 ? parts[1].toUpperCase() : 'GB';
    return (number * (unit == 'TB' ? 1e12 : unit == 'MB' ? 1e6 : 1e9)).round();
  }

  TorrentCandidate? _convert(Map<String, dynamic> stream, IndexerQuery query, {int? season}) {
    final hash = InfoHash.parse(stream['infoHash'] as String?);
    if (hash == null) return null;
    final text = [stream['title'], stream['description']].whereType<String>().join('\n');
    final lines = text.split('\n').map((l) => l.trim());
    final hints = stream['behaviorHints'] as Map<String, dynamic>?;
    final release = lines.where((l) => l.isNotEmpty && !_isDetails(l)).firstOrNull ??
        hints?['filename'] as String? ??
        stream['name'] as String? ??
        hash.value;
    final size = _size(text) ?? (hints?['videoSize'] as num?)?.toInt() ?? 0;
    final tracker = Tracker(_after('⚙️', text) ?? source.name);
    final parsed = _parser.parse(release, tracker, hints: ParseHints(sizeBytes: size, runtimeMinutes: query.runtimeMinutes, episodeCount: 1));
    // Add-ons often put the quality into the stream name, not the title.
    if (parsed.resolutionConfidence != Confidence.explicit && stream['name'] is String) {
      final hint = _parser.parse(stream['name'] as String, tracker);
      if (hint.resolutionConfidence == Confidence.explicit) {
        parsed.resolution = hint.resolution;
        parsed.resolutionConfidence = Confidence.explicit;
      }
    }
    if (season != null && parsed.seasons.isEmpty) parsed.seasons = [season];
    final trackers = ((stream['sources'] as List?) ?? const [])
        .whereType<String>()
        .where((s) => s.startsWith('tracker:'))
        .map((s) => s.substring('tracker:'.length))
        .toList();
    return TorrentCandidate(
      infoHash: hash,
      title: release,
      tracker: tracker,
      magnet: TorrentCandidate.magnetFor(hash, release, trackers: trackers),
      sizeBytes: size,
      seeders: int.tryParse(_after('👤', text) ?? '') ?? 0,
      leechers: 0,
      parsed: parsed,
      sourceName: source.name,
    );
  }

  @override
  Future<void> ping() async => _fetch('stream/movie/${IndexerQuery.sample.imdbId}.json');
}

// MARK: - Detection

class ProbeResult {
  final SourceKind kind;
  final String name;
  final String address;
  final String? apiKey;
  const ProbeResult(this.kind, this.name, this.address, this.apiKey);
}

/// Figures out what answers at an address: Stremio add-on, JacRed or Torznab.
class SourceProbe {
  static bool isLocal(String host) {
    if (!host.contains('.') || host.endsWith('.local')) return true;
    final parts = host.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((p) => p == null)) return false;
    final a = parts[0]!, b = parts[1]!;
    return a == 10 || a == 127 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31);
  }

  /// Any way of pasting: no scheme, `stremio://`, spaces around.
  static Uri? normalize(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    if (text.toLowerCase().startsWith('stremio://')) text = text.substring('stremio://'.length);
    if (!text.contains('://')) {
      final host = text.split(RegExp('[/:]')).first;
      text = '${isLocal(host) ? 'http' : 'https'}://$text';
    }
    final uri = Uri.tryParse(text);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) return null;
    return uri;
  }

  static List<Uri> torznabEndpoints(Uri url) {
    final path = url.path;
    if (path.endsWith('/api')) return [url];
    if (path.contains('torznab')) return [_append(url, 'api'), url];
    return [
      _append(url, 'api'),
      if (path.isEmpty || path == '/') _append(url, 'api/v2.0/indexers/all/results/torznab/api'),
    ];
  }

  static Uri _append(Uri url, String path) {
    final base = url.path.endsWith('/') ? url.path : '${url.path}/';
    return url.replace(path: '$base$path', queryParameters: null);
  }

  static Future<(String, int)?> _fetch(Uri url) async {
    try {
      final response = await _http.get(url).timeout(const Duration(seconds: 12));
      return (utf8.decode(response.bodyBytes, allowMalformed: true), response.statusCode);
    } catch (_) {
      return null;
    }
  }

  static Future<ProbeResult> detect(String raw, String? key) async {
    final url = normalize(raw);
    if (url == null) throw IndexerException(tr('Некорректный адрес'));
    final embedded = url.queryParameters.entries.where((e) => e.key.toLowerCase() == 'apikey').firstOrNull?.value;
    final clean = url.replace(queryParameters: null, fragment: null);
    final cleanText = clean.toString().replaceAll(RegExp(r'\?$'), '');
    final apiKey = [key, embedded].whereType<String>().where((k) => k.isNotEmpty).firstOrNull;
    var reached = false;
    var unauthorized = false;

    // Stremio add-on: …/manifest.json.
    final manifest = clean.pathSegments.isNotEmpty && clean.pathSegments.last == 'manifest.json'
        ? clean
        : _append(clean, 'manifest.json');
    final manifestReply = await _fetch(manifest);
    if (manifestReply != null) {
      reached = true;
      final name = _stremioName(manifestReply.$1);
      if (manifestReply.$2 < 300 && name != null) {
        final address = manifest.toString().replaceAll(RegExp(r'manifest\.json$'), '');
        return ProbeResult(SourceKind.stremio, name, address, null);
      }
    }

    // JacRed before Torznab: it can answer like Jackett, but its own API is fuller.
    for (final path in ['api/v1.0/conf', 'version', 'lastupdatedb']) {
      final reply = await _fetch(Uri.parse(cleanText.endsWith('/') ? '$cleanText$path' : '$cleanText/$path'));
      if (reply == null) continue;
      reached = true;
      final text = reply.$1.length > 400 ? reply.$1.substring(0, 400) : reply.$1;
      final looksRight = path == 'api/v1.0/conf'
          ? text.contains('apikey')
          : !text.contains('<') && text.isNotEmpty && text.length < 80;
      if (reply.$2 < 300 && looksRight) {
        return ProbeResult(SourceKind.jacred, clean.host, cleanText, apiKey);
      }
    }

    // Torznab: `?t=caps` answers with XML capabilities.
    for (final endpoint in torznabEndpoints(clean)) {
      final reply = await _fetch(endpoint.replace(queryParameters: {'t': 'caps', 'apikey': ?apiKey}));
      if (reply == null) continue;
      reached = true;
      final text = reply.$1;
      if (text.contains('<caps')) {
        final title = RegExp(r'<server[^>]*title="([^"]+)"').firstMatch(text)?.group(1);
        return ProbeResult(SourceKind.torznab, title ?? clean.host, endpoint.toString(), apiKey);
      }
      if (text.contains('<error') && (text.contains('code="100"') || text.contains('code="101"'))) unauthorized = true;
      if (reply.$2 == 401 || reply.$2 == 403) unauthorized = true;
    }

    if (unauthorized) throw IndexerException(tr('Неверный ключ доступа'));
    throw IndexerException(reached
        ? tr('Формат не распознан. Поддерживаются JacRed, Torznab и дополнения Stremio')
        : tr('Адрес не отвечает'));
  }

  static String? _stremioName(String body) {
    try {
      final object = jsonDecode(body) as Map<String, dynamic>;
      final resources = object['resources'] as List? ?? const [];
      final streams = resources.any((r) => r == 'stream' || (r is Map && r['name'] == 'stream'));
      return streams ? object['name'] as String? ?? 'Stremio' : null;
    } catch (_) {
      return null;
    }
  }
}
