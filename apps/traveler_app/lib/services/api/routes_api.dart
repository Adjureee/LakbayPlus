part of '../lakbay_api_catalog_service.dart';

Map<String, dynamic> _routeOrigin(GeoPoint origin) => {
        'label': (origin.label ?? '').trim().isEmpty
            ? 'My location'
            : origin.label!.trim(),
        'lat': origin.lat,
        'lng': origin.lng,
      };

  /// Plans an adaptive multi-day itinerary via `/routes/plan` or `/routes/plan/guest`.

const Duration _routeRequestTimeout = Duration(seconds: 30);

RouteFetchAttempt _failedAttemptFromResponse(http.Response res) {
    final decoded = _tryDecodeJson(res.body);
    var code = _extractErrorCode(decoded);
    if (code == null || code.isEmpty) {
      if (res.statusCode == 422) {
        code = 'validation_error';
      } else if (res.statusCode == 404) {
        code = 'destination_not_found';
      } else if (res.statusCode >= 500) {
        code = 'server_error';
      } else {
        code = 'request_failed';
      }
    }
    final missingIds = <int>[];
    if (decoded is Map) {
      final err = decoded['error'];
      final details = err is Map ? err['details'] : decoded['details'];
      if (details is Map && details['destination_ids'] is List) {
        for (final item in details['destination_ids'] as List) {
          if (item is num) missingIds.add(item.toInt());
        }
      }
    }
    return RouteFetchAttempt(
      errorCode: code,
      statusCode: res.statusCode,
      errorMessage: _extractErrorMessage(decoded, res.statusCode),
      missingDestinationIds: missingIds,
    );
  }

RouteFetchAttempt _failedAttemptFromException(Object error) {
    if (error is TimeoutException) {
      return const RouteFetchAttempt(
        errorCode: 'timeout',
        errorMessage: 'Route lookup timed out.',
      );
    }
    final msg = error.toString();
    final lower = msg.toLowerCase();
    if (error is http.ClientException ||
        lower.contains('socketexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('network is unreachable') ||
        lower.contains('connection refused')) {
      return const RouteFetchAttempt(
        errorCode: 'offline',
        errorMessage: 'You appear to be offline.',
      );
    }
    return RouteFetchAttempt(
      errorCode: 'request_failed',
      errorMessage: msg,
    );
  }

String _normalizeCongestionLevel(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    return switch (clean) {
      'light' || 'low' || 'none' => 'low',
      'moderate' => 'moderate',
      'heavy' => 'heavy',
      'severe' => 'severe',
      _ => 'unknown',
    };
  }

RouteTrafficInfo _parseTrafficInfo(
    Map<String, dynamic> decoded, {
    required bool requestedLiveTraffic,
  }) {
    final trafficInfoMap = decoded['traffic_info'] is Map<String, dynamic>
        ? decoded['traffic_info'] as Map<String, dynamic>
        : null;
    final trafficMap = decoded['traffic'] is Map<String, dynamic>
        ? decoded['traffic'] as Map<String, dynamic>
        : null;

    const validStatuses = {
      'live',
      'limited_coverage',
      'unavailable_no_provider',
      'disabled',
    };

    final rawStatus =
        (trafficInfoMap?['status'] ?? trafficMap?['status'])?.toString();
    final routeProvider = (decoded['route_provider'] ?? '').toString();
    final String status;
    if (rawStatus != null && validStatuses.contains(rawStatus)) {
      status = rawStatus;
    } else if (!requestedLiveTraffic) {
      status = 'disabled';
    } else if (trafficMap != null || routeProvider == 'google_routes') {
      status = 'live';
    } else if (routeProvider.startsWith('mapbox')) {
      status = 'limited_coverage';
    } else {
      status = 'unavailable_no_provider';
    }

    final provider = (trafficInfoMap?['provider'] ??
            trafficMap?['provider'] ??
            (status == 'live' || status == 'limited_coverage'
                ? (routeProvider.isEmpty ? null : routeProvider)
                : null))
        ?.toString();

    final rawDelaySec =
        trafficInfoMap?['delay_seconds'] ?? trafficMap?['delay_seconds'];
    final rawDelayMin = trafficMap?['delay_minutes'];
    final int? delaySeconds = rawDelaySec is num
        ? rawDelaySec.toInt()
        : (rawDelayMin is num ? rawDelayMin.toInt() * 60 : null);

    final rawCongestion = (trafficInfoMap?['congestion_segments'] ??
        trafficMap?['congestion_segments']) as List<dynamic>?;
    final congestion = <String>[];
    if (rawCongestion != null) {
      for (final item in rawCongestion) {
        if (item is Map) {
          congestion.add(_normalizeCongestionLevel(item['level']?.toString()));
        } else if (item != null) {
          congestion.add(_normalizeCongestionLevel(item.toString()));
        }
      }
    }
    if (congestion.isEmpty && decoded['legs'] is List) {
      for (final leg in (decoded['legs'] as List).whereType<Map>()) {
        final lvl = leg['traffic_level']?.toString();
        if (lvl != null && lvl.isNotEmpty) {
          congestion.add(_normalizeCongestionLevel(lvl));
        }
      }
    }

    final advisory =
        (trafficInfoMap?['advisory'] ?? trafficMap?['advisory'])?.toString();

    return RouteTrafficInfo(
      status: status,
      provider: provider,
      delaySeconds: delaySeconds,
      congestionSegments: congestion,
      advisory: advisory,
    );
  }

RoadRouteResult _parseRouteResult(
    Map<String, dynamic> decoded, {
    bool requestedLiveTraffic = false,
  }) {
    final encodedPolyline = decoded['polyline']?.toString() ?? '';
    final stops = (decoded['stops'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final detailSegments = _parseDetailSegments(decoded['segments']);
    final segments = [
      for (final seg in detailSegments)
        if (seg.toGeometry() != null) seg.toGeometry()!,
    ];

    // Only provider road geometry counts as a route. Estimated Haversine / stored
    // corridor fallbacks have no street polyline; however public_transport returns
    // real street geometry while keeping top-level is_estimated=true for schedule times.
    final provider = (decoded['route_provider'] ?? 'osrm').toString();
    final isRealRouter =
        provider != 'haversine' &&
        provider != 'none' &&
        provider != 'stored_transportation_estimate';
    final hasRoutedSegment = segments.any((seg) => !seg.isEstimated);
    final hasEstimatedSegment = segments.any((seg) => seg.isEstimated);
    var decodedPts =
        encodedPolyline.isNotEmpty &&
                !hasEstimatedSegment &&
                (decoded['is_estimated'] != true ||
                    hasRoutedSegment ||
                    isRealRouter)
            ? LakbayApiCatalogService.decodePolyline5(encodedPolyline)
            : const <GeoPoint>[];
    if (decodedPts.isEmpty &&
        hasRoutedSegment) {
      decodedPts = [
        for (final seg in segments)
          if (!seg.isEstimated) ...seg.points,
      ];
    }

    final trafficInfo = _parseTrafficInfo(
      decoded,
      requestedLiveTraffic: requestedLiveTraffic,
    );

    return RoadRouteResult(
      routeProvider: (decoded['route_provider'] ?? 'osrm').toString(),
      isEstimated: decoded['is_estimated'] == true,
      totalDistanceKm: _toDouble(decoded['total_distance_km']) ?? 0,
      totalDurationMinutes:
          (decoded['total_duration_minutes'] as num?)?.toInt() ?? 0,
      geometryPoints: decodedPts,
      warnings: (decoded['warnings'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      orderedDestinationIds: stops
          .map((s) => (s['destination_id'] as num?)?.toInt())
          .whereType<int>()
          .toList(),
      segments: segments,
      seaCrossings: _parseSeaCrossings(decoded['sea_crossings']),
      traffic: trafficInfo,
      detailSegments: detailSegments,
      legs: _parseRouteLegs(decoded['legs']),
      skippedDestinationIds:
          (decoded['skipped_destination_ids'] as List<dynamic>? ?? const [])
              .whereType<num>()
              .map((n) => n.toInt())
              .toList(),
    );
  }

List<RoadRouteLeg> _parseRouteLegs(Object? raw) {
    if (raw is! List) return const [];
    final out = <RoadRouteLeg>[];
    for (final item in raw.whereType<Map>()) {
      final duration = (item['duration_minutes'] as num?)?.round() ?? 0;
      final distance = _toDouble(item['distance_km']) ?? 0.0;
      out.add(
        RoadRouteLeg(
          fromDestinationId: (item['from_destination_id'] as num?)?.toInt(),
          toDestinationId: (item['to_destination_id'] as num?)?.toInt(),
          fromName: item['from_name']?.toString() ?? '',
          toName: item['to_name']?.toString() ?? '',
          distanceKm: distance,
          durationMinutes: duration,
          isEstimated: item['is_estimated'] == true,
        ),
      );
    }
    return out;
  }

List<RoadRouteSegment> _parseDetailSegments(Object? raw) {
    if (raw is! List) return const [];
    final out = <RoadRouteSegment>[];
    for (final item in raw.whereType<Map<String, dynamic>>()) {
      final encoded = item['polyline']?.toString() ?? '';
      var points = encoded.isNotEmpty
          ? LakbayApiCatalogService.decodePolyline5(encoded)
          : const <GeoPoint>[];
      if (points.length < 2) {
        final fromLat = _toDouble(item['from_lat']);
        final fromLng = _toDouble(item['from_lng']);
        final toLat = _toDouble(item['to_lat']);
        final toLng = _toDouble(item['to_lng']);
        if (fromLat != null && fromLng != null && toLat != null && toLng != null) {
          points = [
            GeoPoint(lat: fromLat, lng: fromLng),
            GeoPoint(lat: toLat, lng: toLng),
          ];
        }
      }
      if (points.length < 2) continue;
      final rawMode = (item['mode'] ?? 'road').toString().trim().toLowerCase();
      final mode = rawMode == 'sea' ? 'sea_link' : rawMode;
      final estimated = item['estimated'] == true || item['is_estimated'] == true;
      final rawCong = (item['congestion_segments'] ?? item['congestion']) as List?;
      final segCongestion = rawCong == null
          ? const <String>[]
          : [
              for (final c in rawCong)
                _normalizeCongestionLevel(
                  c is Map ? c['level']?.toString() : c?.toString(),
                ),
            ];
      out.add(
        RoadRouteSegment(
          estimated: estimated,
          mode: mode,
          warning: item['warning']?.toString(),
          reason: item['reason']?.toString(),
          points: points,
          fromName: item['from_name']?.toString() ?? '',
          toName: item['to_name']?.toString() ?? '',
          congestionSegments: segCongestion,
        ),
      );
    }
    return out;
  }

List<SeaCrossingInfo> _parseSeaCrossings(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map((item) => SeaCrossingInfo(
              vesselType: item['vessel_type']?.toString() ?? '',
              boardPort: item['board_port']?.toString() ?? 'Pier',
              landPort: item['land_port']?.toString() ?? 'Pier',
              boardLat: _toDouble(item['board_lat']) ?? 0,
              boardLng: _toDouble(item['board_lng']) ?? 0,
              landLat: _toDouble(item['land_lat']) ?? 0,
              landLng: _toDouble(item['land_lng']) ?? 0,
              crossingMinutes: (item['crossing_minutes'] as num?)?.toInt() ?? 0,
              typicalWaitMinutes:
                  (item['typical_wait_minutes'] as num?)?.toInt() ?? 0,
              allowsPrivateVehicle: item['allows_private_vehicle'] == true,
              scheduleText: item['schedule_text']?.toString(),
              farePassenger: _toDouble(item['fare_passenger']),
              fareVehicle: _toDouble(item['fare_vehicle']),
              verified: item['verified'] == true,
            ))
        .toList();
  }

mixin _RoutesApiMixin on _LakbayApiBase {
  Future<RoadRouteResult?> previewRoute(
    String accessToken, {
    required List<int> destinationIds,
    String travelMode = 'driving',
    GeoPoint? origin,
    bool useLiveTraffic = false,
  }) async {
    final attempt = await previewRouteWithDiagnostics(
      accessToken,
      destinationIds: destinationIds,
      travelMode: travelMode,
      origin: origin,
      useLiveTraffic: useLiveTraffic,
    );
    return attempt.route;
  }

  Future<RouteFetchAttempt> previewRouteWithDiagnostics(
    String accessToken, {
    required List<int> destinationIds,
    String travelMode = 'driving',
    GeoPoint? origin,
    bool useLiveTraffic = false,
  }) {
    final deduped = LakbayApiCatalogService.dedupConsecutiveIds(destinationIds);
    return _fetchRouteWithDiagnostics(
      path: '/routes/preview',
      accessToken: accessToken,
      requestedLiveTraffic: useLiveTraffic,
      body: {
        'destination_ids': deduped,
        'travel_mode': travelMode,
        'use_live_traffic': useLiveTraffic,
        if (origin != null) 'origin': _routeOrigin(origin),
      },
    );
  }

  Future<RoadRouteResult?> optimizeRoute(
    String accessToken, {
    required List<int> destinationIds,
    String travelMode = 'driving',
    GeoPoint? origin,
    bool useLiveTraffic = false,
  }) async {
    final attempt = await optimizeRouteWithDiagnostics(
      accessToken,
      destinationIds: destinationIds,
      travelMode: travelMode,
      origin: origin,
      useLiveTraffic: useLiveTraffic,
    );
    return attempt.route;
  }

  Future<RouteFetchAttempt> optimizeRouteWithDiagnostics(
    String accessToken, {
    required List<int> destinationIds,
    String travelMode = 'driving',
    GeoPoint? origin,
    bool useLiveTraffic = false,
  }) {
    final deduped = LakbayApiCatalogService.dedupConsecutiveIds(destinationIds);
    return _fetchRouteWithDiagnostics(
      path: '/routes/optimize',
      accessToken: accessToken,
      requestedLiveTraffic: useLiveTraffic,
      body: {
        'destination_ids': deduped,
        'travel_mode': travelMode,
        'use_live_traffic': useLiveTraffic,
        // With an origin, the origin is the fixed start and every stop may move.
        if (origin != null)
          'origin': _routeOrigin(origin)
        else
          'preserve_first_destination': true,
      },
    );
  }

  Future<BackendRoutePlanResult?> planRoute(
    String? accessToken, {
    required List<int> destinationIds,
    required int days,
    String pace = 'balanced',
    String travelMode = 'driving',
    GeoPoint? origin,
    bool returnToOrigin = false,
    bool preserveFirstDestination = false,
    int? lockedFirstDestinationId,
    List<int>? mustVisitDestinationIds,
    bool pruneOptionalToFit = false,
    bool useLiveTraffic = false,
  }) async {
    final res = await planRouteWithDiagnostics(
      accessToken,
      destinationIds: destinationIds,
      days: days,
      pace: pace,
      travelMode: travelMode,
      origin: origin,
      returnToOrigin: returnToOrigin,
      preserveFirstDestination: preserveFirstDestination,
      lockedFirstDestinationId: lockedFirstDestinationId,
      mustVisitDestinationIds: mustVisitDestinationIds,
      pruneOptionalToFit: pruneOptionalToFit,
      useLiveTraffic: useLiveTraffic,
    );
    return res.plan;
  }

  Future<({BackendRoutePlanResult? plan, RouteFetchAttempt attempt})>
      planRouteWithDiagnostics(
    String? accessToken, {
    required List<int> destinationIds,
    required int days,
    String pace = 'balanced',
    String travelMode = 'driving',
    GeoPoint? origin,
    bool returnToOrigin = false,
    bool preserveFirstDestination = false,
    int? lockedFirstDestinationId,
    List<int>? mustVisitDestinationIds,
    bool pruneOptionalToFit = false,
    bool useLiveTraffic = false,
  }) async {
    final base = _base;
    final uniqueIds =
        LakbayApiCatalogService.dedupConsecutiveIds(destinationIds);
    if (base.isEmpty || uniqueIds.isEmpty) {
      return (
        plan: null,
        attempt: const RouteFetchAttempt(errorCode: 'not_configured'),
      );
    }
    try {
      final encodedPayload = jsonEncode({
        'destination_ids': uniqueIds,
        'travel_mode': travelMode,
        'use_live_traffic': useLiveTraffic,
        'days': days.clamp(1, 14),
        'pace': pace,
        if (origin != null) 'origin': _routeOrigin(origin),
        'return_to_origin': origin != null && returnToOrigin,
        'preserve_first_destination': preserveFirstDestination,
        'locked_first_destination_id': ?lockedFirstDestinationId,
        if (mustVisitDestinationIds != null)
          'must_visit_destination_ids': mustVisitDestinationIds.toSet().toList(),
        'prune_optional_to_fit': pruneOptionalToFit,
      });
      final res = await _postAuthedOrGuest(
        accessToken: accessToken,
        authedPath: '/routes/plan',
        guestPath: '/routes/plan/guest',
        encodedBody: encodedPayload,
        timeout: _routeRequestTimeout,
      );
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return (plan: null, attempt: _failedAttemptFromResponse(res));
      }
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) {
        return (
          plan: null,
          attempt: RouteFetchAttempt(
            errorCode: 'server_error',
            statusCode: res.statusCode,
            errorMessage: 'Unexpected route response format.',
          ),
        );
      }
      final routeMap = decoded['route'];
      if (routeMap is! Map<String, dynamic>) {
        return (
          plan: null,
          attempt: RouteFetchAttempt(
            errorCode: 'server_error',
            statusCode: res.statusCode,
            errorMessage: 'Route geometry missing in response.',
          ),
        );
      }
      final parsedRoute = _parseRouteResult(
        routeMap,
        requestedLiveTraffic: useLiveTraffic,
      );
      final rawSavings =
          decoded['savings_vs_input'] as Map<String, dynamic>? ?? const {};
      final suggestedDays =
          (decoded['suggested_days'] as num?)?.toInt() ?? days.clamp(1, 14);
      final orderMethod =
          (decoded['order_method'] ?? 'requested').toString();
      final costSource =
          (decoded['cost_source'] ?? parsedRoute.routeProvider).toString();
      final parsedPace = (decoded['pace'] ?? pace).toString();

      final rawDays = (decoded['days'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>();
      final parsedDays = <BackendRoutePlanDay>[];
      for (final dayMap in rawDays) {
        final rawStops = (dayMap['stops'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>();
        // A stop without coordinates is dropped, not placed at a made-up spot.
        final stops = rawStops
            .where((s) => _toDouble(s['lat']) != null && _toDouble(s['lng']) != null)
            .map(
              (s) => BackendRoutePlanStop(
                destinationId: (s['destination_id'] as num?)?.toInt(),
                name: s['name']?.toString() ?? 'Stop',
                lat: _toDouble(s['lat'])!,
                lng: _toDouble(s['lng'])!,
                islandGroup: s['island_group']?.toString(),
                stayDurationType:
                    s['stay_duration_type']?.toString() ?? 'half_day',
                visitHours: _toDouble(s['visit_hours']) ?? 4.0,
              ),
            )
            .toList();
        parsedDays.add(
          BackendRoutePlanDay(
            dayNumber: (dayMap['day_number'] as num?)?.toInt() ??
                (parsedDays.length + 1),
            stops: stops,
            visitHours: _toDouble(dayMap['visit_hours']) ?? 0,
            transitHours: _toDouble(dayMap['transit_hours']) ?? 0,
            totalHours: _toDouble(dayMap['total_hours']) ?? 0,
            isContinuationDay: dayMap['is_continuation_day'] == true,
            continuationOfName: dayMap['continuation_of_name']?.toString(),
            isOverloaded: dayMap['is_overloaded'] == true,
            overloadWarning: dayMap['overload_warning']?.toString(),
          ),
        );
      }

      final plan = BackendRoutePlanResult(
        summary: RoutePlanOptimizationSummary(
          orderMethod: orderMethod,
          costSource: costSource,
          baselineDistanceKm:
              _toDouble(rawSavings['baseline_distance_km']) ?? 0,
          optimizedDistanceKm:
              _toDouble(rawSavings['optimized_distance_km']) ??
                  parsedRoute.totalDistanceKm,
          distanceSavedKm: _toDouble(rawSavings['distance_saved_km']) ?? 0,
          distanceSavedPercent:
              _toDouble(rawSavings['distance_saved_percent']) ?? 0,
          baselineTransitMinutes:
              _toDouble(rawSavings['baseline_transit_minutes']) ?? 0,
          optimizedTransitMinutes:
              _toDouble(rawSavings['optimized_transit_minutes']) ??
                  parsedRoute.totalDurationMinutes.toDouble(),
          minutesSaved: _toDouble(rawSavings['minutes_saved']) ?? 0,
          pace: parsedPace,
          suggestedDays: suggestedDays,
          roundtrip: origin != null && returnToOrigin,
        ),
        warnings: (decoded['warnings'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        skippedDestinationIds:
            (decoded['skipped_destination_ids'] as List<dynamic>? ?? const [])
                .whereType<num>()
                .map((n) => n.toInt())
                .toList(),
        days: parsedDays,
        route: parsedRoute,
      );
      return (plan: plan, attempt: RouteFetchAttempt(route: parsedRoute));
    } catch (e) {
      return (plan: null, attempt: _failedAttemptFromException(e));
    }
  }

  Future<RouteFetchAttempt> _fetchRouteWithDiagnostics({
    required String path,
    required String accessToken,
    required Map<String, dynamic> body,
    required bool requestedLiveTraffic,
  }) async {
    final base = _base;
    final destIds = body['destination_ids'] as List<dynamic>? ?? const [];
    if (base.isEmpty || accessToken.isEmpty || destIds.isEmpty) {
      return const RouteFetchAttempt(errorCode: 'not_configured');
    }
    try {
      final encodedBody = jsonEncode(body);
      final res = await _sendAuthorized(
        accessToken,
        (tok) => _client
            .post(
              Uri.parse('$base$path'),
              headers: _authHeaders(tok),
              body: encodedBody,
            )
            // Long mountain routes and a Render cold start can exceed 12 s.
            .timeout(_routeRequestTimeout),
      );
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return _failedAttemptFromResponse(res);
      }
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) {
        return RouteFetchAttempt(
          errorCode: 'server_error',
          statusCode: res.statusCode,
          errorMessage: 'Unexpected route response format.',
        );
      }
      return RouteFetchAttempt(
        route: _parseRouteResult(
          decoded,
          requestedLiveTraffic: requestedLiveTraffic,
        ),
      );
    } catch (e) {
      return _failedAttemptFromException(e);
    }
  }

}
