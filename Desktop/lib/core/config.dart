/// Build-time settings, passed with `--dart-define` (see tool/run.sh).
///
/// The TMDB read token is never committed: locally it comes from
/// App/Config/Secrets.xcconfig, on CI from a repository secret.
class Config {
  static const tmdbToken = String.fromEnvironment('TMDB_TOKEN');

  /// Own TMDB proxy: forwards requests as is. Empty — no proxy route.
  static const catalogProxy = String.fromEnvironment(
    'GRAIN_CATALOG_PROXY',
    defaultValue: 'https://tmdb.grained.space',
  );

  /// Sync server (server/sync in this repository), the same as the Apple apps.
  static const syncUrl = String.fromEnvironment('GRAIN_SYNC_URL', defaultValue: 'https://sync.grained.space/sync/v1/');

  static const website = 'https://grained.space';
  static const repository = 'https://github.com/w3ltyyy/Grain';
}
