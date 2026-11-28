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

  static const website = 'https://grained.space';
  static const repository = 'https://github.com/w3ltyyy/Grain';
}
