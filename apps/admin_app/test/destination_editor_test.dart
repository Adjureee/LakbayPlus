import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:lakbay_admin/screens/destination_editor.dart';
import 'package:lakbay_admin/services/api_service.dart';
import 'package:lakbay_admin/widgets/admin_widgets.dart';

const _destination = <String, dynamic>{
  'destination_id': 12,
  'name': 'Eden Nature Park',
  'description': 'Original traveler description',
  'district': 'Davao City',
  'location': 'Toril',
  'category': 'Nature',
  'lat': 7.01,
  'lng': 125.43,
  'activities': 'Hiking, guided walks',
  'estimated_cost': '1500.00',
  'entrance_fee': 'PHP 150 / person',
  'overnight_fee': 'PHP 2500 / night',
  'is_kid_friendly': true,
  'family_friendly': true,
  'is_active': true,
  'created_at': '2026-10-01T00:00:00Z',
};

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    adminHasUnsavedChanges.value = false;
    adminIsSaving.value = false;
  });

  testWidgets('saving a renamed destination only patches the changed field', (
    tester,
  ) async {
    final requests = <http.Request>[];
    Map<String, dynamic>? saved;
    final api = _api((request) async {
      requests.add(request);
      return http.Response(
        jsonEncode({..._destination, 'name': 'Eden Mountain Park'}),
        200,
      );
    });
    addTearDown(api.close);
    await _pumpEditor(tester, api, onSaved: (value) => saved = value);
    await _enter(tester, 'Destination name *', 'Eden Mountain Park');
    expect(adminHasUnsavedChanges.value, isTrue);

    await _tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Save destination'),
    );
    await tester.pumpAndSettle();

    expect(requests, hasLength(1));
    expect(requests.single.method, 'PATCH');
    expect(requests.single.url.path, '/api/v1/destinations/12');
    expect(jsonDecode(requests.single.body), {'name': 'Eden Mountain Park'});
    expect(saved?['activities'], _destination['activities']);
    expect(saved?['entrance_fee'], _destination['entrance_fee']);
    expect(saved?['family_friendly'], isTrue);
    expect(adminHasUnsavedChanges.value, isFalse);
    expect(adminIsSaving.value, isFalse);
    expect(find.text('Saved destination'), findsOneWidget);
  });

  testWidgets(
    'invalid coordinates and excessive decimal precision prevent requests',
    (tester) async {
      var requests = 0;
      final api = _api((request) async {
        requests++;
        return http.Response(jsonEncode(_destination), 200);
      });
      addTearDown(api.close);
      await _pumpEditor(tester, api);
      await _enter(tester, 'Latitude *', '91');
      await _tapVisible(
        tester,
        find.widgetWithText(FilledButton, 'Save destination'),
      );
      await tester.pumpAndSettle();

      expect(requests, 0);
      expect(find.text('Use a value between -90.0 and 90.0.'), findsOneWidget);
      expect(find.byType(DestinationEditor), findsOneWidget);
      expect(adminIsSaving.value, isFalse);

      await _enter(tester, 'Latitude *', '7.02');
      await _enter(tester, 'Estimated cost (PHP)', '1500.001');
      await _tapVisible(
        tester,
        find.widgetWithText(FilledButton, 'Save destination'),
      );
      await tester.pumpAndSettle();

      expect(requests, 0);
      expect(
        find.text('Enter 0 to 99,999,999.99 with at most two decimal places.'),
        findsOneWidget,
      );
      final field = tester.widget<TextFormField>(
        find.widgetWithText(TextFormField, 'Estimated cost (PHP)'),
      );
      expect(field.controller!.text, '1500.001');
      expect(adminHasUnsavedChanges.value, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('blank cost clears an existing estimate', (tester) async {
    final requests = <http.Request>[];
    final api = _api((request) async {
      requests.add(request);
      return http.Response(
        jsonEncode({..._destination, 'estimated_cost': null}),
        200,
      );
    });
    addTearDown(api.close);
    await _pumpEditor(tester, api);
    await _enter(tester, 'Estimated cost (PHP)', '');
    await _tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Save destination'),
    );
    await tester.pumpAndSettle();

    expect(requests, hasLength(1));
    expect(jsonDecode(requests.single.body), {'estimated_cost': null});
  });

  testWidgets('zero cost is sent as a known zero', (tester) async {
    final requests = <http.Request>[];
    final api = _api((request) async {
      requests.add(request);
      return http.Response(
        jsonEncode({..._destination, 'estimated_cost': '0.00'}),
        200,
      );
    });
    addTearDown(api.close);
    await _pumpEditor(tester, api);
    await _enter(tester, 'Estimated cost (PHP)', '0');
    await _tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Save destination'),
    );
    await tester.pumpAndSettle();

    expect(requests, hasLength(1));
    expect(jsonDecode(requests.single.body), {'estimated_cost': '0'});
  });

  testWidgets('new destination leaves unknown cost as null', (tester) async {
    final requests = <http.Request>[];
    final api = _api((request) async {
      requests.add(request);
      return http.Response(
        jsonEncode({..._destination, 'estimated_cost': null}),
        201,
      );
    });
    addTearDown(api.close);
    await _pumpEditor(tester, api, destination: null);
    await _enter(tester, 'Destination name *', 'New Park');
    await _enter(tester, 'Latitude *', '7.01');
    await _enter(tester, 'Longitude *', '125.43');
    await _tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Save destination'),
    );
    await tester.pumpAndSettle();

    expect(requests, hasLength(1));
    expect(requests.single.method, 'POST');
    expect((jsonDecode(requests.single.body) as Map)['estimated_cost'], isNull);
  });

  testWidgets('dirty Cancel keeps entered values until discard is confirmed', (
    tester,
  ) async {
    var cancelled = 0;
    var requests = 0;
    final api = _api((request) async {
      requests++;
      return http.Response(jsonEncode(_destination), 200);
    });
    addTearDown(api.close);
    await _pumpEditor(tester, api, onCancel: () => cancelled++);
    await _enter(tester, 'Destination name *', 'A changed destination');

    await _tapVisible(tester, find.widgetWithText(OutlinedButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();

    expect(cancelled, 0);
    expect(adminHasUnsavedChanges.value, isTrue);
    final name = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, 'Destination name *'),
    );
    expect(name.controller!.text, 'A changed destination');

    await _tapVisible(tester, find.widgetWithText(OutlinedButton, 'Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard changes'));
    await tester.pumpAndSettle();

    expect(cancelled, 1);
    expect(requests, 0);
    expect(find.byType(DestinationEditor), findsNothing);
    expect(find.text('Returned to destination'), findsOneWidget);
    expect(adminHasUnsavedChanges.value, isFalse);
  });

  testWidgets('pending save blocks navigation until its response completes', (
    tester,
  ) async {
    final response = Completer<http.Response>();
    var requests = 0;
    final api = _api((request) {
      requests++;
      return response.future;
    });
    addTearDown(api.close);
    await _pumpEditor(tester, api);
    await _enter(tester, 'Destination name *', 'Saving a changed destination');
    await _tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Save destination'),
    );
    await tester.pump();

    expect(requests, 1);
    expect(adminIsSaving.value, isTrue);
    final allowed = await confirmAdminNavigation(
      tester.element(find.byType(DestinationEditor)),
    );
    await tester.pump();
    expect(allowed, isFalse);
    expect(
      find.text('Please wait for the current change to finish.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Cancel'))
          .onPressed,
      isNull,
    );
    expect(adminHasUnsavedChanges.value, isTrue);

    response.complete(
      http.Response(
        jsonEncode({..._destination, 'name': 'Saving a changed destination'}),
        200,
      ),
    );
    await tester.pumpAndSettle();
    expect(adminIsSaving.value, isFalse);
    expect(adminHasUnsavedChanges.value, isFalse);
    expect(
      await confirmAdminNavigation(tester.element(find.byType(Scaffold))),
      isTrue,
    );
    expect(find.text('Saved destination'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'saving a sourced route endpoint sends it with a confirmation time',
    (tester) async {
      final requests = <http.Request>[];
      final api = _api((request) async {
        requests.add(request);
        return http.Response(jsonEncode(_destination), 200);
      });
      addTearDown(api.close);
      await _pumpEditor(tester, api);
      await _enter(tester, 'Endpoint latitude', '7.0304604');
      await _enter(tester, 'Endpoint longitude', '125.3979848');
      await _enter(
        tester,
        'Source link',
        'https://www.openstreetmap.org/node/538858577',
      );
      expect(find.textContaining('from the pin'), findsOneWidget);
      await _tapVisible(
        tester,
        find.widgetWithText(SwitchListTile, 'Route-ready'),
      );
      await _tapVisible(
        tester,
        find.widgetWithText(FilledButton, 'Save destination'),
      );
      await tester.pumpAndSettle();

      expect(requests, hasLength(1));
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['arrival_lat'], 7.0304604);
      expect(body['arrival_lng'], 125.3979848);
      expect(
        body['arrival_source_url'],
        'https://www.openstreetmap.org/node/538858577',
      );
      expect(body['route_ready'], isTrue);
      expect(
        DateTime.tryParse(body['arrival_verified_at'] as String),
        isNotNull,
      );
      expect(body.containsKey('name'), isFalse);
    },
  );

  testWidgets('route-ready without a source link is blocked', (tester) async {
    var requests = 0;
    final api = _api((request) async {
      requests++;
      return http.Response(jsonEncode(_destination), 200);
    });
    addTearDown(api.close);
    await _pumpEditor(tester, api);
    await _enter(tester, 'Endpoint latitude', '7.03');
    await _enter(tester, 'Endpoint longitude', '125.39');
    await _tapVisible(
      tester,
      find.widgetWithText(SwitchListTile, 'Route-ready'),
    );
    await _tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Save destination'),
    );
    await tester.pumpAndSettle();

    expect(requests, 0);
    expect(find.text('Route-ready needs a source link.'), findsOneWidget);
  });

  testWidgets('clearing an existing endpoint removes it and route-ready', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final api = _api((request) async {
      requests.add(request);
      return http.Response(jsonEncode(_destination), 200);
    });
    addTearDown(api.close);
    await _pumpEditor(
      tester,
      api,
      destination: {
        ..._destination,
        'arrival_lat': 7.0,
        'arrival_lng': 125.43,
        'arrival_source_url': 'https://example.org/gate',
        'arrival_verified_at': '2026-11-16T00:10:20Z',
        'route_ready': true,
      },
    );
    expect(find.textContaining('Last confirmed'), findsOneWidget);
    await _tapVisible(
      tester,
      find.widgetWithText(TextButton, 'Clear endpoint'),
    );
    await _tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Save destination'),
    );
    await tester.pumpAndSettle();

    expect(jsonDecode(requests.single.body), {
      'arrival_lat': null,
      'arrival_lng': null,
      'arrival_source_url': null,
      'arrival_verified_at': null,
      'route_ready': false,
    });
  });

  testWidgets('endpoint far from the pin shows a warning', (tester) async {
    final api = _api((request) async => http.Response('{}', 200));
    addTearDown(api.close);
    await _pumpEditor(tester, api);
    await _enter(tester, 'Endpoint latitude', '7.10');
    await _enter(tester, 'Endpoint longitude', '125.43');
    await tester.pump();
    expect(find.textContaining('clear it if the pin moved'), findsOneWidget);
  });

  testWidgets('editor patches island_group and custom access trail', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final api = _api((request) async {
      requests.add(request);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(jsonEncode({..._destination, ...body}), 200);
    });
    addTearDown(api.close);

    await _pumpEditor(tester, api);

    final islandDropdown = find.byKey(const ValueKey('island-'));
    await _tapVisible(tester, islandDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Samal Island (via sea link)').last);
    await tester.pumpAndSettle();

    await _tapVisible(
      tester,
      find.widgetWithText(OutlinedButton, 'Draw access trail on map'),
    );
    await tester.pumpAndSettle();

    final trailMap = tester.getRect(find.byType(FlutterMap).first);
    await tester.tapAt(trailMap.center - const Offset(30, 0));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tapAt(trailMap.center + const Offset(30, 15));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Use trail'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Custom access trail: 2 waypoints'), findsOneWidget);

    await _tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Save destination'),
    );
    await tester.pumpAndSettle();

    expect(requests, hasLength(1));
    final patch = jsonDecode(requests.single.body) as Map<String, dynamic>;
    expect(patch['island_group'], 'samal');
    expect(patch['access_trail_polyline'], isA<String>());
    expect((patch['access_trail_polyline'] as String).isNotEmpty, isTrue);
  });

  testWidgets(
    'a flag can be set to yes, no or not checked and only changes are sent',
    (tester) async {
      final requests = <http.Request>[];
      final api = _api((request) async {
        requests.add(request);
        return http.Response(jsonEncode(_destination), 200);
      });
      addTearDown(api.close);
      await _pumpEditor(tester, api);

      // The record has is_kid_friendly true and the wheelchair flag unset.
      SegmentedButton<String> segment(String key) =>
          tester.widget<SegmentedButton<String>>(
            find.byKey(ValueKey('suitability-$key')),
          );
      expect(segment('is_kid_friendly').selected, {'yes'});
      expect(segment('is_wheelchair_accessible').selected, {'unknown'});

      Future<void> choose(String key, String label) async {
        final button = find.descendant(
          of: find.byKey(ValueKey('suitability-$key')),
          matching: find.text(label),
        );
        await _tapVisible(tester, button);
        await tester.pumpAndSettle();
      }

      await choose('is_wheelchair_accessible', 'No');
      await choose('is_kid_friendly', 'Not checked');
      await _tapVisible(
        tester,
        find.widgetWithText(FilledButton, 'Save destination'),
      );
      await tester.pumpAndSettle();

      expect(requests.single.method, 'PATCH');
      expect(jsonDecode(requests.single.body), {
        'is_wheelchair_accessible': false,
        'is_kid_friendly': null,
      });
    },
  );

  testWidgets('status, booking and visit length save only when changed', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final api = _api((request) async {
      requests.add(request);
      return http.Response(jsonEncode(_destination), 200);
    });
    addTearDown(api.close);
    await _pumpEditor(tester, api);

    await _enter(tester, 'Typical visit, shortest (minutes)', '60');
    await _enter(tester, 'Typical visit, longest (minutes)', '120');
    await _enter(tester, 'How to book', 'Call two days ahead');
    await _tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Save destination'),
    );
    await tester.pumpAndSettle();

    expect(jsonDecode(requests.single.body), {
      'typical_visit_min_minutes': 60,
      'typical_visit_max_minutes': 120,
      'booking_note': 'Call two days ahead',
    });
  });

  testWidgets('a visit length that is not whole minutes blocks the save', (
    tester,
  ) async {
    var requests = 0;
    final api = _api((request) async {
      requests++;
      return http.Response(jsonEncode(_destination), 200);
    });
    addTearDown(api.close);
    await _pumpEditor(tester, api);

    await _enter(tester, 'Typical visit, shortest (minutes)', 'an hour');
    await _tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Save destination'),
    );
    await tester.pumpAndSettle();

    expect(requests, 0);
    expect(
      find.text('Enter whole minutes from 1 to 1440, or leave empty.'),
      findsOneWidget,
    );
  });

  testWidgets('attribution fields diff-patch and invalid source URL is blocked', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final api = _api((request) async {
      requests.add(request);
      return http.Response(jsonEncode(_destination), 200);
    });
    addTearDown(api.close);
    await _pumpEditor(tester, api);

    await _enter(tester, 'Attribution source URL', 'ftp://invalid.test/x.jpg');
    await _tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Save destination'),
    );
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    expect(find.text('Enter a complete http:// or https:// image URL.'), findsOneWidget);

    await _enter(tester, 'Photo / media credit', 'City Tourism Office');
    await _enter(tester, 'License', 'CC-BY-4.0');
    await _enter(tester, 'Attribution source URL', 'https://davaocity.gov.ph/photo.jpg');
    await _tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Save destination'),
    );
    await tester.pumpAndSettle();

    expect(requests, hasLength(1));
    expect(jsonDecode(requests.single.body), {
      'image_credit': 'City Tourism Office',
      'image_license': 'CC-BY-4.0',
      'image_source_url': 'https://davaocity.gov.ph/photo.jpg',
    });
  });

  testWidgets('Remove clip patches media fields to null', (tester) async {
    final requests = <http.Request>[];
    final api = _api((request) async {
      requests.add(request);
      return http.Response(jsonEncode(_destination), 200);
    });
    addTearDown(api.close);
    await _pumpEditor(
      tester,
      api,
      destination: {
        ..._destination,
        'media_url': 'https://res.cloudinary.com/demo/video/upload/v1/clip.mp4',
        'media_type': 'video',
        'media_public_id': 'lakbay/destinations/12/clip',
        'media_duration_seconds': 8.0,
      },
    );

    expect(find.text('Video (8.0s)'), findsOneWidget);
    await _tapVisible(tester, find.widgetWithText(TextButton, 'Remove clip'));
    await tester.pumpAndSettle();
    expect(adminHasUnsavedChanges.value, isTrue);

    await _tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Save destination'),
    );
    await tester.pumpAndSettle();

    expect(requests, hasLength(1));
    expect(jsonDecode(requests.single.body), {
      'media_url': null,
      'media_type': null,
      'media_public_id': null,
      'media_duration_seconds': null,
    });
  });

  testWidgets(
    'completeness indicator and canonical preset chips update and save exact slugs',
    (tester) async {
      final requests = <http.Request>[];
      final api = _api((request) async {
        requests.add(request);
        return http.Response(jsonEncode(_destination), 200);
      });
      addTearDown(api.close);
      await _pumpEditor(tester, api);

      // _destination has activities and entrance_fee filled -> 2/10 initially.
      expect(
        find.text('Planning completeness: 2/10 filled (leave unverified facts blank)'),
        findsOneWidget,
      );
      expect(find.textContaining('Difficulty level'), findsWidgets);

      for (final key in const [
        'preset-transport_accessibility-moderate',
        'preset-difficulty_level-easy',
        'preset-crowd_level-moderate',
        'preset-stay_duration_type-half_day',
        'preset-budget_class-budget',
      ]) {
        await _tapVisible(tester, find.byKey(ValueKey(key)));
        await tester.pump();
      }

      expect(
        find.text('Planning completeness: 7/10 filled (leave unverified facts blank)'),
        findsOneWidget,
      );

      await _tapVisible(
        tester,
        find.widgetWithText(FilledButton, 'Save destination'),
      );
      await tester.pumpAndSettle();

      expect(requests, hasLength(1));
      expect(jsonDecode(requests.single.body), {
        'transport_accessibility': 'moderate',
        'difficulty_level': 'easy',
        'crowd_level': 'moderate',
        'stay_duration_type': 'half_day',
        'budget_class': 'budget',
      });
    },
  );
}

ApiService _api(Future<http.Response> Function(http.Request) handler) =>
    ApiService(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/destinations/facets')) {
          return http.Response(
            jsonEncode({'total_places': 0, 'groups': [], 'categories': []}),
            200,
          );
        }
        // The commute section loads on its own; it is tested separately and
        // is not one of the requests these tests count.
        if (request.method == 'GET' && request.url.path.endsWith('/commute')) {
          return http.Response(
            jsonEncode({'destination_id': 12, 'routes': []}),
            200,
          );
        }
        if (request.method == 'GET' &&
            request.url.path.endsWith('/activities')) {
          return http.Response(
            jsonEncode({'destination_id': 12, 'activities': []}),
            200,
          );
        }
        if (request.method == 'GET' && request.url.path.endsWith('/prices')) {
          return http.Response(
            jsonEncode({'destination_id': 12, 'prices': []}),
            200,
          );
        }
        // Likewise the opening-hours section (tested in hours_section_test.dart).
        if (request.method == 'GET' && request.url.path.endsWith('/hours')) {
          return http.Response(
            jsonEncode({
              'destination_id': 12,
              'weekly': [],
              'exceptions': [],
            }),
            200,
          );
        }
        return handler(request);
      }),
      tokenProvider: () async => 'test-access',
      apiBaseUrl: 'http://lakbay.test/api/v1',
    );

Future<void> _pumpEditor(
  WidgetTester tester,
  ApiService api, {
  Map<String, dynamic>? destination = _destination,
  ValueChanged<Map<String, dynamic>>? onSaved,
  VoidCallback? onCancel,
}) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  var open = true;
  var result = '';
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true),
      home: StatefulBuilder(
        builder: (context, setState) => Scaffold(
          body: open
              ? DestinationEditor(
                  api: api,
                  destination: destination,
                  onSaved: (record) {
                    onSaved?.call(record);
                    setState(() {
                      open = false;
                      result = 'Saved destination';
                    });
                  },
                  onCancel: () {
                    onCancel?.call();
                    setState(() {
                      open = false;
                      result = 'Returned to destination';
                    });
                  },
                )
              : Text(result),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String label, String value) async {
  final field = find.widgetWithText(TextFormField, label);
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pump();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
}
