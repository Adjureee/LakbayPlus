import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `.env` is passed with `--dart-define-from-file`, so its values are compiled into
/// the app and can be extracted from it. Server credentials must live in the API.
const _serverOnlyKeys = [
  'CLOUDINARY_API_KEY',
  'CLOUDINARY_API_SECRET',
  'GROQ_API_KEY',
  'DATABASE_URL',
  'JWT_SECRET_KEY',
];

void main() {
  for (final path in ['.env', '.env.example']) {
    test('$path bundles no server-only secrets', () {
      final file = File(path);
      if (!file.existsSync()) return; // .env is local-only and gitignored.
      final keys = file
          .readAsLinesSync()
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty && !line.startsWith('#'))
          .map((line) => line.split('=').first.trim())
          .toSet();
      final leaked = [
        for (final key in keys)
          if (_serverOnlyKeys.contains(key) || key.endsWith('_SECRET')) key,
      ];
      expect(leaked, isEmpty, reason: '$path would ship these in the APK');
    });
  }

  test('.env is not an app asset, so the web build cannot serve it', () {
    final assets = File('pubspec.yaml')
        .readAsLinesSync()
        .map((line) => line.trim())
        .where((line) => line.startsWith('- '))
        .map((line) => line.substring(2).trim());
    expect(assets, isNot(contains('.env')));
  });
}
