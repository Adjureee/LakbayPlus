import '../core/day_labels.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../models/travel_models.dart';
import '../models/weather_models.dart';
import '../services/location_service.dart';
import '../services/mapbox_service.dart';
import '../services/route_progress.dart';
import '../services/route_summary.dart';
import '../services/lakbay_api_catalog_service.dart';
import '../services/travel_repository.dart';
import '../services/trip_itinerary_controller.dart';
import '../theme/lakbay_theme.dart';
import '../widgets/lakbay_mapbox_widget.dart';
import '../widgets/planner/catalog_stop_picker_sheet.dart';
import '../widgets/route_trail.dart';
import '../services/access_notices.dart';
import '../services/nearby_places.dart';
import '../widgets/access_notice_card.dart';

class TripRouteMapScreen extends StatefulWidget {
  final ItineraryTrip trip;
  final TravelRepository repo;
  final int? initialDayIndex;
  final String? initialStopId;

  const TripRouteMapScreen({
    super.key,
    required this.trip,
    required this.repo,
    this.initialDayIndex,
    this.initialStopId,
  });

  @override
  State<TripRouteMapScreen> createState() => _TripRouteMapScreenState();
}

class _TripRouteMapScreenState extends State<TripRouteMapScreen> {
  final GlobalKey<LakbayMapboxMapState> _mapKey =
      GlobalKey<LakbayMapboxMapState>();
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();

  int _selectedDayIndex = 0;
  int? _filteredDayNumber;
  String? _selectedMarkerId;
  bool _showHotelsOnMap = false;
  ItineraryTrip? _liveTrip;
  RoadRouteResult? _backendRoute;
  late String _travelMode = widget.repo.preferredTravelMode;
  bool _loadingRoadRoute = false;
  String? _routeError;
  bool _fittedRouteOnce = false;
  bool _showNearby = false;
  bool _trafficNoticeDismissed = false;
  double _mobileSheetExtent = 0.18;
  late MapboxStylePreset _lastMapStyle = widget.repo.activeMapStyle;
  late bool _lastShowLiveTraffic = widget.repo.showLiveTraffic;
  late String _lastTempUnit = widget.repo.temperatureUnit;

  ItineraryTrip get _activeTrip => _liveTrip ?? widget.trip;

  RoadRouteResult? _routeResultFromTrip(ItineraryTrip trip) {
    final segs = trip.routeSegments;
    if (segs.isEmpty) return null;
    final summary = trip.optimizationSummary;
    // The saved route's own totals first. A summary built from straight-line
    // costs must not be shown as this road route's distance or time; then the
    // drawn geometry's length is the honest figure, with no time.
    final roadSummary = summary != null && summary.usesRoadDistances;
    final savedKm = trip.routeDistanceKm;
    final savedMinutes = trip.routeDurationMinutes;
    return RoadRouteResult.fromBackendRoute(
      BackendRouteResult(
        routeProvider: summary?.costSource ?? 'cached',
        isEstimated: segs.every((s) => s.isEstimated),
        totalDistanceKm: savedKm != null && savedKm > 0
            ? savedKm
            : roadSummary
                ? summary.optimizedDistanceKm
                : MapboxService.calculateRouteDistanceKm(
                    [for (final s in segs) ...s.points],
                  ),
        totalDurationMinutes: savedMinutes != null && savedMinutes > 0
            ? savedMinutes
            : roadSummary
                ? summary.optimizedTransitMinutes.round()
                : 0,
        geometryPoints: [for (final s in segs) ...s.points],
        warnings: trip.routeWarnings,
        orderedDestinationIds: trip.effectiveBackendDestinationIds,
        segments: segs,
        seaCrossings: trip.seaCrossings,
      ),
    );
  }

  int _markerDayNumberForIndex(int idx) {
    final days = _activeTrip.days;
    if (days.isEmpty) return 1;
    var k = idx.clamp(0, days.length - 1);
    while (k > 0 && days[k].isContinuationDay) {
      k--;
    }
    return days[k].dayNumber;
  }

  String? _markerIdForDay(int dayNumber, {int stopIdx = 0}) {
    final days = _activeTrip.days;
    if (days.isEmpty) return null;
    final day = days.firstWhere(
      (d) => d.dayNumber == dayNumber && !d.isContinuationDay,
      orElse: () => days.firstWhere(
        (d) => d.dayNumber == dayNumber,
        orElse: () => days.first,
      ),
    );
    final nonStayStops = day.stops.where((s) => s.category != 'stay').toList();
    if (nonStayStops.isNotEmpty) {
      final clampedStop = stopIdx.clamp(0, nonStayStops.length - 1);
      return 'stop_${day.dayNumber}_$clampedStop';
    }
    return 'day_${day.dayNumber}';
  }

  String _primaryMarkerIdForSelectedDay() {
    if (_activeTrip.days.isEmpty) return 'day_1';
    final dayNum = _markerDayNumberForIndex(_selectedDayIndex);
    return _markerIdForDay(dayNum) ?? 'day_$dayNum';
  }

  // Live tracking
  bool _liveTracking = false;
  bool _followUser = false;
  bool _rerouting = false;
  LivePosition? _lastHandledFix;
  RouteProjection? _progress;
  int _reachedDays = 0;
  final OffRouteDetector _offRoute = OffRouteDetector();
  final List<GeoPoint> _liveBreadcrumb = [];

  @override
  void initState() {
    super.initState();
    final days = _activeTrip.days;
    _selectedDayIndex = widget.initialDayIndex != null && days.isNotEmpty
        ? widget.initialDayIndex!.clamp(0, days.length - 1)
        : 0;
    if (widget.initialDayIndex != null && days.isNotEmpty) {
      _filteredDayNumber = _markerDayNumberForIndex(_selectedDayIndex);
    }
    _selectedMarkerId = widget.initialStopId ?? _primaryMarkerIdForSelectedDay();
    _backendRoute = _routeResultFromTrip(_activeTrip);
    if (_activeTrip.days.isNotEmpty ||
        _activeTrip.backendDestinationIds.length >= 2) {
      _loadRoadRoute(optimize: false);
    }
    widget.repo.addListener(_onRepoChanged);
    widget.repo.startLiveTracking(navigation: true).then((started) {
      if (!started) return;
      if (!mounted) {
        widget.repo.stopLiveTracking();
        return;
      }
      setState(() => _liveTracking = true);
    });
  }

  /// The drawn route the traveler is expected to follow: provider geometry
  /// only. Estimated (straight) parts are excluded so they never trigger a
  /// reroute or a remaining-distance figure. A dashed off-road last stretch
  /// next to a real road keeps the road part followable.
  List<GeoPoint> get _followableRoute {
    final route = _backendRoute;
    if (route == null) return const [];
    if (route.segments.isNotEmpty) {
      final routed = [
        for (final segment in route.segments)
          if (!segment.isEstimated) ...segment.points,
      ];
      if (routed.isNotEmpty) return routed;
      if (route.isEstimated) return const [];
      return const [];
    }
    if (route.isEstimated && route.geometryPoints.isEmpty) return const [];
    return route.geometryPoints;
  }

  /// The API's own explanation for dashed parts, shown on the map instead of
  /// a generic message. Null while loading or when the route has no gaps.
  String? _routeNoticeText() {
    final route = _backendRoute;
    if (route == null) {
      if (_loadingRoadRoute) return 'Finding the road route…';
      return null;
    }
    const keywords = [
      'road ends',
      'starting point is about',
      'could not be routed',
      'Haversine',
      'straight-line',
    ];
    for (final warning in route.warnings) {
      if (keywords.any(warning.contains)) {
        if (warning.contains('Haversine')) {
          return 'No road reaches every stop yet — dashed lines show stop order only.';
        }
        return warning;
      }
    }
    return null;
  }

  void _onRepoChanged() {
    if (!mounted) return;
    var shouldRebuild = false;
    if (_travelMode != widget.repo.preferredTravelMode) {
      _travelMode = widget.repo.preferredTravelMode;
      shouldRebuild = true;
      _loadRoadRoute(optimize: false);
    }
    if (_lastTempUnit != widget.repo.temperatureUnit) {
      _lastTempUnit = widget.repo.temperatureUnit;
      shouldRebuild = true;
    }
    if (_lastMapStyle != widget.repo.activeMapStyle ||
        _lastShowLiveTraffic != widget.repo.showLiveTraffic) {
      final trafficToggled =
          _lastShowLiveTraffic != widget.repo.showLiveTraffic;
      _lastMapStyle = widget.repo.activeMapStyle;
      _lastShowLiveTraffic = widget.repo.showLiveTraffic;
      if (trafficToggled) {
        _trafficNoticeDismissed = false;
      }
      shouldRebuild = true;
      if (trafficToggled && _travelMode == 'driving') {
        _loadRoadRoute(optimize: false);
      }
    }
    if (shouldRebuild) setState(() {});
    final fix = widget.repo.livePosition;
    if (fix == null || identical(fix, _lastHandledFix)) return;
    _lastHandledFix = fix;
    final prevPt = _liveBreadcrumb.isEmpty ? null : _liveBreadcrumb.last;
    if (prevPt == null ||
        MapboxService.haversineKm(prevPt.lat, prevPt.lng, fix.lat, fix.lng) *
                1000.0 >=
            4.0) {
      _liveBreadcrumb.add(GeoPoint(lat: fix.lat, lng: fix.lng));
      if (_liveBreadcrumb.length > 250) _liveBreadcrumb.removeAt(0);
    }

    final days = _activeTrip.days;
    final arrived = detectArrival(
      lat: fix.lat,
      lng: fix.lng,
      stops: [for (final d in days) GeoPoint(lat: d.lat, lng: d.lng)],
      reachedCount: _reachedDays,
    );
    if (arrived != null) {
      _reachedDays = arrived + 1;
      _offRoute.reset();
      final next = (arrived + 1).clamp(0, days.length - 1);
      _selectedDayIndex = next;
      _selectedMarkerId = _primaryMarkerIdForSelectedDay();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('You arrived at ${days[arrived].cityTitle}.')),
      );
    }

    final route = _followableRoute;
    _progress = projectOntoRoute(fix.lat, fix.lng, route);
    final needsReroute =
        !_rerouting &&
        !_loadingRoadRoute &&
        _offRoute.update(
          lat: fix.lat,
          lng: fix.lng,
          accuracyMeters: fix.accuracyMeters,
          route: route,
          now: DateTime.now(),
        );
    setState(() {});
    if (needsReroute) _rerouteFromHere();
  }

  /// New route from the live position to the stops not reached yet.
  Future<void> _rerouteFromHere() async {
    final remaining = [
      for (final d in _activeTrip.days.skip(_reachedDays)) ?d.apiDestinationId,
    ];
    if (_reachedDays > 0 && remaining.isEmpty) return;
    setState(() => _rerouting = true);
    try {
      await _loadRoadRoute(
        optimize: false,
        destinationIds: _reachedDays > 0 ? remaining : null,
      );
    } finally {
      if (mounted) setState(() => _rerouting = false);
    }
  }

  /// Switches between private car, public transit and walking and loads that
  /// mode's own route.
  Future<void> _changeTravelMode(String mode) async {
    if (mode == _travelMode) return;
    setState(() {
      _travelMode = mode;
      _backendRoute = null; // the old mode's route would be wrong for this one
      _routeError = null;
    });
    widget.repo.setPreferredTravelMode(mode);
    await _loadRoadRoute(optimize: false);
  }

  int _routeRequestSeq = 0;

  Future<void> _loadRoadRoute({
    required bool optimize,
    List<int>? destinationIds,
    bool forceRefreshIds = false,
    bool dayOnlyFallback = false,
  }) async {
    if (_activeTrip.days.isEmpty &&
        _activeTrip.backendDestinationIds.isEmpty &&
        (destinationIds == null || destinationIds.isEmpty)) {
      return;
    }
    final requestSeq = ++_routeRequestSeq;
    final requestedMode = _travelMode;
    setState(() {
      _loadingRoadRoute = true;
      _routeError = null;
    });
    try {
      final result = await widget.repo.fetchRoadRouteForTrip(
        _activeTrip,
        optimize: optimize,
        travelMode: requestedMode,
        destinationIds: destinationIds,
        useLiveTraffic:
            requestedMode == 'driving' &&
            widget.repo.showLiveTraffic &&
            widget.repo.canToggleLiveTraffic,
        forceRefreshIds: forceRefreshIds,
        dayOnlyFallback: dayOnlyFallback,
        selectedDayNumber: _filteredDayNumber,
      );
      if (!mounted || requestSeq != _routeRequestSeq) return;
      final hadSegments = _backendRoute?.segments.isNotEmpty ?? false;
      setState(() {
        if (result != null) {
          _backendRoute = result;
          _routeError = null;
        } else if (_activeTrip.effectiveBackendDestinationIds.length >= 2) {
          _routeError =
              widget.repo.lastRouteErrorReason ?? 'Road directions unavailable';
        }
        _loadingRoadRoute = false;
      });
      if (result != null && result.segments.isNotEmpty && (!hadSegments || !_fittedRouteOnce)) {
        _fittedRouteOnce = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_filteredDayNumber != null) {
            _fitDayBounds(_filteredDayNumber!);
          } else {
            _mapKey.currentState?.fitBounds();
          }
        });
      }
    } catch (_) {
      if (mounted && requestSeq == _routeRequestSeq) {
        setState(() {
          _loadingRoadRoute = false;
          _routeError =
              widget.repo.lastRouteErrorReason ?? 'Road route lookup failed';
        });
      }
    }
  }

  Future<void> _handleOptimizeOrder() async {
    if (_loadingRoadRoute) return;
    if (_activeTrip.days.isEmpty &&
        _activeTrip.backendDestinationIds.isEmpty) {
      return;
    }
    setState(() {
      _loadingRoadRoute = true;
      _routeError = null;
    });
    try {
      final updated = await widget.repo.optimizeStopsForTrip(_activeTrip);
      if (!mounted) return;
      final cached = _routeResultFromTrip(updated);
      final routeResult = cached ??
          await widget.repo.fetchRoadRouteForTrip(
            updated,
            optimize: true,
          );
      if (!mounted) return;
      setState(() {
        _liveTrip = updated;
        _selectedDayIndex = updated.days.isEmpty
            ? 0
            : _selectedDayIndex.clamp(0, updated.days.length - 1);
        _selectedMarkerId = _primaryMarkerIdForSelectedDay();
        if (routeResult != null) _backendRoute = routeResult;
        _loadingRoadRoute = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_filteredDayNumber != null) {
          _fitDayBounds(_filteredDayNumber!);
        } else {
          _mapKey.currentState?.fitBounds();
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingRoadRoute = false;
          _routeError = 'Could not optimize route order';
        });
      }
    }
  }

  bool _hudHidden = false;
  bool _isFlyingRoute = false;
  bool _flyRoutePaused = false;
  bool _canReplayRoute = false;

  @override
  void dispose() {
    widget.repo.removeListener(_onRepoChanged);
    if (_liveTracking) widget.repo.stopLiveTracking();
    _sheetController.dispose();
    super.dispose();
  }

  void _toggleFlyRoute() {
    final mapState = _mapKey.currentState;
    if (mapState == null) return;
    if (_isFlyingRoute || _flyRoutePaused) {
      mapState.toggleFlyRoutePause();
      return;
    }
    final started = mapState.startFlyRoute();
    if (!started) {
      mapState.fitBounds();
    }
  }

  void _replayFlyRoute() {
    _mapKey.currentState?.startFlyRoute();
  }

  /// "2.4 km · ~6 min left" from the live position along the drawn route.
  String? _remainingText() {
    final progress = _progress;
    final route = _backendRoute;
    if (progress == null || route == null) return null;
    final text = formatDistanceMeters(progress.remainingMeters);
    final totalMeters = route.totalDistanceKm * 1000;
    if (totalMeters <= 0 || route.totalDurationMinutes <= 0) {
      return '$text left';
    }
    final minutes =
        (route.totalDurationMinutes * progress.remainingMeters / totalMeters)
            .ceil();
    return '$text · ~$minutes min left';
  }

  List<NearbyPlace> _nearbyPlaces() =>
      nearbyPlacesForTrip(_activeTrip, widget.repo.allTrips);

  List<LakbayMapMarker> _nearbyMarkers(List<NearbyPlace> nearby) => [
        if (_showNearby)
          for (final item in nearby)
            LakbayMapMarker(
              id: 'nearby_${item.place.id}',
              lat: item.place.lat,
              lng: item.place.lng,
              title: item.place.title,
              subtitle:
                  '${item.distanceKm.toStringAsFixed(1)} km from ${item.nearestStopName}',
              imageUrl:
                  item.place.hasRemoteThumbnail ? item.place.thumbnailUrl : null,
              isNearby: true,
            ),
      ];

  Future<void> _showNearbySheet(String markerId) async {
    final placeId = markerId.replaceFirst('nearby_', '');
    final item =
        _nearbyPlaces().where((n) => n.place.id == placeId).firstOrNull;
    if (item == null) return;
    final place = item.place;
    final add = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (place.hasRemoteThumbnail)
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Image.network(
                    place.thumbnailUrl,
                    height: 150,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                place.title,
                style: const TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                  color: LakbayColors.tealDeep,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${place.municipalityLabel} · '
                '${item.distanceKm.toStringAsFixed(1)} km from ${item.nearestStopName}',
                style: const TextStyle(
                  fontSize: 12.5,
                  color: LakbayColors.textSecondary,
                ),
              ),
              if (place.description?.isNotEmpty == true) ...[
                const SizedBox(height: 8),
                Text(
                  place.description!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, height: 1.4),
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  icon: const Icon(Icons.add_location_alt_rounded),
                  label: const Text('Add to trip'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (add == true && mounted) _addNearbyToTrip(place);
  }

  Future<void> _applyMapItineraryMutation(
    ItineraryTrip updated, {
    ItineraryTrip? previous,
    String? undoLabel,
  }) async {
    setState(() {
      _liveTrip = updated;
      _backendRoute = null;
      _fittedRouteOnce = false;
    });
    await widget.repo.persistTripItinerary(updated);
    if (mounted) {
      _loadRoadRoute(optimize: false);
    }
    if (!mounted || undoLabel == null || previous == null) return;
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(undoLabel),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => _applyMapItineraryMutation(previous),
        ),
      ),
    );
  }

  Future<void> _addStopFromMap(int dayIndex) async {
    if (dayIndex < 0 || dayIndex >= _activeTrip.days.length) return;
    final day = _activeTrip.days[dayIndex];
    final stop = await CatalogStopPickerSheet.show(
      context,
      catalog: widget.repo.allTrips,
      dayNumber: day.dayNumber,
      defaultLat: day.lat,
      defaultLng: day.lng,
      startTime: TripItineraryController.nextStopTime(day),
    );
    if (stop == null || !mounted) return;
    final previous = _activeTrip;
    final updated = TripItineraryController.addStop(
      previous,
      dayIndex: dayIndex,
      stop: stop,
    );
    await _applyMapItineraryMutation(
      updated,
      previous: previous,
      undoLabel: 'Added "${stop.title}" to Day ${day.dayNumber}.',
    );
  }

  void _shiftStopInDay(int dayIndex, ItineraryStop stop, int delta) {
    final day = _activeTrip.days[dayIndex];
    final rawIdx = day.stops.indexOf(stop);
    if (rawIdx < 0) return;
    final targetIdx = rawIdx + delta;
    if (targetIdx < 0 || targetIdx >= day.stops.length) return;
    final previous = _activeTrip;
    final newIndexParam = delta > 0 ? targetIdx + 1 : targetIdx;
    final updated = TripItineraryController.reorderStopInDay(
      previous,
      dayIndex: dayIndex,
      oldIndex: rawIdx,
      newIndex: newIndexParam,
    );
    _applyMapItineraryMutation(updated, previous: previous);
  }

  void _removeStopFromMap(int dayIndex, ItineraryStop stop) {
    final day = _activeTrip.days[dayIndex];
    final rawIdx = day.stops.indexOf(stop);
    if (rawIdx < 0) return;
    final previous = _activeTrip;
    final updated = TripItineraryController.removeStop(
      previous,
      dayIndex: dayIndex,
      stopIndex: rawIdx,
    );
    _applyMapItineraryMutation(
      updated,
      previous: previous,
      undoLabel: 'Removed "${stop.title}".',
    );
  }

  void _addNearbyToTrip(ExploreTrip place) {
    final before = _activeTrip;
    final updated = addPlaceToTrip(before, place);
    if (identical(updated, before)) return;
    final day = updated.days.firstWhere(
      (d) => d.stops.any((s) => s.title == place.title),
      orElse: () => updated.days.first,
    );
    _applyMapItineraryMutation(
      updated,
      previous: before,
      undoLabel: 'Added ${place.title} to Day ${day.dayNumber}.',
    );
  }

  List<SeaCrossingInfo> get _activeCrossings {
    final routeCrossings = _backendRoute?.seaCrossings ?? const <SeaCrossingInfo>[];
    return routeCrossings.isNotEmpty ? routeCrossings : _activeTrip.seaCrossings;
  }

  List<GeoPoint> _pointsForDay(int dayNumber) {
    final trip = _activeTrip;
    final pts = <GeoPoint>[];
    for (final d in trip.days) {
      if (d.dayNumber != dayNumber) continue;
      final nonStay = d.stops.where((s) => s.category != 'stay').toList();
      if (nonStay.isNotEmpty) {
        for (final s in nonStay) {
          pts.add(GeoPoint(lat: s.lat, lng: s.lng));
        }
      } else {
        pts.add(GeoPoint(lat: d.lat, lng: d.lng));
      }
      if (d.stops.any((s) => s.isSeaCrossingFromPrev)) {
        for (final c in _activeCrossings) {
          pts.add(GeoPoint(lat: c.boardLat, lng: c.boardLng));
          pts.add(GeoPoint(lat: c.landLat, lng: c.landLng));
        }
      }
    }
    return pts;
  }

  void _fitDayBounds(int dayNumber) {
    final dayPts = _pointsForDay(dayNumber);
    if (dayPts.isNotEmpty) {
      _mapKey.currentState?.fitBounds(points: dayPts);
    }
  }

  void _selectDayFilter(int? dayNumber) {
    final days = _activeTrip.days;
    setState(() {
      _filteredDayNumber = dayNumber;
      if (dayNumber != null && days.isNotEmpty) {
        final matched = days.indexWhere((d) => d.dayNumber == dayNumber);
        if (matched >= 0) {
          _selectedDayIndex = matched;
        }
        _selectedMarkerId = _markerIdForDay(dayNumber);
      } else if (days.isNotEmpty) {
        _selectedMarkerId = _primaryMarkerIdForSelectedDay();
      }
    });
    if (dayNumber == null) {
      if (days.isNotEmpty) {
        _mapKey.currentState?.seekTrailToDay(_markerDayNumberForIndex(_selectedDayIndex));
      }
      _mapKey.currentState?.fitBounds();
      return;
    }
    _mapKey.currentState?.seekTrailToDay(dayNumber);
    _fitDayBounds(dayNumber);
  }

  void _focusStop({
    required String markerId,
    int? dayNumber,
    double? lat,
    double? lng,
    bool flyToPin = true,
  }) {
    final days = _activeTrip.days;
    final idx = dayNumber != null
        ? days.indexWhere((d) => d.dayNumber == dayNumber)
        : -1;
    setState(() {
      _selectedMarkerId = markerId;
      if (idx >= 0) {
        _selectedDayIndex = idx;
      }
      if (_filteredDayNumber != null && dayNumber != null && _filteredDayNumber != dayNumber) {
        _filteredDayNumber = dayNumber;
      }
    });
    if (dayNumber != null) {
      _mapKey.currentState?.seekTrailToDay(dayNumber);
    }
    if (flyToPin && lat != null && lng != null) {
      // On mobile viewports, nudge camera slightly south so the focused pin
      // lands in the visible map canvas above the bottom itinerary sheet.
      final isCompact = MediaQuery.sizeOf(context).width < 900;
      final targetLat = isCompact ? lat - 0.012 : lat;
      _mapKey.currentState?.flyTo(targetLat, lng, zoom: 11.8);
    }
  }

  List<LakbayMapMarker> _pierMarkers() {
    final markers = <LakbayMapMarker>[];
    final seen = <String>{};
    for (final crossing in _activeCrossings) {
      for (final (name, lat, lng) in [
        (crossing.boardPort, crossing.boardLat, crossing.boardLng),
        (crossing.landPort, crossing.landLat, crossing.landLng),
      ]) {
        if (!seen.add(name)) continue;
        markers.add(
          LakbayMapMarker(
            id: 'pier_${markers.length}',
            lat: lat,
            lng: lng,
            badgeText: '⚓',
            title: name,
            subtitle: crossing.vesselLabel,
            isCompact: true,
            isFerryPier: true,
          ),
        );
      }
    }
    return markers;
  }

  List<LakbayMapMarker> _buildMarkers() {
    final trip = _activeTrip;
    final activeDayNum = _filteredDayNumber ?? _markerDayNumberForIndex(_selectedDayIndex);
    final stopMarkers = <LakbayMapMarker>[];
    for (int i = 0; i < trip.days.length; i++) {
      final d = trip.days[i];
      if (d.isContinuationDay) continue;
      final dayStops = d.stops.where((s) => s.category != 'stay').toList();
      if (dayStops.isNotEmpty) {
        for (int sIdx = 0; sIdx < dayStops.length; sIdx++) {
          final stop = dayStops[sIdx];
          final media = widget.repo.resolveDayMarkerMedia(
            trip,
            ItineraryDay(
              dayNumber: d.dayNumber,
              cityTitle: stop.title,
              summary: stop.description,
              lat: stop.lat,
              lng: stop.lng,
              stops: const [],
              apiDestinationId: stop.destinationId,
            ),
          );
          final badge =
              dayStops.length == 1 ? 'D${d.dayNumber}' : 'D${d.dayNumber}.${sIdx + 1}';
          stopMarkers.add(
            LakbayMapMarker(
              id: 'stop_${d.dayNumber}_$sIdx',
              lat: stop.lat,
              lng: stop.lng,
              badgeText: badge,
              title: stop.title,
              subtitle: stop.description.isNotEmpty ? stop.description : d.cityTitle,
              imageUrl: media.imageUrl,
              imageAsset: media.imageAsset,
              isPrimary: d.dayNumber == activeDayNum,
              dayNumber: d.dayNumber,
            ),
          );
        }
      } else {
        final media = widget.repo.resolveDayMarkerMedia(trip, d);
        stopMarkers.add(
          LakbayMapMarker(
            id: 'day_${d.dayNumber}',
            lat: d.lat,
            lng: d.lng,
            badgeText: 'D${d.dayNumber}',
            title: d.cityTitle,
            subtitle: d.summary,
            imageUrl: media.imageUrl,
            imageAsset: media.imageAsset,
            isPrimary: d.dayNumber == activeDayNum,
            dayNumber: d.dayNumber,
          ),
        );
      }
    }
    final markers = <LakbayMapMarker>[
      for (int i = 0; i < stopMarkers.length; i++)
        LakbayMapMarker(
          id: stopMarkers[i].id,
          lat: stopMarkers[i].lat,
          lng: stopMarkers[i].lng,
          badgeText: stopMarkers[i].badgeText,
          title: stopMarkers[i].title,
          subtitle: stopMarkers[i].subtitle,
          imageUrl: stopMarkers[i].imageUrl,
          imageAsset: stopMarkers[i].imageAsset,
          isPrimary: stopMarkers[i].isPrimary,
          isOrigin: i == 0,
          isDestination: i == stopMarkers.length - 1,
          dayNumber: stopMarkers[i].dayNumber,
        ),
    ];
    if (_showHotelsOnMap) {
      for (final h in _activeTrip.hotels) {
        final hotelUrl =
            (h.remoteImageUrl != null &&
                (h.remoteImageUrl!.startsWith('http://') ||
                    h.remoteImageUrl!.startsWith('https://')))
            ? h.remoteImageUrl
            : (_activeTrip.remoteImageUrl != null &&
                      (_activeTrip.remoteImageUrl!.startsWith('http://') ||
                          _activeTrip.remoteImageUrl!.startsWith('https://'))
                  ? _activeTrip.remoteImageUrl
                  : null);
        markers.add(
          LakbayMapMarker(
            id: h.id,
            lat: h.lat,
            lng: h.lng,
            badgeText: 'Stay',
            title: h.name,
            subtitle: [if (h.stars != null) '${h.stars}★', h.city].join(' • '),
            imageUrl: hotelUrl,
            imageAsset: h.imageAsset,
          ),
        );
      }
    }
    if (widget.repo.originLat != null && widget.repo.originLng != null) {
      markers.add(
        LakbayMapMarker(
          id: 'user_gps',
          lat: widget.repo.originLat!,
          lng: widget.repo.originLng!,
          title: 'You (${widget.repo.effectiveOriginLabel})',
          subtitle: widget.repo.hasManualOrigin
              ? 'Chosen starting place'
              : 'Current GPS location',
          isUserLocation: true,
        ),
      );
    }
    return markers;
  }

  void _showStaticRouteCardModal() {
    final trip = _activeTrip;
    final waypoints = trip.routeWaypoints;
    final staticUrl = widget.repo.mapbox.buildStaticRouteImageUrl(
      waypoints: waypoints,
      centerLat: trip.centerLat,
      centerLng: trip.centerLng,
      zoom: 8.6,
      style: widget.repo.activeMapStyle,
    );
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: const BoxDecoration(
                gradient: LakbayColors.deepTealGradient,
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.picture_as_pdf_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Route card',
                      style: TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontWeight: FontWeight.w700,
                        fontSize: 17.5,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 210,
              child: staticUrl != null
                  ? Image.network(
                      staticUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => LakbayMapboxMap(
                        repo: widget.repo,
                        initialLat: trip.centerLat,
                        initialLng: trip.centerLng,
                        initialZoom: 8.4,
                        routePoints: waypoints,
                        markers: _buildMarkers(),
                        showControls: false,
                        interactive: false,
                        animateRoute: false,
                        borderRadius: 0,
                      ),
                    )
                  : LakbayMapboxMap(
                      repo: widget.repo,
                      initialLat: trip.centerLat,
                      initialLng: trip.centerLng,
                      initialZoom: 8.4,
                      routePoints: waypoints,
                      markers: _buildMarkers(),
                      showControls: false,
                      interactive: false,
                      animateRoute: false,
                      borderRadius: 0,
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    trip.title,
                    style: const TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontWeight: FontWeight.w700,
                      fontSize: 18,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      DayLabels.countTitle(trip.daysCount),
                      RouteSummaryText.line(
                            route: _backendRoute,
                            stops: waypoints,
                            origin: widget.repo.routeOrigin,
                            mode: _travelMode,
                          ) ??
                          'Distance not available yet',
                      if (trip.hotels.isNotEmpty) trip.hotels.first.name,
                    ].join(' \u2022 '),
                    style: const TextStyle(
                      fontSize: 13,
                      color: LakbayColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: LakbayColors.canvasBg,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      staticUrl != null
                          ? 'Map image ready to share.'
                          : 'The map image is not available right now.',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  (double lat, double lng, double zoom) _initialCameraFrame(
    ItineraryTrip trip,
    List<GeoPoint> waypoints,
  ) {
    final pts = <GeoPoint>[
      ...waypoints,
      for (final seg in _backendRoute?.segments ?? const <RouteSegmentGeometry>[])
        ...seg.points,
    ];
    final originLat = widget.repo.originLat;
    final originLng = widget.repo.originLng;
    if (originLat != null &&
        originLng != null &&
        (pts.isEmpty ||
            pts.any(
              (p) =>
                  MapboxService.haversineKm(p.lat, p.lng, originLat, originLng) <=
                  120.0,
            ))) {
      pts.add(GeoPoint(lat: originLat, lng: originLng));
    }
    if (pts.isEmpty) {
      final first = trip.days.firstOrNull;
      return (
        first?.lat ?? MapboxService.davaoCenterLat,
        first?.lng ?? MapboxService.davaoCenterLng,
        8.8,
      );
    }
    return MapboxService.computeBoundsCenterAndZoom(pts);
  }

  void _showSeaCrossingsSheet(List<SeaCrossingInfo> crossings) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              crossings.length == 1
                  ? 'Boat Crossing Details'
                  : 'Boat Crossings (${crossings.length})',
              style: const TextStyle(
                fontFamily: 'FigGrotesk',
                fontWeight: FontWeight.w700,
                fontSize: 18,
                color: LakbayColors.tealDeep,
              ),
            ),
            const SizedBox(height: 10),
            for (final crossing in crossings) _SeaCrossingCard(crossing: crossing),
          ],
        ),
      ),
    );
  }

  /// The access trails of the trip's places that have one, and a note either way.
  ({List<List<GeoPoint>> trails, String? notice}) _trailsForTrip(ItineraryTrip trip) {
    final ids = <int>{
      for (final day in trip.days)
        for (final stop in day.stops)
          if (stop.destinationId != null) stop.destinationId!,
    };
    if (ids.isEmpty) return (trails: const [], notice: null);
    final trails = <List<GeoPoint>>[];
    for (final id in ids) {
      final place =
          widget.repo.allTrips.where((t) => t.apiDestinationId == id).firstOrNull;
      final encoded = place?.accessTrailPolyline;
      if (encoded == null || encoded.isEmpty) continue;
      final points = LakbayApiCatalogService.decodePolyline5(encoded);
      if (points.length >= 2) trails.add(points);
    }
    return (
      trails: trails,
      notice: trails.isEmpty
          ? 'No access trail is listed for these places yet'
          : 'Dashed brown line: access trail',
    );
  }

  ({LakbayMapMarker marker, ItineraryDay? day, ItineraryStop? stop})?
  _activeStopContext(List<LakbayMapMarker> allMarkers, ItineraryTrip trip) {
    final targetId = _selectedMarkerId ?? _primaryMarkerIdForSelectedDay();
    LakbayMapMarker? marker;
    for (final m in allMarkers) {
      if (m.id == targetId) {
        marker = m;
        break;
      }
    }
    if (marker == null) return null;

    ItineraryDay? matchedDay;
    ItineraryStop? matchedStop;
    if (marker.id.startsWith('stop_')) {
      final parts = marker.id.split('_');
      if (parts.length >= 3) {
        final dayNum = int.tryParse(parts[1]);
        final sIdx = int.tryParse(parts[2]);
        if (dayNum != null) {
          matchedDay = trip.days
              .where((d) => d.dayNumber == dayNum && !d.isContinuationDay)
              .firstOrNull;
          if (matchedDay != null && sIdx != null) {
            final nonStay = matchedDay.stops
                .where((s) => s.category != 'stay')
                .toList();
            if (sIdx >= 0 && sIdx < nonStay.length) {
              matchedStop = nonStay[sIdx];
            }
          }
        }
      }
    } else if (marker.id.startsWith('day_')) {
      final dayNum = int.tryParse(marker.id.replaceFirst('day_', ''));
      if (dayNum != null) {
        matchedDay =
            trip.days.where((d) => d.dayNumber == dayNum).firstOrNull;
      }
    }
    return (marker: marker, day: matchedDay, stop: matchedStop);
  }

  void _handleMarkerTap(LakbayMapMarker marker) {
    if (marker.id.startsWith('nearby_')) {
      _showNearbySheet(marker.id);
      return;
    }
    if (marker.id.startsWith('pier_')) {
      final crossings = _activeCrossings;
      if (crossings.isNotEmpty) {
        _showSeaCrossingsSheet(crossings);
      }
      return;
    }
    int? dayNum;
    if (marker.id.startsWith('day_')) {
      dayNum = int.tryParse(marker.id.replaceFirst('day_', ''));
    } else if (marker.id.startsWith('stop_')) {
      final parts = marker.id.split('_');
      if (parts.length >= 2) {
        dayNum = int.tryParse(parts[1]);
      }
    } else {
      dayNum = marker.dayNumber;
    }

    setState(() {
      _selectedMarkerId = marker.id;
      if (dayNum != null && _activeTrip.days.isNotEmpty) {
        final days = _activeTrip.days;
        final matchedIdx = days.indexWhere((d) => d.dayNumber == dayNum);
        final idx = matchedIdx >= 0
            ? matchedIdx
            : (dayNum - 1).clamp(0, days.length - 1);
        _selectedDayIndex = idx;
        if (_filteredDayNumber != null && _filteredDayNumber != dayNum) {
          _filteredDayNumber = dayNum;
        }
        _mapKey.currentState?.seekTrailToDay(days[idx].dayNumber);
      }
    });
  }

  Widget _buildMapWidget({
    required ItineraryTrip trip,
    required List<GeoPoint> waypoints,
    required List<LakbayMapMarker> allMarkers,
    required double initLat,
    required double initLng,
    required double initZoom,
    required EdgeInsets boundsPadding,
    required double controlsBottomOffset,
    double? legendBottomOffset,
    required bool showLegend,
  }) {
    final trailData = _trailsForTrip(trip);
    return LakbayMapboxMap(
      key: _mapKey,
      repo: widget.repo,
      initialLat: initLat,
      initialLng: initLng,
      initialZoom: initZoom,
      routePoints: waypoints,
      roadGeometry: _backendRoute?.geometryPoints ?? const [],
      routeSegments: _backendRoute?.segments ?? const [],
      routeNotice: _routeNoticeText(),
      trails: trailData.trails,
      trailNotice: trailData.notice,
      markers: allMarkers,
      livePosition: widget.repo.livePosition,
      liveBreadcrumb: _liveBreadcrumb,
      followUser: _followUser,
      onFollowUserChanged: (follow) => setState(() => _followUser = follow),
      selectedMarkerId: _selectedMarkerId,
      focusedDayNumber: _filteredDayNumber,
      showControls: !_hudHidden,
      showLegend: showLegend && !_hudHidden,
      followLatOffset: _hudHidden ? 0.0 : 0.008,
      onFlyRouteStateChanged: (state) {
        if (!mounted) return;
        setState(() {
          _isFlyingRoute = state.isFlying;
          _flyRoutePaused = state.isPaused;
          _canReplayRoute = state.canReplay;
        });
      },
      onMapTap: (_, _) {
        if (_hudHidden && mounted) {
          setState(() => _hudHidden = false);
        }
      },
      boundsPadding: boundsPadding,
      isLoadingRoute: _loadingRoadRoute,
      routeError: _routeError,
      onRetryRoute: () => _loadRoadRoute(
        optimize: false,
        forceRefreshIds: true,
        dayOnlyFallback: _activeTrip.days.length >= 2,
      ),
      routeTraffic: _backendRoute?.traffic,
      detailSegments: _backendRoute?.detailSegments ?? const [],
      travelMode: _travelMode,
      borderRadius: 0,
      controlsTopOffset: MediaQuery.paddingOf(context).top + 112,
      controlsBottomOffset: controlsBottomOffset,
      legendBottomOffset: legendBottomOffset,
      showTrafficInLayers: true,
      trafficStatusSummary: _trafficStatusLabel(),
      onTrafficChanged: (value) {
        _trafficNoticeDismissed = false;
        widget.repo.setLiveTrafficEnabled(value);
        setState(() {});
      },
      showStaysInLayers: trip.hotels.isNotEmpty ? _showHotelsOnMap : null,
      onToggleStaysInLayers: trip.hotels.isNotEmpty
          ? (val) => setState(() => _showHotelsOnMap = val)
          : null,
      nearbyCountInLayers: _nearbyPlaces().length,
      showNearbyInLayers: _showNearby,
      onToggleNearbyInLayers: _nearbyPlaces().isNotEmpty
          ? (val) => setState(() => _showNearby = val)
          : null,
      onMarkerTap: _handleMarkerTap,
    );
  }

  String _trafficStatusLabel() {
    if (!widget.repo.canToggleLiveTraffic) {
      return 'Traffic is unavailable on Satellite view.';
    }
    if (_travelMode != 'driving') {
      return 'Standard ETA · traffic applies to driving';
    }
    if (_loadingRoadRoute) {
      return 'Checking live traffic conditions…';
    }
    final traffic = _backendRoute?.traffic;
    if (traffic != null && traffic.status == 'live') {
      final delaySecs = traffic.delaySeconds;
      final delayNote = delaySecs != null && delaySecs >= 60
          ? ' · +${(delaySecs / 60).round()}m delay'
          : '';
      return 'Live traffic active$delayNote';
    }
    if (traffic != null && traffic.status == 'limited_coverage') {
      return 'Traffic sparse here · standard road ETA';
    }
    return 'Standard road ETA · live traffic offline';
  }

  void _showMapToolsSheet(ItineraryTrip trip, List<NearbyPlace> nearby) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: LakbayColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Map Layers & Tools',
                style: TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: LakbayColors.tealDeep,
                ),
              ),
              const SizedBox(height: 12),
              if (trip.hotels.isNotEmpty) ...[
                StatefulBuilder(
                  builder: (ctx, setSheetState) => SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(
                      Icons.hotel_outlined,
                      color: LakbayColors.tealDeep,
                    ),
                    title: const Text(
                      'Show stays',
                      style: TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                    subtitle: Text(
                      '${trip.hotels.length} ${trip.hotels.length == 1 ? 'stay' : 'stays'} in this trip',
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontSize: 12,
                        color: LakbayColors.textSecondary,
                      ),
                    ),
                    value: _showHotelsOnMap,
                    activeTrackColor: LakbayColors.primary,
                    onChanged: (val) {
                      setState(() => _showHotelsOnMap = val);
                      setSheetState(() {});
                    },
                  ),
                ),
                const SizedBox(height: 8),
              ],
              _buildQuickActionStrip(trip, nearby),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.share_location_rounded,
                  color: LakbayColors.tealDeep,
                ),
                title: const Text(
                  'Share route image',
                  style: TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                    color: LakbayColors.tealDeep,
                  ),
                ),
                subtitle: const Text(
                  'Preview a static snapshot of your stops',
                  style: TextStyle(
                    fontSize: 12,
                    color: LakbayColors.textSecondary,
                  ),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _showStaticRouteCardModal();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuickActionStrip(ItineraryTrip trip, List<NearbyPlace> nearby) {
    final crossings = _activeCrossings;
    String shortPort(String name) => name
        .split('(')
        .first
        .trim()
        .replaceFirst(RegExp(r'\s+(?:RoRo\s+)?(?:Wharf|Landing|Pier).*$'), '');

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          FilterChip(
            key: const ValueKey('desktop-traffic-toggle-chip'),
            avatar: Icon(
              Icons.traffic_rounded,
              size: 15,
              color: !widget.repo.canToggleLiveTraffic
                  ? LakbayColors.textSecondary
                  : widget.repo.showLiveTraffic
                      ? LakbayColors.primary
                      : LakbayColors.tealDeep,
            ),
            label: Text(
              'Traffic',
              style: TextStyle(
                fontFamily: 'FigGrotesk',
                fontWeight: FontWeight.w700,
                fontSize: 11.5,
                color: widget.repo.canToggleLiveTraffic
                    ? LakbayColors.tealDeep
                    : LakbayColors.textSecondary,
              ),
            ),
            selected: widget.repo.showLiveTraffic,
            showCheckmark: false,
            backgroundColor: Colors.white.withValues(alpha: 0.94),
            selectedColor: Colors.white,
            disabledColor: Colors.white.withValues(alpha: 0.72),
            visualDensity: VisualDensity.standard,
            tooltip: !widget.repo.canToggleLiveTraffic
                ? 'Traffic is unavailable on Satellite view.'
                : widget.repo.showLiveTraffic
                    ? 'Hide live traffic'
                    : 'Show live traffic',
            onSelected: widget.repo.canToggleLiveTraffic
                ? (value) {
                    _trafficNoticeDismissed = false;
                    widget.repo.setLiveTrafficEnabled(value);
                    setState(() {});
                  }
                : null,
          ),
          if (trip.effectiveBackendDestinationIds.length >= 2 ||
              trip.days.length >= 2) ...[
            const SizedBox(width: 8),
            Material(
              color: Colors.white.withValues(alpha: 0.94),
              borderRadius: BorderRadius.circular(18),
              elevation: 2,
              child: InkWell(
                onTap: _loadingRoadRoute ? null : _handleOptimizeOrder,
                borderRadius: BorderRadius.circular(18),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.alt_route_rounded,
                        color: LakbayColors.tealDeep,
                        size: 15,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        _loadingRoadRoute ? 'Routing...' : 'Optimize Order',
                        style: const TextStyle(
                          color: LakbayColors.tealDeep,
                          fontFamily: 'FigGrotesk',
                          fontWeight: FontWeight.w700,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
          if (nearby.isNotEmpty) ...[
            const SizedBox(width: 8),
            FilterChip(
              avatar: Icon(
                Icons.travel_explore_rounded,
                size: 15,
                color: _showNearby
                    ? LakbayColors.tealDeep
                    : LakbayColors.textSecondary,
              ),
              label: Text(
                'Nearby (${nearby.length})',
                style: const TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontWeight: FontWeight.w700,
                  fontSize: 11.5,
                  color: LakbayColors.tealDeep,
                ),
              ),
              selected: _showNearby,
              showCheckmark: false,
              backgroundColor: Colors.white.withValues(alpha: 0.94),
              selectedColor: Colors.white,
              visualDensity: VisualDensity.standard,
              tooltip: _showNearby
                  ? 'Hide other places near this trip'
                  : 'Show other places near this trip',
              onSelected: (value) => setState(() => _showNearby = value),
            ),
          ],
          if (_liveTracking && widget.repo.livePosition != null) ...[
            const SizedBox(width: 8),
            _LiveStatusChip(
              rerouting: _rerouting,
              remainingText: _remainingText(),
              accuracyMeters: widget.repo.livePosition!.accuracyMeters,
            ),
          ],
          if (crossings.isNotEmpty) ...[
            const SizedBox(width: 8),
            Builder(
              builder: (context) {
                final mins = crossings.fold<int>(
                  0,
                  (sum, c) => sum + c.crossingMinutes,
                );
                final label = crossings.length == 1
                    ? '${shortPort(crossings.first.boardPort)} → ${shortPort(crossings.first.landPort)} · ${mins}m'
                    : '${crossings.length} Crossings · ${mins}m';
                return Material(
                  color: const Color(0xFF1E88E5).withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(18),
                  elevation: 2,
                  child: InkWell(
                    onTap: () => _showSeaCrossingsSheet(crossings),
                    borderRadius: BorderRadius.circular(18),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.directions_boat_rounded,
                            color: Colors.white,
                            size: 14,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            label,
                            style: const TextStyle(
                              color: Colors.white,
                              fontFamily: 'FigGrotesk',
                              fontWeight: FontWeight.w700,
                              fontSize: 11.5,
                            ),
                          ),
                          const SizedBox(width: 2),
                          const Icon(
                            Icons.expand_more_rounded,
                            color: Colors.white70,
                            size: 14,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTravelModeDropdown({bool frosted = false}) {
    const modes = [
      ('driving', 'Private car', Icons.directions_car_filled_rounded),
      ('public_transport', 'Public transit', Icons.directions_bus_rounded),
      ('walking', 'Walking', Icons.directions_walk_rounded),
      ('cycling', 'Cycling', Icons.directions_bike_rounded),
    ];
    const shortLabels = {
      'driving': 'Car',
      'public_transport': 'Transit',
      'walking': 'Walk',
      'cycling': 'Bike',
    };
    final current = modes.firstWhere(
      (m) => m.$1 == _travelMode,
      orElse: () => modes.first,
    );
    final fgColor = frosted ? LakbayColors.tealDeep : Colors.white;
    return PopupMenuButton<String>(
      key: const ValueKey('travel-mode-dropdown'),
      tooltip: 'Change travel mode',
      initialValue: _travelMode,
      onSelected: _changeTravelMode,
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      itemBuilder: (_) => [
        for (final (mode, label, icon) in modes)
          PopupMenuItem<String>(
            value: mode,
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: mode == _travelMode
                      ? LakbayColors.primary
                      : LakbayColors.tealDeep,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontWeight: mode == _travelMode
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                ),
                if (mode == _travelMode)
                  const Icon(
                    Icons.check_rounded,
                    size: 16,
                    color: LakbayColors.primary,
                  ),
              ],
            ),
          ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: frosted
                ? LakbayColors.tealWash
                : Colors.white.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: frosted
                  ? LakbayColors.cardBorder
                  : Colors.white.withValues(alpha: 0.28),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(current.$3, size: 15, color: fgColor),
              const SizedBox(width: 5),
              Text(
                frosted ? (shortLabels[current.$1] ?? current.$2) : current.$2,
                style: TextStyle(
                  fontFamily: 'FigGrotesk',
                  color: fgColor,
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 16,
                color: frosted ? LakbayColors.textSecondary : Colors.white70,
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  Widget _buildTrafficToggleChip() {
    return FilterChip(
      key: const ValueKey('traffic-toggle-chip'),
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      showCheckmark: false,
      selected: widget.repo.showLiveTraffic,
      tooltip: !widget.repo.canToggleLiveTraffic
          ? 'Traffic is unavailable on Satellite view.'
          : widget.repo.showLiveTraffic
              ? 'Hide live traffic'
              : 'Show live traffic',
      label: const Text('Traffic'),
      avatar: const Icon(Icons.traffic_rounded, size: 15),
      onSelected: widget.repo.canToggleLiveTraffic
          ? (value) {
              _trafficNoticeDismissed = false;
              widget.repo.setLiveTrafficEnabled(value);
              setState(() {});
            }
          : null,
    );
  }

  Widget? _buildTrafficStatusPill() {
    if (!widget.repo.canToggleLiveTraffic) {
      return Container(
        key: const ValueKey('traffic-status-pill'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: LakbayColors.canvasBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: LakbayColors.cardBorder),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.layers_clear_rounded,
              size: 14,
              color: LakbayColors.textSecondary,
            ),
            SizedBox(width: 6),
            Flexible(
              child: Text(
                'Traffic is unavailable on Satellite view.',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: LakbayColors.textSecondary,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }
    if (!widget.repo.showLiveTraffic || _trafficNoticeDismissed) {
      return null;
    }

    late final Color bgColor;
    late final Color borderColor;
    late final Color fgColor;
    late final IconData icon;
    late final String label;

    if (_travelMode != 'driving') {
      bgColor = LakbayColors.tealDeep.withValues(alpha: 0.08);
      borderColor = LakbayColors.tealDeep.withValues(alpha: 0.22);
      fgColor = LakbayColors.tealDeep;
      icon = Icons.info_outline_rounded;
      label = 'Standard ETA · traffic applies to driving';
    } else if (_loadingRoadRoute) {
      bgColor = LakbayColors.tealDeep.withValues(alpha: 0.08);
      borderColor = LakbayColors.tealDeep.withValues(alpha: 0.22);
      fgColor = LakbayColors.tealDeep;
      icon = Icons.traffic_rounded;
      label = 'Checking live traffic conditions…';
    } else {
      final traffic = _backendRoute?.traffic;
      if (traffic != null && traffic.status == 'live') {
        final delaySecs = traffic.delaySeconds;
        final delayNote = delaySecs != null && delaySecs >= 60
            ? ' · +${(delaySecs / 60).round()}m delay'
            : '';
        bgColor = const Color(0xFF1B5E20).withValues(alpha: 0.10);
        borderColor = const Color(0xFF2E7D32).withValues(alpha: 0.28);
        fgColor = const Color(0xFF1B5E20);
        icon = Icons.traffic_rounded;
        label = 'Live traffic active$delayNote';
      } else if (traffic != null && traffic.status == 'limited_coverage') {
        bgColor = const Color(0xFFB45309).withValues(alpha: 0.10);
        borderColor = const Color(0xFFD97706).withValues(alpha: 0.30);
        fgColor = const Color(0xFF92400E);
        icon = Icons.info_outline_rounded;
        label = 'Traffic sparse here · standard road ETA';
      } else {
        bgColor = LakbayColors.tealDeep.withValues(alpha: 0.08);
        borderColor = LakbayColors.tealDeep.withValues(alpha: 0.22);
        fgColor = LakbayColors.tealDeep;
        icon = Icons.info_outline_rounded;
        label = 'Standard road ETA · live traffic offline';
      }
    }

    return Container(
      key: const ValueKey('traffic-status-pill'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: fgColor),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fgColor,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 4),
          InkWell(
            key: const ValueKey('dismiss-traffic-status-pill'),
            onTap: () => setState(() => _trafficNoticeDismissed = true),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Icon(Icons.close_rounded, size: 13, color: fgColor),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDayFilterStrip(ItineraryTrip trip) {
    final dayNumbers = <int>[
      for (final d in trip.days)
        if (!d.isContinuationDay) d.dayNumber,
    ];
    if (dayNumbers.isEmpty) return const SizedBox.shrink();

    Widget buildPill({
      required Key key,
      required bool selected,
      required Color activeColor,
      required String label,
      required VoidCallback onTap,
      Color? dotColor,
    }) {
      return Material(
        key: key,
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: selected
                  ? activeColor
                  : Colors.white.withValues(alpha: 0.96),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: selected
                    ? Colors.white.withValues(alpha: 0.9)
                    : activeColor.withValues(alpha: 0.45),
                width: selected ? 1.4 : 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.14),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (dotColor != null) ...[
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: selected ? Colors.white : dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontWeight: FontWeight.w700,
                    fontSize: 11.5,
                    color: selected ? Colors.white : LakbayColors.tealDeep,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          buildPill(
            key: const ValueKey('day-filter-all'),
            selected: _filteredDayNumber == null,
            activeColor: LakbayColors.tealDeep,
            label: 'All Days',
            onTap: () => _selectDayFilter(null),
          ),
          for (final dayNum in dayNumbers) ...[
            const SizedBox(width: 6),
            Builder(
              builder: (context) {
                final selected = _filteredDayNumber == dayNum;
                final dayColor = RouteTrail.colorForDay(
                  dayNum,
                  RouteTrailMode.road,
                );
                return buildPill(
                  key: ValueKey('day-filter-$dayNum'),
                  selected: selected,
                  activeColor: dayColor,
                  dotColor: dayColor,
                  label: 'Day $dayNum',
                  onTap: () => _selectDayFilter(selected ? null : dayNum),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActiveStopCallout(
    ({LakbayMapMarker marker, ItineraryDay? day, ItineraryStop? stop}) ctx,
  ) {
    final marker = ctx.marker;
    final stop = ctx.stop;
    final badgeColor = marker.isFerryPier
        ? const Color(0xFF1565C0)
        : marker.dayNumber != null
            ? RouteTrail.colorForDay(marker.dayNumber!, RouteTrailMode.road)
            : LakbayColors.tealDeep;
    final travelBits = <String>[
      if (stop?.time.isNotEmpty == true) stop!.time,
      if (stop?.travelFromPrevMinutes != null &&
          stop!.travelFromPrevMinutes! > 0)
        '${stop.travelFromPrevMinutes} min leg',
      if (stop?.travelFromPrevKm != null && stop!.travelFromPrevKm! > 0)
        '${stop.travelFromPrevKm!.toStringAsFixed(1)} km',
      if (stop?.isSeaCrossingFromPrev == true) 'Boat crossing',
    ];
    final subtitleText = travelBits.isNotEmpty
        ? travelBits.join(' • ')
        : (marker.subtitle?.isNotEmpty == true
            ? marker.subtitle!
            : 'Pinned trip stop');

    return Material(
      key: const ValueKey('active-stop-callout'),
      color: Colors.white.withValues(alpha: 0.96),
      borderRadius: BorderRadius.circular(16),
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: badgeColor,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                marker.badgeText.isNotEmpty ? marker.badgeText : 'PIN',
                style: const TextStyle(
                  color: Colors.white,
                  fontFamily: 'FigGrotesk',
                  fontWeight: FontWeight.w700,
                  fontSize: 10.5,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    marker.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                  Text(
                    subtitleText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      color: LakbayColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Focus stop',
              visualDensity: VisualDensity.standard,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              icon: const Icon(
                Icons.center_focus_strong_rounded,
                size: 18,
                color: LakbayColors.tealDeep,
              ),
              onPressed: () =>
                  _mapKey.currentState?.flyTo(marker.lat, marker.lng, zoom: 12.2),
            ),
            IconButton(
              tooltip: 'Dismiss stop card',
              visualDensity: VisualDensity.standard,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              icon: const Icon(
                Icons.close_rounded,
                size: 16,
                color: LakbayColors.textSecondary,
              ),
              onPressed: () => setState(() => _selectedMarkerId = null),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyMapCard() {
    return Container(
      key: const ValueKey('empty-route-state'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: LakbayColors.cardBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.14),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          const Icon(
            Icons.map_outlined,
            color: LakbayColors.tealDeep,
            size: 26,
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'No itinerary stops mapped yet',
                  style: TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    color: LakbayColors.tealDeep,
                  ),
                ),
                Text(
                  'Add stops to preview day routes and sea crossings.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: LakbayColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => _mapKey.currentState?.fitBounds(),
            child: const Text('Fit Davao'),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopSidebar(ItineraryTrip trip, Widget? trafficStatusPill) {
    final crossings = _activeCrossings;
    return Container(
      width: 360,
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(
          right: BorderSide(color: LakbayColors.cardBorder),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Route & Stop Timeline',
                        style: TextStyle(
                          fontFamily: 'FigGrotesk',
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          color: LakbayColors.tealDeep,
                        ),
                      ),
                    ),
                    _buildTrafficToggleChip(),
                  ],
                ),
                const SizedBox(height: 8),
                _buildDayFilterStrip(trip),
                if (trafficStatusPill != null) ...[
                  const SizedBox(height: 8),
                  trafficStatusPill,
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: trip.days.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Center(child: _buildEmptyMapCard()),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: trip.days.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final day = trip.days[index];
                      final isSelectedDay = index == _selectedDayIndex;
                      final dayColor = RouteTrail.colorForDay(
                        day.dayNumber,
                        RouteTrailMode.road,
                      );
                      final nonStayStops =
                          day.stops.where((s) => s.category != 'stay').toList();
                      return Container(
                        decoration: BoxDecoration(
                          color: isSelectedDay
                              ? dayColor.withValues(alpha: 0.06)
                              : LakbayColors.canvasBg,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isSelectedDay
                                ? dayColor
                                : LakbayColors.cardBorder,
                            width: isSelectedDay ? 1.5 : 1,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            InkWell(
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(14),
                              ),
                              onTap: () => _selectDayFilter(day.dayNumber),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  12,
                                  10,
                                  12,
                                  8,
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: dayColor,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        'DAY ${day.dayNumber}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 10.5,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        day.cityTitle.replaceFirst(
                                          RegExp(r'^Day \d+ • '),
                                          '',
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontFamily: 'FigGrotesk',
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Add stop to Day ${day.dayNumber}',
                                      visualDensity: VisualDensity.standard,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(),
                                      onPressed: () => _addStopFromMap(index),
                                      icon: const Icon(
                                        Icons.add_circle_outline_rounded,
                                        size: 18,
                                        color: LakbayColors.primary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (nonStayStops.isEmpty)
                              InkWell(
                                onTap: () => _focusStop(
                                  markerId: 'day_${day.dayNumber}',
                                  dayNumber: day.dayNumber,
                                  lat: day.lat,
                                  lng: day.lng,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    0,
                                    12,
                                    10,
                                  ),
                                  child: Text(
                                    day.summary,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: LakbayColors.textSecondary,
                                    ),
                                  ),
                                ),
                              )
                            else
                              for (int sIdx = 0; sIdx < nonStayStops.length; sIdx++)
                                Builder(
                                  builder: (context) {
                                    final stop = nonStayStops[sIdx];
                                    final markerId = 'stop_${day.dayNumber}_$sIdx';
                                    final isFocusedStop =
                                        _selectedMarkerId == markerId;
                                    return InkWell(
                                      onTap: () => _focusStop(
                                        markerId: markerId,
                                        dayNumber: day.dayNumber,
                                        lat: stop.lat,
                                        lng: stop.lng,
                                      ),
                                      child: Container(
                                        padding: const EdgeInsets.fromLTRB(
                                          12,
                                          6,
                                          12,
                                          8,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isFocusedStop
                                              ? dayColor.withValues(alpha: 0.14)
                                              : null,
                                          border: Border(
                                            top: BorderSide(
                                              color: LakbayColors.cardBorder
                                                  .withValues(alpha: 0.6),
                                            ),
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Container(
                                              width: 24,
                                              height: 24,
                                              alignment: Alignment.center,
                                              decoration: BoxDecoration(
                                                color: isFocusedStop
                                                    ? dayColor
                                                    : Colors.white,
                                                shape: BoxShape.circle,
                                                border: Border.all(
                                                  color: dayColor,
                                                ),
                                              ),
                                              child: Text(
                                                '${sIdx + 1}',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: isFocusedStop
                                                      ? Colors.white
                                                      : dayColor,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    stop.title,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontWeight: FontWeight.w600,
                                                      fontSize: 12.5,
                                                    ),
                                                  ),
                                                  Text(
                                                    [
                                                      if (stop.time.isNotEmpty)
                                                        stop.time,
                                                      if (stop.isSeaCrossingFromPrev)
                                                        'Ferry leg',
                                                      if (stop.travelFromPrevMinutes !=
                                                              null &&
                                                          stop.travelFromPrevMinutes! >
                                                              0)
                                                        '${stop.travelFromPrevMinutes}m travel',
                                                    ].join(' · '),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 11,
                                                      color: LakbayColors
                                                          .textSecondary,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            if (stop.isSeaCrossingFromPrev &&
                                                crossings.isNotEmpty)
                                              IconButton(
                                                tooltip: 'Ferry crossing details',
                                                visualDensity:
                                                    VisualDensity.standard,
                                                icon: const Icon(
                                                  Icons.directions_boat_rounded,
                                                  size: 16,
                                                  color: Color(0xFF1E88E5),
                                                ),
                                                onPressed: () =>
                                                    _showSeaCrossingsSheet(
                                                  crossings,
                                                ),
                                              ),
                                            if (sIdx > 0)
                                              IconButton(
                                                tooltip: 'Move stop earlier',
                                                visualDensity:
                                                    VisualDensity.standard,
                                                padding: EdgeInsets.zero,
                                                constraints:
                                                    const BoxConstraints(),
                                                onPressed: () =>
                                                    _shiftStopInDay(
                                                  index,
                                                  stop,
                                                  -1,
                                                ),
                                                icon: const Icon(
                                                  Icons.keyboard_arrow_up_rounded,
                                                  size: 17,
                                                  color: LakbayColors.textMuted,
                                                ),
                                              ),
                                            if (sIdx < nonStayStops.length - 1)
                                              IconButton(
                                                tooltip: 'Move stop later',
                                                visualDensity:
                                                    VisualDensity.standard,
                                                padding: EdgeInsets.zero,
                                                constraints:
                                                    const BoxConstraints(),
                                                onPressed: () =>
                                                    _shiftStopInDay(
                                                  index,
                                                  stop,
                                                  1,
                                                ),
                                                icon: const Icon(
                                                  Icons.keyboard_arrow_down_rounded,
                                                  size: 17,
                                                  color: LakbayColors.textMuted,
                                                ),
                                              ),
                                            IconButton(
                                              tooltip: 'Remove stop',
                                              visualDensity:
                                                  VisualDensity.standard,
                                              padding: EdgeInsets.zero,
                                              constraints:
                                                  const BoxConstraints(),
                                              onPressed: () =>
                                                  _removeStopFromMap(
                                                index,
                                                stop,
                                              ),
                                              icon: const Icon(
                                                Icons.close_rounded,
                                                size: 15,
                                                color: LakbayColors.textMuted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final trip = _activeTrip;
    final waypoints = trip.routeWaypoints;
    final nearby = _nearbyPlaces();
    final allMarkers = <LakbayMapMarker>[
      ..._nearbyMarkers(nearby),
      ..._buildMarkers(),
      ..._pierMarkers(),
    ];
    final (initLat, initLng, initZoom) = _initialCameraFrame(trip, waypoints);
    final activeCallout = _selectedMarkerId == null
        ? null
        : _activeStopContext(allMarkers, trip);
    final trafficStatusPill = _buildTrafficStatusPill();

    final isDesktop = MediaQuery.sizeOf(context).width >= 900;
    final hasComplexLegs = _activeCrossings.isNotEmpty ||
        (_backendRoute?.segments.any((s) => s.isSea) ?? false) ||
        allMarkers.any((m) => m.isFerryPier) ||
        trip.days.where((d) => !d.isContinuationDay).length > 1 ||
        (widget.repo.showLiveTraffic && widget.repo.canToggleLiveTraffic) ||
        _trailsForTrip(trip).trails.isNotEmpty;

    return Scaffold(
      appBar: !isDesktop
          ? null
          : AppBar(
              toolbarHeight: 52,
              backgroundColor: LakbayColors.tealDeep,
              foregroundColor: Colors.white,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    trip.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontWeight: FontWeight.w700,
                      fontSize: 15.5,
                    ),
                  ),
                  Text(
                    [
                      '${waypoints.length} ${waypoints.length == 1 ? 'stop' : 'stops'}',
                      RouteSummaryText.line(
                            route: _backendRoute,
                            stops: waypoints,
                            origin: widget.repo.routeOrigin,
                            mode: _travelMode,
                          ) ??
                          (_loadingRoadRoute
                              ? 'Finding route…'
                              : 'Set start point for distance'),
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ],
              ),
              actions: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: _buildTravelModeDropdown(),
                ),
                const SizedBox(width: 6),
                if (waypoints.isNotEmpty)
                  IconButton(
                    key: const ValueKey('fly-route-btn'),
                    tooltip: _isFlyingRoute
                        ? 'Pause route flyover'
                        : (_flyRoutePaused
                            ? 'Resume route flyover'
                            : 'Fly Route'),
                    onPressed: _toggleFlyRoute,
                    icon: Icon(
                      _isFlyingRoute
                          ? Icons.pause_rounded
                          : (_flyRoutePaused
                              ? Icons.play_arrow_rounded
                              : Icons.flight_takeoff_rounded),
                      color: Colors.white,
                    ),
                  ),
                if (_canReplayRoute && !_isFlyingRoute)
                  IconButton(
                    key: const ValueKey('replay-route-btn'),
                    tooltip: 'Replay route',
                    onPressed: _replayFlyRoute,
                    icon: const Icon(Icons.replay_rounded, color: Colors.white),
                  ),
                IconButton(
                  key: const ValueKey('toggle-hud-btn'),
                  tooltip: _hudHidden ? 'Show map controls' : 'Full map',
                  onPressed: () => setState(() => _hudHidden = !_hudHidden),
                  icon: Icon(
                    _hudHidden
                        ? Icons.fullscreen_exit_rounded
                        : Icons.fullscreen_rounded,
                    color: Colors.white,
                  ),
                ),
                IconButton(
                  tooltip: 'Map layers & tools',
                  onPressed: () => _showMapToolsSheet(trip, nearby),
                  icon: const Icon(Icons.tune_rounded, color: Colors.white),
                ),
              ],
            ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isDesktopLayout = constraints.maxWidth >= 900;
          final showLegend =
              (constraints.maxHeight >= 540 || isDesktopLayout) &&
                  hasComplexLegs;

          if (isDesktopLayout) {
            return Row(
              children: [
                _buildDesktopSidebar(trip, trafficStatusPill),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _buildMapWidget(
                        trip: trip,
                        waypoints: waypoints,
                        allMarkers: allMarkers,
                        initLat: initLat,
                        initLng: initLng,
                        initZoom: initZoom,
                        boundsPadding: const EdgeInsets.fromLTRB(48, 96, 64, 48),
                        controlsBottomOffset: 24,
                        showLegend: showLegend,
                      ),
                      Positioned(
                        top: 12,
                        left: 12,
                        right: 12,
                        child: _buildQuickActionStrip(trip, nearby),
                      ),
                      if (activeCallout != null)
                        Positioned(
                          left: 12,
                          bottom: 24,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 380),
                            child: _buildActiveStopCallout(activeCallout),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          }

          final safeTop = MediaQuery.paddingOf(context).top;
          final sheetPeek = constraints.maxHeight < 600 ? 0.24 : 0.18;
          final effectiveExtent = trip.days.isEmpty
              ? 0.0
              : _mobileSheetExtent.clamp(0.14, 0.78);
          final sheetHeight = constraints.maxHeight * effectiveExtent;
          final controlsBottomOffset = trip.days.isEmpty
              ? 124.0
              : (sheetHeight + 12.0)
                  .clamp(112.0, constraints.maxHeight * 0.62);
          final legendBottomOffset = trip.days.isEmpty
              ? null
              : (sheetHeight + 12.0)
                  .clamp(112.0, constraints.maxHeight * 0.62);
          final boundsPadding = EdgeInsets.fromLTRB(
            28,
            safeTop + 116,
            68,
            trip.days.isEmpty ? 128 : sheetHeight + 20,
          );

          return Stack(
            fit: StackFit.expand,
            children: [
              _buildMapWidget(
                trip: trip,
                waypoints: waypoints,
                allMarkers: allMarkers,
                initLat: initLat,
                initLng: initLng,
                initZoom: initZoom,
                boundsPadding: boundsPadding,
                controlsBottomOffset: controlsBottomOffset,
                legendBottomOffset: legendBottomOffset,
                showLegend: showLegend,
              ),
              if (!_hudHidden)
                Positioned(
                  top: safeTop + 8,
                  left: 12,
                  right: 12,
                  child: _buildMobileFloatingHeader(trip, waypoints, nearby),
                ),
              if (!_hudHidden && trip.days.isNotEmpty)
                Positioned(
                  top: safeTop + 70,
                  left: 12,
                  right: 12,
                  child: _buildDayFilterStrip(trip),
                ),
              if (_hudHidden)
                Positioned(
                  bottom: 16,
                  right: 14,
                  child: SafeArea(
                    child: Material(
                      color: LakbayColors.tealDeep.withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(24),
                      elevation: 4,
                      child: InkWell(
                        key: const ValueKey('show-hud-btn'),
                        onTap: () => setState(() => _hudHidden = false),
                        borderRadius: BorderRadius.circular(24),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.fullscreen_exit_rounded,
                                size: 16,
                                color: Colors.white,
                              ),
                              SizedBox(width: 6),
                              Text(
                                'Show controls',
                                style: TextStyle(
                                  fontFamily: 'FigGrotesk',
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              else if (trip.days.isEmpty)
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 14,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (trafficStatusPill != null) ...[
                        trafficStatusPill,
                        const SizedBox(height: 6),
                      ],
                      _buildEmptyMapCard(),
                    ],
                  ),
                )
              else
                NotificationListener<DraggableScrollableNotification>(
                  onNotification: (notification) {
                    if ((notification.extent - _mobileSheetExtent).abs() >
                        0.01) {
                      setState(() => _mobileSheetExtent = notification.extent);
                    }
                    return false;
                  },
                  child: DraggableScrollableSheet(
                    controller: _sheetController,
                    initialChildSize: sheetPeek,
                    minChildSize: 0.14,
                    maxChildSize: 0.78,
                    snap: true,
                    snapSizes: [sheetPeek, 0.42, 0.78],
                    builder: (context, scrollController) =>
                        _buildMobileItinerarySheet(
                      trip: trip,
                      scrollController: scrollController,
                      trafficStatusPill: trafficStatusPill,
                      activeCallout: activeCallout,
                      sheetPeek: sheetPeek,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildMobileFloatingHeader(
    ItineraryTrip trip,
    List<GeoPoint> waypoints,
    List<NearbyPlace> nearby,
  ) {
    // The mode pill already names the mode, so use the chip form (no mode name), but
    // always keep its qualifier: an estimate or straight line must say so.
    final routeChip = RouteSummaryText.chip(
      route: _backendRoute,
      stops: waypoints,
      origin: widget.repo.routeOrigin,
      mode: _travelMode,
    );
    final cleanRouteLine =
        routeChip == null ? null : '${routeChip.value} • ${routeChip.qualifier}';
    // Route line first and up to two lines, so a phone cuts the stop count, never the
    // qualifier.
    final meta = [
      if (cleanRouteLine != null && cleanRouteLine.isNotEmpty)
        cleanRouteLine
      else
        (_loadingRoadRoute ? 'Finding route…' : 'Set start point'),
      '${waypoints.length} ${waypoints.length == 1 ? 'stop' : 'stops'}',
    ].join(' · ');

    return Material(
      color: Colors.white.withValues(alpha: 0.94),
      elevation: 4,
      shadowColor: Colors.black.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(18),
      child: Container(
        height: 56,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: LakbayColors.cardBorder.withValues(alpha: 0.85),
          ),
        ),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Back',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(
                Icons.arrow_back_rounded,
                color: LakbayColors.tealDeep,
              ),
            ),
            Expanded(
              // The header is a fixed 56 px (the day strip sits under it), so the
              // title and two meta lines cap text scaling at 1.2 to stay inside it.
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.2,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      trip.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        color: LakbayColors.tealDeep,
                        height: 1.15,
                      ),
                    ),
                    Text(
                      meta,
                      key: const ValueKey('route-map-header-meta'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: LakbayColors.textSecondary,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 4),
            _buildTravelModeDropdown(frosted: true),
            PopupMenuButton<String>(
              key: const ValueKey('route-overflow-menu-btn'),
              tooltip: 'Trip map actions',
              color: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              constraints: const BoxConstraints(minWidth: 196),
              icon: const SizedBox(
                width: 48,
                height: 48,
                child: Icon(
                  Icons.more_horiz_rounded,
                  color: LakbayColors.tealDeep,
                ),
              ),
              onSelected: (action) {
                switch (action) {
                  case 'fly':
                    _toggleFlyRoute();
                    break;
                  case 'replay':
                    _replayFlyRoute();
                    break;
                  case 'optimize':
                    if (!_loadingRoadRoute) _handleOptimizeOrder();
                    break;
                  case 'hud':
                    setState(() => _hudHidden = !_hudHidden);
                    break;
                  case 'share':
                    _showStaticRouteCardModal();
                    break;
                }
              },
              itemBuilder: (_) => [
                if (waypoints.isNotEmpty)
                  PopupMenuItem<String>(
                    key: const ValueKey('fly-route-btn'),
                    value: 'fly',
                    child: Row(
                      children: [
                        Icon(
                          _isFlyingRoute
                              ? Icons.pause_rounded
                              : (_flyRoutePaused
                                  ? Icons.play_arrow_rounded
                                  : Icons.flight_takeoff_rounded),
                          size: 18,
                          color: LakbayColors.tealDeep,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          _isFlyingRoute
                              ? 'Pause flyover'
                              : (_flyRoutePaused
                                  ? 'Resume flyover'
                                  : 'Fly Route'),
                          style: const TextStyle(
                            fontFamily: 'FigGrotesk',
                            fontWeight: FontWeight.w600,
                            color: LakbayColors.tealDeep,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_canReplayRoute && !_isFlyingRoute)
                  const PopupMenuItem<String>(
                    key: ValueKey('replay-route-btn'),
                    value: 'replay',
                    child: Row(
                      children: [
                        Icon(
                          Icons.replay_rounded,
                          size: 18,
                          color: LakbayColors.tealDeep,
                        ),
                        SizedBox(width: 10),
                        Text(
                          'Replay Route',
                          style: TextStyle(
                            fontFamily: 'FigGrotesk',
                            fontWeight: FontWeight.w600,
                            color: LakbayColors.tealDeep,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (trip.effectiveBackendDestinationIds.length >= 2 ||
                    trip.days.length >= 2)
                  PopupMenuItem<String>(
                    value: 'optimize',
                    enabled: !_loadingRoadRoute,
                    child: Row(
                      children: [
                        const Icon(
                          Icons.alt_route_rounded,
                          size: 18,
                          color: LakbayColors.tealDeep,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          _loadingRoadRoute ? 'Routing…' : 'Optimize Order',
                          style: const TextStyle(
                            fontFamily: 'FigGrotesk',
                            fontWeight: FontWeight.w600,
                            color: LakbayColors.tealDeep,
                          ),
                        ),
                      ],
                    ),
                  ),
                const PopupMenuItem<String>(
                  key: ValueKey('toggle-hud-btn'),
                  value: 'hud',
                  child: Row(
                    children: [
                      Icon(
                        Icons.fullscreen_rounded,
                        size: 18,
                        color: LakbayColors.tealDeep,
                      ),
                      SizedBox(width: 10),
                      Text(
                        'Full map view',
                        style: TextStyle(
                          fontFamily: 'FigGrotesk',
                          fontWeight: FontWeight.w600,
                          color: LakbayColors.tealDeep,
                        ),
                      ),
                    ],
                  ),
                ),
                const PopupMenuItem<String>(
                  value: 'share',
                  child: Row(
                    children: [
                      Icon(
                        Icons.share_location_rounded,
                        size: 18,
                        color: LakbayColors.tealDeep,
                      ),
                      SizedBox(width: 10),
                      Text(
                        'Share route image',
                        style: TextStyle(
                          fontFamily: 'FigGrotesk',
                          fontWeight: FontWeight.w600,
                          color: LakbayColors.tealDeep,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileItinerarySheet({
    required ItineraryTrip trip,
    required ScrollController scrollController,
    required Widget? trafficStatusPill,
    required ({LakbayMapMarker marker, ItineraryDay? day, ItineraryStop? stop})?
        activeCallout,
    required double sheetPeek,
  }) {
    final safeIdx = _selectedDayIndex.clamp(0, trip.days.length - 1);
    final selectedDay = trip.days[safeIdx];
    final dayColor = RouteTrail.colorForDay(
      selectedDay.dayNumber,
      RouteTrailMode.road,
    );
    final nonStayStops =
        selectedDay.stops.where((s) => s.category != 'stay').toList();
    final crossings = _activeCrossings;
    final isExpanded = _mobileSheetExtent >= 0.30;
    final dayCleanTitle = selectedDay.cityTitle.replaceFirst(
      RegExp(r'^Day\s+\d+(?:\s*[•·\-:]\s*)?', caseSensitive: false),
      '',
    );

    final activeMarker = activeCallout?.marker;
    final activeStop = activeCallout?.stop;
    final activeBadgeColor = activeMarker == null
        ? dayColor
        : (activeMarker.isFerryPier
            ? const Color(0xFF1565C0)
            : activeMarker.dayNumber != null
                ? RouteTrail.colorForDay(
                    activeMarker.dayNumber!,
                    RouteTrailMode.road,
                  )
                : LakbayColors.tealDeep);
    final activeTravelBits = <String>[
      if (activeStop?.time.isNotEmpty == true) activeStop!.time,
      if (activeStop?.travelFromPrevMinutes != null &&
          activeStop!.travelFromPrevMinutes! > 0)
        '${activeStop.travelFromPrevMinutes} min leg',
      if (activeStop?.travelFromPrevKm != null &&
          activeStop!.travelFromPrevKm! > 0)
        '${activeStop.travelFromPrevKm!.toStringAsFixed(1)} km',
      if (activeStop?.isSeaCrossingFromPrev == true) 'Boat crossing',
    ];
    final activeSubtitle = activeTravelBits.isNotEmpty
        ? activeTravelBits.join(' · ')
        : (activeMarker?.subtitle?.isNotEmpty == true
            ? activeMarker!.subtitle!
            : 'Tap a stop below to focus it on the map');

    return Container(
      key: const ValueKey('route-itinerary-sheet'),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.98),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(color: LakbayColors.cardBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.16),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SingleChildScrollView(
        controller: scrollController,
        physics: const ClampingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Named for screen readers, which otherwise hear an unlabelled button.
            Semantics(
              button: true,
              label: isExpanded ? 'Show less of the stop list' : 'Show more of the stop list',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (!_sheetController.isAttached) return;
                  final target = isExpanded ? sheetPeek : 0.42;
                  _sheetController.animateTo(
                    target,
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Center(
                    child: Container(
                      width: 40,
                      height: 4.5,
                      decoration: BoxDecoration(
                        color: LakbayColors.cardBorder,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (activeMarker != null)
              Container(
                key: const ValueKey('active-stop-callout'),
                padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
                decoration: BoxDecoration(
                  color: LakbayColors.canvasBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: activeBadgeColor.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: activeBadgeColor,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        activeMarker.badgeText.isNotEmpty
                            ? activeMarker.badgeText
                            : 'PIN',
                        style: const TextStyle(
                          color: Colors.white,
                          fontFamily: 'FigGrotesk',
                          fontWeight: FontWeight.w700,
                          fontSize: 10.5,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            activeMarker.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'FigGrotesk',
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                              color: LakbayColors.tealDeep,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            activeSubtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: LakbayColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Focus stop',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      icon: const Icon(
                        Icons.center_focus_strong_rounded,
                        size: 20,
                        color: LakbayColors.tealDeep,
                      ),
                      onPressed: () => _mapKey.currentState?.flyTo(
                        activeMarker.lat,
                        activeMarker.lng,
                        zoom: 12.2,
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    dayCleanTitle.isNotEmpty
                        ? 'Day ${selectedDay.dayNumber} · $dayCleanTitle'
                        : 'Day ${selectedDay.dayNumber}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontWeight: FontWeight.w800,
                      fontSize: 14.5,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                ),
                if (selectedDay.wmoWeatherCode != null &&
                    selectedDay.tempCelsius != null) ...[
                  Image.asset(
                    'assets/png/weather/${selectedDay.wmoWeatherCode}.png',
                    width: 20,
                    height: 20,
                    errorBuilder: (_, _, _) => const Icon(
                      Icons.wb_sunny_rounded,
                      size: 16,
                      color: LakbayColors.cocoaOrange,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    formatTemperature(
                      selectedDay.tempCelsius,
                      widget.repo.temperatureUnit,
                    ),
                    style: const TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                ],
                IconButton(
                  tooltip: 'Add stop to Day ${selectedDay.dayNumber}',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  onPressed: () => _addStopFromMap(safeIdx),
                  icon: const Icon(
                    Icons.add_circle_outline_rounded,
                    size: 20,
                    color: LakbayColors.primary,
                  ),
                ),
                IconButton(
                  tooltip:
                      isExpanded ? 'Collapse route sheet' : 'Expand route sheet',
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  icon: Icon(
                    isExpanded
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.keyboard_arrow_up_rounded,
                    size: 22,
                    color: LakbayColors.tealDeep,
                  ),
                  onPressed: () {
                    if (_sheetController.isAttached) {
                      _sheetController.animateTo(
                        isExpanded ? sheetPeek : 0.42,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                      );
                    }
                  },
                ),
              ],
            ),
            if (trafficStatusPill != null) ...[
              const SizedBox(height: 6),
              trafficStatusPill,
            ],
            const SizedBox(height: 8),
            if (accessNoticeForDay(selectedDay) case final notice?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: AccessNoticePill(notice: notice),
              ),
            if (nonStayStops.isNotEmpty)
              SizedBox(
                height: 84,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: nonStayStops.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, sIdx) {
                    final stop = nonStayStops[sIdx];
                    final markerId = 'stop_${selectedDay.dayNumber}_$sIdx';
                    final focused = _selectedMarkerId == markerId;
                    return InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => _focusStop(
                        markerId: markerId,
                        dayNumber: selectedDay.dayNumber,
                        lat: stop.lat,
                        lng: stop.lng,
                      ),
                      child: Container(
                        width: 210,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: focused
                              ? dayColor.withValues(alpha: 0.12)
                              : LakbayColors.canvasBg,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: focused ? dayColor : LakbayColors.cardBorder,
                            width: focused ? 1.5 : 1,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  radius: 10,
                                  backgroundColor: dayColor,
                                  child: Text(
                                    '${sIdx + 1}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    stop.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: 'FigGrotesk',
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12.5,
                                      color: LakbayColors.tealDeep,
                                    ),
                                  ),
                                ),
                                if (stop.isSeaCrossingFromPrev &&
                                    crossings.isNotEmpty)
                                  InkWell(
                                    onTap: () =>
                                        _showSeaCrossingsSheet(crossings),
                                    child: const Icon(
                                      Icons.directions_boat_rounded,
                                      size: 15,
                                      color: Color(0xFF1E88E5),
                                    ),
                                  ),
                              ],
                            ),
                            const Spacer(),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    [
                                      if (stop.time.isNotEmpty &&
                                          stop.time != 'Time unconfirmed')
                                        stop.time,
                                      if (stop.travelFromPrevMinutes != null &&
                                          stop.travelFromPrevMinutes! > 0)
                                        '${stop.travelFromPrevMinutes}m leg',
                                      if (stop.travelFromPrevKm != null &&
                                          stop.travelFromPrevKm! > 0)
                                        '${stop.travelFromPrevKm!.toStringAsFixed(1)} km',
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: LakbayColors.textSecondary,
                                    ),
                                  ),
                                ),
                                if (sIdx > 0)
                                  InkWell(
                                    onTap: () =>
                                        _shiftStopInDay(safeIdx, stop, -1),
                                    child: const Padding(
                                      padding: EdgeInsets.all(2),
                                      child: Icon(
                                        Icons.chevron_left_rounded,
                                        size: 16,
                                        color: LakbayColors.textMuted,
                                      ),
                                    ),
                                  ),
                                if (sIdx < nonStayStops.length - 1)
                                  InkWell(
                                    onTap: () =>
                                        _shiftStopInDay(safeIdx, stop, 1),
                                    child: const Padding(
                                      padding: EdgeInsets.all(2),
                                      child: Icon(
                                        Icons.chevron_right_rounded,
                                        size: 16,
                                        color: LakbayColors.textMuted,
                                      ),
                                    ),
                                  ),
                                InkWell(
                                  onTap: () => _removeStopFromMap(safeIdx, stop),
                                  child: const Padding(
                                    padding: EdgeInsets.all(2),
                                    child: Icon(
                                      Icons.close_rounded,
                                      size: 15,
                                      color: LakbayColors.textMuted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            if (selectedDay.summary.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                selectedDay.summary,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: LakbayColors.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Boat leg summary: pier names, vessel, time, and whether data is verified.
class _SeaCrossingCard extends StatelessWidget {
  const _SeaCrossingCard({required this.crossing});

  final SeaCrossingInfo crossing;

  @override
  Widget build(BuildContext context) {
    final fare = crossing.fareVehicle ?? crossing.farePassenger;
    final details = [
      '${crossing.crossingMinutes} min crossing',
      if (crossing.typicalWaitMinutes > 0)
        '~${crossing.typicalWaitMinutes} min wait',
      if (fare != null)
        '₱${fare.toStringAsFixed(0)}${crossing.fareVehicle != null ? '/vehicle' : '/person'}',
      if (!crossing.allowsPrivateVehicle) 'no vehicles',
    ].join(' · ');
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF1E88E5), width: 1.2),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 6),
        ],
      ),
      child: Row(
        children: [
          const Icon(
            Icons.directions_boat_rounded,
            color: Color(0xFF1E88E5),
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${crossing.vesselLabel}: ${crossing.boardPort} → ${crossing.landPort}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  crossing.verified
                      ? details
                      : '$details · schedule not yet verified',
                  style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveStatusChip extends StatelessWidget {
  const _LiveStatusChip({
    required this.rerouting,
    required this.remainingText,
    required this.accuracyMeters,
  });

  final bool rerouting;
  final String? remainingText;
  final double accuracyMeters;

  @override
  Widget build(BuildContext context) {
    final label = rerouting
        ? 'Off route — finding a new route…'
        : remainingText ?? 'Live location on';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            rerouting ? Icons.alt_route_rounded : Icons.gps_fixed_rounded,
            size: 16,
            color: accuracyMeters <= 50
                ? const Color(0xFF4CAF50)
                : Colors.amber,
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontFamily: 'FigGrotesk',
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }
}
