import 'dart:convert';

import 'package:web/web.dart' as web;

String? get dataDirectory => null;

Future<Map<String, dynamic>?> read(String name) async {
  try {
    final raw = web.window.localStorage.getItem('grain.$name');
    return raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}

Future<void> write(String name, Map<String, dynamic> value) async {
  web.window.localStorage.setItem('grain.$name', jsonEncode(value));
}
