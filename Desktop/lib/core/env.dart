import 'env_web.dart' if (dart.library.io) 'env_io.dart' as impl;

/// An environment variable; always null in the browser.
String? env(String name) => impl.env(name);
