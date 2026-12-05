// Words a traveler should never see: names of internal parts and settings. The app
// uses "picks", "places to stay" and similar instead.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const banned = [
    'Trip Builder',
    'Multi-Stop Route',
    'Rank Top 5',
    '(offline route)',
    'Optimize Route',
    'Stays from the Lakbay catalog',
    'Live Road Routing',
    'server-saved',
    'Could not confirm like',
    'Connect LAKBAY_API_BASE_URL',
    'is not configured for backend sign-in',
  ];

  test('screens and sheets do not show internal names', () {
    final hits = <String>[];
    for (final file in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trimLeft();
        if (line.startsWith('//')) continue; // code comments are for developers
        for (final phrase in banned) {
          if (line.contains(phrase)) hits.add('${file.path}:${i + 1}: $phrase');
        }
      }
    }
    expect(hits, isEmpty, reason: hits.join('\n'));
  });
}
