import 'device_web.dart' if (dart.library.io) 'device_io.dart' as impl;

/// This computer's name, as other devices see it: "Ноутбук Маши".
String get deviceName => impl.deviceName;
