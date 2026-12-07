import '../core/day_labels.dart';
import '../core/lakbay_motion.dart';
import '../core/trip_share_text.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../models/travel_models.dart';
import '../models/weather_models.dart';
import '../services/mapbox_service.dart';
import '../services/route_summary.dart';
import '../services/travel_repository.dart';
import '../services/trip_itinerary_controller.dart';
import '../theme/lakbay_theme.dart';
import '../widgets/lakbay_destination_media.dart';
import '../widgets/lakbay_mapbox_widget.dart';
import '../widgets/planner/ai_refine_diff_sheet.dart';
import '../widgets/planner/catalog_stop_picker_sheet.dart';
import '../widgets/planner/itinerary_stop_card.dart';
import '../widgets/planner/stop_editor_sheet.dart';
import '../widgets/planner/trip_timeline_drawer.dart';
import '../widgets/weather_forecast_card.dart';
import '../widgets/route_trail.dart';
import '../widgets/trip/commuter_route_guide_card.dart';
import '../widgets/lakbay_image.dart';
import '../widgets/trip/trip_hero_actions.dart';
import '../widgets/trip/trip_kpi_strip.dart';
import '../widgets/trip_management_sheets.dart';
import 'trip_route_map_screen.dart';
import '../services/access_notices.dart';
import '../widgets/access_notice_card.dart';
import '../widgets/destination_memories_gallery.dart';
import 'memories_screen.dart';
import 'commute_directions_screen.dart';
import '../widgets/min_tap_height.dart';

class TripDetailScreen extends StatefulWidget {
  final ItineraryTrip trip;
  final TravelRepository repo;
  final String? initialManagementSheet; // 'collaborate' | 'budget'

  const TripDetailScreen({
    super.key,
    required this.trip,
    required this.repo,
    this.initialManagementSheet,
  });

  @override
  State<TripDetailScreen> createState() => _TripDetailScreenState();
}

class _TripDetailScreenState extends State<TripDetailScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final Set<int> _collapsedDays = <int>{};
  ItineraryTrip? _liveTrip;
  int _liveTripGeneration = 0;
  bool _loadingLive = false;
  bool _loadingWeather = false;
  WeatherForecastBundle? _detailedWeather;
  bool _isRefining = false;
  late String _selectedTravelMode =
      widget.trip.preferredTravelMode ?? widget.repo.preferredTravelMode;
  BackendRouteResult? _route;
  List<String> _routeWarnings = const [];
  bool _updatingStatus = false;
  final GlobalKey<LakbayMapboxMapState> _desktopMapKey =
      GlobalKey<LakbayMapboxMapState>();
  int? _focusedDayNumber;
  String? _focusedMarkerId;

  ItineraryTrip get _activeTrip {
    final savedMatch = widget.repo.savedTrips
        .where((t) => t.id == (_liveTrip?.id ?? widget.trip.id))
        .firstOrNull;
    return _liveTrip ?? savedMatch ?? widget.trip;
  }

  @override
  void didUpdateWidget(covariant TripDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trip.id != widget.trip.id ||
        oldWidget.trip.daysCount != widget.trip.daysCount) {
      _liveTrip = null;
      _liveTripGeneration++;
      _loadLiveDetails();
      _loadDetailedWeather();
    }
  }

  /// The real route for the current mode, from where the traveler is.
  Future<void> _loadRoute() async {
    final route = await widget.repo.fetchRoadRouteForTrip(
      _activeTrip,
      travelMode: _selectedTravelMode,
    );
    if (!mounted || route == null) return;
    setState(() {
      _route = route;
      _liveTrip = widget.repo.applyRouteToTrip(
        _activeTrip,
        route,
        travelMode: _selectedTravelMode,
      );
    });
  }

  List<String> _derivePackingChecklist(ItineraryTrip trip) {
    final items = <String>{};
    if (trip.whatToBring != null && trip.whatToBring!.trim().isNotEmpty) {
      for (final raw in trip.whatToBring!.split(RegExp(r'[,;\n]'))) {
        final clean = raw.trim();
        if (clean.isNotEmpty) items.add(clean);
      }
    }
    // Weather-based items only when real weather has been loaded for the trip
    // (avgTemp is empty until then); otherwise only the catalog's own list.
    final weatherCode = trip.wmoWeatherCode;
    if (trip.avgTemp.trim().isNotEmpty && weatherCode != null) {
      if (weatherCode >= 51 ||
          trip.avgTemp.toLowerCase().contains('rain') ||
          trip.avgTemp.toLowerCase().contains('shower')) {
        items.addAll(['Compact Umbrella / Rain Poncho', 'Dry Bag for Electronics']);
      } else {
        items.addAll(['SPF50+ Sunscreen & Shades', 'Refillable Water Bottle']);
      }
    }
    return items.take(8).toList();
  }

  Future<void> _handleOptimizeRoute() async {
    setState(() => _isRefining = true);
    final updated = await widget.repo.optimizeStopsForTrip(
      _activeTrip,
      travelMode: _selectedTravelMode,
    );
    var nextWarnings = updated.routeWarnings;
    if (updated.routeSegments.isEmpty) {
      final routeRes = await widget.repo.fetchRoadRouteForTrip(
        updated,
        optimize: true,
        travelMode: _selectedTravelMode,
      );
      if (routeRes != null && routeRes.warnings.isNotEmpty) {
        nextWarnings = {...nextWarnings, ...routeRes.warnings}.toList();
      }
    }
    if (!mounted) return;
    setState(() {
      _liveTrip = updated;
      _routeWarnings = nextWarnings;
      _isRefining = false;
    });
    final msg = updated.optimizationSummary?.savingsHeadline ??
        'Route order optimized across Davao Region stops!';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: LakbayColors.tealDeep,
      ),
    );
  }

  Future<void> _handleAddDayReplan() async {
    if (_isRefining) return;
    final nextDays = (_activeTrip.daysCount + 1).clamp(1, 14);
    setState(() => _isRefining = true);
    final updated = await widget.repo.replanTripWithSettings(
      _activeTrip,
      daysCount: nextDays,
      travelMode: _selectedTravelMode,
    );
    if (!mounted) return;
    setState(() {
      _liveTrip = updated;
      _routeWarnings = updated.routeWarnings;
      _isRefining = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Re-planned to ${updated.daysCount} days to balance daily hours.',
        ),
        backgroundColor: LakbayColors.tealDeep,
      ),
    );
  }

  Future<void> _changeTravelMode(String mode) async {
    setState(() {
      _selectedTravelMode = mode;
      _isRefining = true;
    });
    widget.repo.setPreferredTravelMode(mode);
    final routeRes = await widget.repo.fetchRoadRouteForTrip(
      _activeTrip,
      travelMode: mode,
    );
    if (!mounted) return;
    setState(() {
      _route = routeRes;
      if (routeRes != null) {
        _liveTrip = widget.repo.applyRouteToTrip(
          _activeTrip,
          routeRes,
          travelMode: mode,
        );
      }
      _routeWarnings = routeRes?.warnings ?? const [];
      _isRefining = false;
    });
  }

  Future<void> _handleAiRefine(String instruction) async {
    final previous = _activeTrip;
    final refined = await AiRefineDiffSheet.show(
      context,
      repo: widget.repo,
      trip: previous,
      initialInstruction: instruction,
    );
    if (refined == null || !mounted) return;
    await _applyItineraryMutation(
      refined,
      undoLabel: 'Applied AI refinement.',
      previousTrip: previous,
    );
  }

  Future<void> _applyItineraryMutation(
    ItineraryTrip nextTrip, {
    bool refreshRoute = true,
    String? undoLabel,
    ItineraryTrip? previousTrip,
  }) async {
    setState(() => _liveTrip = nextTrip);
    final result = await widget.repo.persistTripItinerary(nextTrip);
    if (refreshRoute && mounted) {
      _loadRoute();
    }
    if (!mounted) return;
    if (undoLabel != null && previousTrip != null) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(undoLabel),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => _applyItineraryMutation(
              previousTrip,
              refreshRoute: refreshRoute,
            ),
          ),
        ),
      );
    } else if (result.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.error!)),
      );
    }
  }

  Future<void> _showAddStopDialog(int dayIndex) async {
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
    final nextTrip = TripItineraryController.addStop(
      previous,
      dayIndex: dayIndex,
      stop: stop,
    );
    await _applyItineraryMutation(
      nextTrip,
      undoLabel: 'Added "${stop.title}" to Day ${day.dayNumber}.',
      previousTrip: previous,
    );
  }

  Future<void> _editStop(int dayIndex, int stopIndex) async {
    final day = _activeTrip.days[dayIndex];
    final stop = day.stops[stopIndex];
    final updated = await StopEditorSheet.show(
      context,
      stop: stop,
      currentDayIndex: dayIndex,
      totalDays: _activeTrip.days.length,
      onMoveToDay: (targetDayIdx, editedStop) => _moveStopToDay(
        fromDayIndex: dayIndex,
        stopIndex: stopIndex,
        toDayIndex: targetDayIdx,
        editedStop: editedStop,
      ),
    );
    if (updated == null || !mounted) return;
    final previous = _activeTrip;
    final nextTrip = TripItineraryController.updateStop(
      previous,
      dayIndex: dayIndex,
      stopIndex: stopIndex,
      updatedStop: updated,
    );
    await _applyItineraryMutation(nextTrip, previousTrip: previous);
  }

  void _moveStopToDay({
    required int fromDayIndex,
    required int stopIndex,
    required int toDayIndex,
    ItineraryStop? editedStop,
  }) {
    final previous = _activeTrip;
    // Edits made in the sheet before picking a day go with the stop, in the same undo.
    final edited = editedStop == null
        ? previous
        : TripItineraryController.updateStop(
            previous,
            dayIndex: fromDayIndex,
            stopIndex: stopIndex,
            updatedStop: editedStop,
          );
    final stopTitle = edited.days[fromDayIndex].stops[stopIndex].title;
    final nextTrip = TripItineraryController.moveStopToDay(
      edited,
      fromDayIndex: fromDayIndex,
      stopIndex: stopIndex,
      toDayIndex: toDayIndex,
    );
    _applyItineraryMutation(
      nextTrip,
      undoLabel: 'Moved "$stopTitle" to Day ${toDayIndex + 1}.',
      previousTrip: previous,
    );
  }

  void _reorderStop(int dayIndex, int oldIndex, int newIndex) {
    final previous = _activeTrip;
    final nextTrip = TripItineraryController.reorderStopInDay(
      previous,
      dayIndex: dayIndex,
      oldIndex: oldIndex,
      newIndex: newIndex,
    );
    if (identical(nextTrip, previous)) return;
    _applyItineraryMutation(nextTrip, previousTrip: previous);
  }

  void _toggleStopPin(int dayIndex, int stopIndex) {
    final previous = _activeTrip;
    final nextTrip = TripItineraryController.toggleStopPin(
      previous,
      dayIndex: dayIndex,
      stopIndex: stopIndex,
    );
    _applyItineraryMutation(nextTrip, refreshRoute: false);
  }

  void _removeStop(int dayIndex, int stopIndex) {
    final previous = _activeTrip;
    final stopTitle = previous.days[dayIndex].stops[stopIndex].title;
    final nextTrip = TripItineraryController.removeStop(
      previous,
      dayIndex: dayIndex,
      stopIndex: stopIndex,
    );
    _applyItineraryMutation(
      nextTrip,
      undoLabel: 'Removed "$stopTitle".',
      previousTrip: previous,
    );
  }

  void _toggleChecklistItem(String itemId, String label) {
    final nextTrip = TripItineraryController.toggleChecklistItem(
      _activeTrip,
      itemId: itemId,
      fallbackLabel: label,
      fallbackCategory: 'Packing',
    );
    setState(() => _liveTrip = nextTrip);
    widget.repo.persistTripChecklist(nextTrip);
  }

  Future<void> _showAddChecklistItemDialog() async {
    final ctrl = TextEditingController();
    final added = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Packing Item'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'e.g. Dry bag, Power bank',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (added == null || added.isEmpty || !mounted) return;
    final nextTrip = TripItineraryController.addChecklistItem(
      _activeTrip,
      label: added,
      category: 'Packing',
    );
    setState(() => _liveTrip = nextTrip);
    widget.repo.persistTripChecklist(nextTrip);
  }

  @override
  void initState() {
    super.initState();
    // Opens on Overview first for immediate dates, weather, budget, and route context.
    _tabController = TabController(length: 3, vsync: this, initialIndex: 0);
    _loadLiveDetails();
    _loadRoute();
    _loadDetailedWeather();
    final targetSheet = widget.initialManagementSheet;
    if (targetSheet != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (targetSheet == 'collaborate') {
          showTripCollaborationSheet(
            context,
            repo: widget.repo,
            trip: _activeTrip,
          );
        } else if (targetSheet == 'budget') {
          showTripBudgetAndPdfSheet(
            context,
            repo: widget.repo,
            trip: _activeTrip,
          );
        }
      });
    }
  }

  ItineraryTrip _applyWeatherBundleToTrip(
    ItineraryTrip trip,
    WeatherForecastBundle res,
  ) {
    final start = trip.startDate;
    var nextDays = trip.days;
    if (start != null && res.days.isNotEmpty) {
      nextDays = nextDays.map((d) {
        final targetDate = DateTime(
          start.year,
          start.month,
          start.day + (d.dayNumber - 1),
        );
        final matched = res.days.where((f) => f.date == targetDate).firstOrNull;
        if (matched == null) return d.copyWith(clearWeather: true);
        return d.copyWith(
          tempCelsius: matched.tempAvgC.round(),
          wmoWeatherCode: matched.wmoCode,
        );
      }).toList();
    }
    final cur = res.current;
    final avgLabel = cur != null
        ? '${formatTemperature(cur.tempC, widget.repo.temperatureUnit)}${cur.condition.isEmpty ? '' : ' • ${cur.condition}'}'
        : null;
    return trip.copyWith(
      avgTemp: trip.avgTemp.trim().isNotEmpty ? null : avgLabel,
      avgTempC: trip.avgTempC ?? cur?.tempC,
      weatherCondition: trip.weatherCondition ?? cur?.condition,
      wmoWeatherCode: trip.wmoWeatherCode ?? cur?.wmoCode,
      days: nextDays,
    );
  }

  Future<void> _loadDetailedWeather() async {
    if (_loadingWeather) return;
    setState(() => _loadingWeather = true);
    final res = await widget.repo.fetchDetailedWeather(
      lat: _activeTrip.centerLat,
      lng: _activeTrip.centerLng,
      days: 16,
    );
    if (!mounted) return;
    var nextTrip = _activeTrip;
    if (res != null) {
      nextTrip = _applyWeatherBundleToTrip(nextTrip, res);
    }
    setState(() {
      _detailedWeather = res;
      _liveTrip = nextTrip;
      _loadingWeather = false;
    });
  }

  Future<void> _loadLiveDetails() async {
    if (_loadingLive) return;
    _loadingLive = true;
    final gen = _liveTripGeneration;
    try {
      final base = _activeTrip;
      final needsRoute = base.effectiveBackendDestinationIds.isNotEmpty &&
          (base.routeSegments.isEmpty || base.routeDurationMinutes == null);
      final liveFuture = widget.repo.loadLiveDetailsForTrip(base);
      final routeFuture = needsRoute
          ? widget.repo.fetchRoadRouteForTrip(
              base,
              travelMode: _selectedTravelMode,
            )
          : Future<BackendRouteResult?>.value(null);
      var enriched = await liveFuture;
      final road = await routeFuture;
      if (road != null) {
        enriched = widget.repo.applyRouteToTrip(
          enriched,
          road,
          travelMode: _selectedTravelMode,
        );
      }
      if (!mounted) return;
      // Preserve newer dates/weather if the traveler changed trip dates while awaiting.
      if (gen != _liveTripGeneration) {
        enriched = enriched.copyWith(
          startDate: _activeTrip.startDate,
          endDate: _activeTrip.endDate,
          days: _activeTrip.days,
          avgTemp: _activeTrip.avgTemp,
          avgTempC: _activeTrip.avgTempC,
          weatherCondition: _activeTrip.weatherCondition,
          wmoWeatherCode: _activeTrip.wmoWeatherCode,
        );
      }
      setState(() {
        _liveTrip = enriched;
        if (road != null) _route = road;
        if (road != null && road.warnings.isNotEmpty) {
          _routeWarnings = road.warnings;
        }
        _loadingLive = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _loadingLive = false);
      } else {
        _loadingLive = false;
      }
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  String _transitSprite(TransportMode mode) {
    switch (mode) {
      case TransportMode.flight:
        return 'assets/map_sprites/means-plane.png';
      case TransportMode.ferry:
        return 'assets/map_sprites/means-boat.png';
      case TransportMode.bus:
        return 'assets/map_sprites/means-bus.png';
      case TransportMode.train:
        return 'assets/map_sprites/means-train.png';
      case TransportMode.car:
        return 'assets/map_sprites/means-car.png';
    }
  }

  void _openTripPhotos() => showTripPhotos(
        context,
        TripPhoto.collect(_activeTrip, widget.repo.catalogPlaceForStop),
      );

  void _openFullRouteMap({int? dayIndex, String? stopId}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TripRouteMapScreen(
          trip: _activeTrip,
          repo: widget.repo,
          initialDayIndex: dayIndex,
          initialStopId: stopId,
        ),
      ),
    );
  }

  List<SeaCrossingInfo> _effectiveCrossings(ItineraryTrip trip) {
    final routeCrossings = _route?.seaCrossings ?? const <SeaCrossingInfo>[];
    return routeCrossings.isNotEmpty ? routeCrossings : trip.seaCrossings;
  }

  List<LakbayMapMarker> _pierMarkersForTrip(ItineraryTrip trip) {
    final markers = <LakbayMapMarker>[];
    final seen = <String>{};
    for (final crossing in _effectiveCrossings(trip)) {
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

  List<LakbayMapMarker> _buildTripMapMarkers(
    ItineraryTrip trip, {
    int? activeDayNumber,
  }) {
    final stopMarkers = <LakbayMapMarker>[];
    for (final day in trip.days) {
      if (day.isContinuationDay) continue;
      final media = widget.repo.resolveDayMarkerMedia(trip, day);
      final dayStops = day.stops.where((s) => s.category != 'stay').toList();
      if (dayStops.isNotEmpty) {
        for (var sIdx = 0; sIdx < dayStops.length; sIdx++) {
          final stop = dayStops[sIdx];
          final badge = dayStops.length == 1
              ? 'D${day.dayNumber}'
              : 'D${day.dayNumber}.${sIdx + 1}';
          stopMarkers.add(
            LakbayMapMarker(
              id: 'stop_${day.dayNumber}_$sIdx',
              lat: stop.lat,
              lng: stop.lng,
              badgeText: badge,
              title: stop.title,
              subtitle: stop.description.isNotEmpty
                  ? stop.description
                  : day.cityTitle,
              imageUrl: media.imageUrl,
              imageAsset: media.imageAsset,
              dayNumber: day.dayNumber,
            ),
          );
        }
      } else {
        stopMarkers.add(
          LakbayMapMarker(
            id: 'day_${day.dayNumber}',
            lat: day.lat,
            lng: day.lng,
            badgeText: 'D${day.dayNumber}',
            title: day.cityTitle,
            subtitle: day.summary,
            imageUrl: media.imageUrl,
            imageAsset: media.imageAsset,
            dayNumber: day.dayNumber,
          ),
        );
      }
    }
    final defaultActiveDay = activeDayNumber ??
        (trip.days.isNotEmpty ? trip.days.first.dayNumber : null);
    return [
      for (var i = 0; i < stopMarkers.length; i++)
        LakbayMapMarker(
          id: stopMarkers[i].id,
          lat: stopMarkers[i].lat,
          lng: stopMarkers[i].lng,
          badgeText: stopMarkers[i].badgeText,
          title: stopMarkers[i].title,
          subtitle: stopMarkers[i].subtitle,
          imageUrl: stopMarkers[i].imageUrl,
          imageAsset: stopMarkers[i].imageAsset,
          dayNumber: stopMarkers[i].dayNumber,
          isPrimary: defaultActiveDay != null
              ? stopMarkers[i].dayNumber == defaultActiveDay
              : i == 0,
          isOrigin: i == 0,
          isDestination: i == stopMarkers.length - 1,
        ),
      ..._pierMarkersForTrip(trip),
      if (widget.repo.originLat != null && widget.repo.originLng != null)
        LakbayMapMarker(
          id: 'user_gps',
          lat: widget.repo.originLat!,
          lng: widget.repo.originLng!,
          title: 'You (${widget.repo.effectiveOriginLabel})',
          isUserLocation: true,
        ),
    ];
  }

  (double lat, double lng, double zoom) _overviewCameraFrame(
    ItineraryTrip trip,
  ) {
    final segments = _route != null && _route!.segments.isNotEmpty
        ? _route!.segments
        : trip.routeSegments;
    final originLat = widget.repo.originLat;
    final originLng = widget.repo.originLng;
    final waypoints = trip.routeWaypoints;
    final hasNearbyOrigin = originLat != null &&
        originLng != null &&
        (waypoints.isEmpty ||
            waypoints.any(
              (p) =>
                  MapboxService.haversineKm(
                    p.lat,
                    p.lng,
                    originLat,
                    originLng,
                  ) <=
                  120.0,
            ));
    final previewBoundsPts = <GeoPoint>[
      ...waypoints,
      for (final seg in segments) ...seg.points,
      if (hasNearbyOrigin) GeoPoint(lat: originLat, lng: originLng),
    ];
    if (previewBoundsPts.isEmpty) {
      return (trip.centerLat, trip.centerLng, 8.4);
    }
    return MapboxService.computeBoundsCenterAndZoom(previewBoundsPts);
  }

  void _filterDesktopDay(ItineraryTrip trip, int? dayNumber) {
    setState(() {
      _focusedDayNumber = dayNumber;
      if (dayNumber != null) {
        final day =
            trip.days.where((d) => d.dayNumber == dayNumber).firstOrNull;
        final nonStay =
            day?.stops.where((s) => s.category != 'stay').toList() ?? const [];
        _focusedMarkerId = nonStay.isNotEmpty
            ? 'stop_${dayNumber}_0'
            : 'day_$dayNumber';
      }
    });
    if (dayNumber == null) {
      _desktopMapKey.currentState?.fitBounds();
      return;
    }
    final pts = <GeoPoint>[
      for (final d in trip.days)
        if (d.dayNumber == dayNumber)
          ...(d.stops.where((s) => s.category != 'stay').isNotEmpty
              ? [
                  for (final s in d.stops.where((s) => s.category != 'stay'))
                    GeoPoint(lat: s.lat, lng: s.lng),
                ]
              : [GeoPoint(lat: d.lat, lng: d.lng)]),
    ];
    _desktopMapKey.currentState?.seekTrailToDay(dayNumber);
    if (pts.isNotEmpty) {
      _desktopMapKey.currentState?.fitBounds(points: pts);
    }
  }

  void _focusOnMapStop({
    required int dayIndex,
    required int dayNumber,
    required String? markerId,
    required double lat,
    required double lng,
  }) {
    final isDesktop = MediaQuery.sizeOf(context).width >= 960;
    if (!isDesktop) {
      _openFullRouteMap(dayIndex: dayIndex, stopId: markerId);
      return;
    }
    setState(() {
      _focusedDayNumber = dayNumber;
      _focusedMarkerId = markerId;
    });
    _desktopMapKey.currentState?.seekTrailToDay(dayNumber);
    _desktopMapKey.currentState?.flyTo(lat, lng, zoom: 11.8);
  }

  Widget _buildDesktopRightMapPane(ItineraryTrip trip) {
    final waypoints = trip.routeWaypoints;
    final segments = _route != null && _route!.segments.isNotEmpty
        ? _route!.segments
        : trip.routeSegments;
    final markers = _buildTripMapMarkers(
      trip,
      activeDayNumber: _focusedDayNumber,
    );
    final (lat, lng, zoom) = _overviewCameraFrame(trip);
    final dayNumbers = <int>[
      for (final d in trip.days)
        if (!d.isContinuationDay) d.dayNumber,
    ];
    final activeMarker = _focusedMarkerId == null
        ? null
        : markers.where((m) => m.id == _focusedMarkerId).firstOrNull;

    return Stack(
      fit: StackFit.expand,
      children: [
        LakbayMapboxMap(
          key: _desktopMapKey,
          repo: widget.repo,
          initialLat: lat,
          initialLng: lng,
          initialZoom: zoom,
          routePoints: waypoints,
          roadGeometry: _route?.geometryPoints ?? const [],
          routeSegments: segments,
          markers: markers,
          livePosition: widget.repo.livePosition,
          selectedMarkerId: _focusedMarkerId,
          focusedDayNumber: _focusedDayNumber,
          showLegend: true,
          isLoadingRoute: _loadingLive,
          boundsPadding: const EdgeInsets.fromLTRB(44, 102, 44, 56),
          controlsBottomOffset: 24,
          borderRadius: 0,
          onMarkerTap: (marker) {
            int? tappedDay;
            if (marker.id.startsWith('stop_')) {
              final parts = marker.id.split('_');
              if (parts.length >= 2) tappedDay = int.tryParse(parts[1]);
            } else if (marker.id.startsWith('day_')) {
              tappedDay = int.tryParse(marker.id.replaceFirst('day_', ''));
            } else {
              tappedDay = marker.dayNumber;
            }
            setState(() {
              _focusedMarkerId = marker.id;
              if (tappedDay != null) {
                _focusedDayNumber = tappedDay;
              }
            });
            if (tappedDay != null) {
              _desktopMapKey.currentState?.seekTrailToDay(tappedDay);
              if (_tabController.index != 0) {
                _tabController.animateTo(0);
              }
            }
          },
        ),
        Positioned(
          top: 50,
          left: 12,
          right: 12,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text(
                    'All Days',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                  selected: _focusedDayNumber == null,
                  showCheckmark: false,
                  backgroundColor: Colors.white.withValues(alpha: 0.94),
                  selectedColor: LakbayColors.tealDeep,
                  labelStyle: TextStyle(
                    color: _focusedDayNumber == null
                        ? Colors.white
                        : LakbayColors.tealDeep,
                  ),
                  visualDensity: VisualDensity.standard,
                  onSelected: (_) => _filterDesktopDay(trip, null),
                ),
                for (final dNum in dayNumbers) ...[
                  const SizedBox(width: 6),
                  ChoiceChip(
                    avatar: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: _focusedDayNumber == dNum
                            ? Colors.white
                            : RouteTrail.colorForDay(
                                dNum,
                                RouteTrailMode.road,
                              ),
                        shape: BoxShape.circle,
                      ),
                    ),
                    label: Text(
                      'Day $dNum',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: _focusedDayNumber == dNum
                            ? Colors.white
                            : LakbayColors.tealDeep,
                      ),
                    ),
                    selected: _focusedDayNumber == dNum,
                    showCheckmark: false,
                    backgroundColor: Colors.white.withValues(alpha: 0.94),
                    selectedColor: RouteTrail.colorForDay(
                      dNum,
                      RouteTrailMode.road,
                    ),
                    visualDensity: VisualDensity.standard,
                    onSelected: (_) => _filterDesktopDay(
                      trip,
                      _focusedDayNumber == dNum ? null : dNum,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        Positioned(
          top: 10,
          left: 108,
          child: FilledButton.icon(
            onPressed: _openFullRouteMap,
            style: FilledButton.styleFrom(
              backgroundColor: LakbayColors.tealDeep,
              visualDensity: VisualDensity.standard,
            ),
            icon: const Icon(Icons.open_in_full_rounded, size: 15),
            label: const Text('Full Map'),
          ),
        ),
        if (activeMarker != null)
          Positioned(
            left: 12,
            bottom: 118,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Material(
                color: Colors.white.withValues(alpha: 0.96),
                borderRadius: BorderRadius.circular(14),
                elevation: 4,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      if (activeMarker.badgeText.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: LakbayColors.tealDeep,
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Text(
                            activeMarker.badgeText,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              activeMarker.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'FigGrotesk',
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                                color: LakbayColors.tealDeep,
                              ),
                            ),
                            if (activeMarker.subtitle?.isNotEmpty == true)
                              Text(
                                activeMarker.subtitle!,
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
                        tooltip: 'Dismiss',
                        visualDensity: VisualDensity.standard,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 28,
                          minHeight: 28,
                        ),
                        icon: const Icon(Icons.close_rounded, size: 16),
                        onPressed: () =>
                            setState(() => _focusedMarkerId = null),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// Places in this trip that exist in the catalog, for commute directions.
  List<CommuteStopRef> _commuteStops() {
    final seen = <int>{};
    final stops = <CommuteStopRef>[];
    for (final day in widget.trip.days) {
      for (final stop in day.stops) {
        final id = stop.destinationId;
        if (id != null && seen.add(id)) {
          stops.add(CommuteStopRef(id, stop.title));
        }
      }
    }
    if (stops.isEmpty) {
      for (final id in widget.trip.effectiveBackendDestinationIds) {
        if (seen.add(id)) stops.add(CommuteStopRef(id, widget.trip.title));
      }
    }
    return stops;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.repo,
      builder: (context, _) {
        final trip = _activeTrip;
        final isSaved = widget.repo.savedTrips.any((t) => t.id == trip.id);
        final isBucketed = widget.repo.isTripInBucketList(trip.id);

        return Scaffold(
          backgroundColor: LakbayColors.canvasBg,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final isDesktop = constraints.maxWidth >= 960;
              final nestedScrollView = NestedScrollView(
                headerSliverBuilder: (context, innerBoxIsScrolled) => [
                  SliverAppBar(
                expandedHeight: 220,
                pinned: true,
                backgroundColor: LakbayColors.tealDeep,
                foregroundColor: Colors.white,
                actions: [
                  IconButton(
                    key: const ValueKey('ask-ai-refine'),
                    tooltip: 'Ask AI to refine',
                    onPressed: _openRefineSheet,
                    icon: const Icon(Icons.auto_awesome_rounded, color: Colors.white),
                  ),
                  IconButton(
                    tooltip: 'Share trip',
                    onPressed: () => SharePlus.instance.share(
                      ShareParams(
                        text: tripShareText(trip),
                        subject: trip.title,
                      ),
                    ),
                    icon: const Icon(Icons.ios_share_rounded, color: Colors.white),
                  ),
                  IconButton(
                    tooltip: 'Save to Saved places',
                    onPressed: () {
                      widget.repo.toggleBucketListTrip(trip.id);
                    },
                    icon: Icon(
                      isBucketed
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      color: isBucketed ? LakbayColors.primary : Colors.white,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Save to My Trips',
                    onPressed: () {
                      widget.repo.saveTripToMyTrips(trip);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Saved "${trip.title}" to My Trips!'),
                          backgroundColor: LakbayColors.tealDeep,
                        ),
                      );
                    },
                    icon: Icon(
                      isSaved
                          ? Icons.bookmark_added_rounded
                          : Icons.bookmark_add_outlined,
                    ),
                  ),
                ],
            flexibleSpace: FlexibleSpaceBar(
              background: Stack(
                fit: StackFit.expand,
                children: [
                  LakbayDestinationMedia(
                    posterUrl: _activeTrip.remoteImageUrl,
                    assetPath: _activeTrip.heroAsset,
                    mediaUrl: _activeTrip.mediaUrl,
                    mediaType: _activeTrip.mediaType,
                    mediaDurationSeconds: _activeTrip.mediaDurationSeconds,
                    category: _activeTrip.vibeTag,
                  ),
                  Container(
                    decoration: const BoxDecoration(
                      gradient: LakbayColors.darkOverlayGradient,
                    ),
                  ),
                  Positioned.fill(
                    child: LayoutBuilder(
                      builder: (ctx, constraints) {
                        // The cover keeps its full height and slides under the toolbar
                        // as the page scrolls (parallax), so read how much of it is still
                        // showing rather than its size.
                        final visibleHeight = ctx
                                .dependOnInheritedWidgetOfExactType<FlexibleSpaceBarSettings>()
                                ?.currentExtent ??
                            constraints.maxHeight;
                        final showPill = visibleHeight >
                            MediaQuery.paddingOf(ctx).top + kToolbarHeight + 110;
                        return Align(
                          alignment: Alignment.topRight,
                          child: Padding(
                            padding: EdgeInsets.only(
                              top: MediaQuery.paddingOf(ctx).top + kToolbarHeight + 6,
                              right: 16,
                            ),
                            // Hidden from screen readers too while faded out, so
                            // TalkBack cannot land on buttons nobody can see.
                            child: ExcludeSemantics(
                              excluding: !showPill,
                              child: IgnorePointer(
                                ignoring: !showPill,
                                child: AnimatedOpacity(
                                  opacity: showPill ? 1 : 0,
                                  duration: const Duration(milliseconds: 160),
                                  child: TripHeroModePill(
                                    onPhotos: _openTripPhotos,
                                    onFullScreen: _openFullRouteMap,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  Positioned(
                    left: 20,
                    right: 20,
                    bottom: 16,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: LakbayColors.primary,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                DayLabels.badge(trip.daysCount, trip.vibeTag),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          trip.title,
                          style: const TextStyle(
                            fontFamily: 'FigGrotesk',
                            fontSize: 25,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            height: 1.15,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(child: _buildKpiStrip(_activeTrip)),
          SliverPersistentHeader(
            pinned: true,
            delegate: TripTabsHeader(
              controller: _tabController,
              labels: const ['Overview', 'Day by day', 'Stays & Transit'],
            ),
          ),
        ],
            body: TabBarView(
              controller: _tabController,
              children: [
                _buildOverviewTab(_activeTrip, hideEmbeddedMap: isDesktop),
                _buildDayByDayTab(_activeTrip),
                _buildStaysAndFlightsTab(_activeTrip),
              ],
            ),
          );
          if (isDesktop) {
            return Row(
              children: [
                Expanded(flex: 5, child: nestedScrollView),
                const VerticalDivider(width: 1),
                Expanded(
                  flex: 6,
                  child: SafeArea(
                    left: false,
                    child: _buildDesktopRightMapPane(_activeTrip),
                  ),
                ),
              ],
            );
          }
          return nestedScrollView;
        },
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.white,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.06),
                blurRadius: 12,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Est. Total',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: LakbayColors.textSecondary,
                      ),
                    ),
                    Text(
                      [
                        trip.hasCostEstimate
                            ? widget.repo.formatTripTotal(trip)
                            : 'Cost not listed',
                        if (trip.travelerCount != null) '${trip.travelerCount} pax',
                      ].join(' \u2022 '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: 'Collaborate (Members & Tasks)',
                onPressed: () => showTripCollaborationSheet(
                  context,
                  repo: widget.repo,
                  trip: trip,
                ),
                icon: const Icon(Icons.group_add_outlined),
              ),
              const SizedBox(width: 6),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                ),
                onPressed: () {
                  widget.repo.saveTripToMyTrips(trip);
                  showTripBudgetAndPdfSheet(
                    context,
                    repo: widget.repo,
                    trip: trip,
                  );
                },
                icon: const Icon(Icons.account_balance_wallet_outlined, size: 18),
                label: const Text('Budget & PDF'),
              ),
            ],
          ),
        ),
      ),
    );
      },
    );
  }

  Future<void> _confirmAndCompleteTrip(ItineraryTrip trip) async {
    if (_updatingStatus || trip.isArchived || trip.isCompleted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mark as Completed'),
        content: Text(
          'Mark "${trip.title}" as completed? You can still export PDFs and reopen this trip anytime.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Mark as Completed'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _updatingStatus = true);
    final result = await widget.repo.setTripStatus(trip, 'completed');
    if (!mounted) return;
    setState(() {
      _updatingStatus = false;
      if (result.ok) {
        _liveTrip = result.trip;
      }
    });
    if (!result.ok) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              result.error ?? 'Could not mark trip as completed.',
            ),
          ),
        );
    }
  }

  Future<void> _reopenTrip(ItineraryTrip trip) async {
    if (_updatingStatus || trip.isArchived || !trip.isCompleted) return;
    setState(() => _updatingStatus = true);
    final result = await widget.repo.setTripStatus(trip, 'planned');
    if (!mounted) return;
    setState(() {
      _updatingStatus = false;
      if (result.ok) {
        _liveTrip = result.trip;
      }
    });
    if (!result.ok) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(result.error ?? 'Could not reopen trip.'),
          ),
        );
    }
  }

  Future<void> _setActiveStatus(ItineraryTrip trip, String targetStatus) async {
    if (_updatingStatus || trip.isArchived) return;
    if (targetStatus == 'completed') {
      await _confirmAndCompleteTrip(trip);
      return;
    }
    if (trip.isCompleted) {
      await _reopenTrip(trip);
      return;
    }
    if (trip.backendStatus == targetStatus) return;
    setState(() => _updatingStatus = true);
    final result = await widget.repo.setTripStatus(trip, targetStatus);
    if (!mounted) return;
    setState(() {
      _updatingStatus = false;
      if (result.ok) {
        _liveTrip = result.trip;
      }
    });
    if (!result.ok) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(result.error ?? 'Could not update trip status.'),
          ),
        );
    }
  }


  static const _refinePrompts = <(IconData, String, String)>[
    (Icons.savings_outlined, 'More budget-friendly', 'Optimize for a tighter budget'),
    (Icons.spa_outlined, 'Lighter pace', 'Make pace more relaxed with breathing room'),
    (Icons.restaurant_outlined, 'More local food', 'Add authentic Davao local dining spots'),
    (Icons.umbrella_outlined, 'Indoor backup', 'Include rainy-day indoor backup stops'),
  ];

  /// The refine-with-AI choices. [onPicked] runs first, so the bottom sheet that
  /// shows them can close before the preview opens.
  Widget _buildRefineChipWrap({VoidCallback? onPicked}) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (icon, label, prompt) in _refinePrompts)
          ActionChip(
            avatar: Icon(icon, size: 16),
            label: Text(label),
            onPressed: _isRefining
                ? null
                : () {
                    onPicked?.call();
                    _handleAiRefine(prompt);
                  },
          ),
        ActionChip(
          avatar: const Icon(
            Icons.edit_note_rounded,
            size: 16,
            color: LakbayColors.primary,
          ),
          label: const Text('Custom instruction'),
          onPressed: _isRefining
              ? null
              : () async {
                  onPicked?.call();
                  final ctrl = TextEditingController();
                  final prompt = await showDialog<String>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Refine with Lakbay+ AI'),
                      content: TextField(
                        controller: ctrl,
                        autofocus: true,
                        decoration: const InputDecoration(
                          hintText: 'e.g. Swap Day 2 afternoon for a coffee spot',
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
                          child: const Text('Preview changes'),
                        ),
                      ],
                    ),
                  );
                  ctrl.dispose();
                  if (prompt != null && prompt.isNotEmpty) {
                    await _handleAiRefine(prompt);
                  }
                },
        ),
      ],
    );
  }

  void _openRefineSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Refine with Lakbay+ AI',
                style: TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontWeight: FontWeight.w700,
                  fontSize: 17,
                  color: LakbayColors.tealDeep,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Preview before & after changes — your pinned stops stay untouched.',
                style: TextStyle(fontSize: 12.5, color: LakbayColors.textSecondary),
              ),
              const SizedBox(height: 14),
              _buildRefineChipWrap(onPicked: () => Navigator.of(ctx).pop()),
            ],
          ),
        ),
      ),
    );
  }

  /// Days, stops, travelers, the estimated total and the budget bar. Every number
  /// comes from the trip; an unknown total or budget is said, not drawn.
  Widget _buildKpiStrip(ItineraryTrip trip) {
    final repo = widget.repo;
    final stops = trip.days.fold<int>(0, (n, d) => n + d.stops.length);
    final estimatedPhp = trip.totalEstimatedCostPhp(repo.phpPerUsd);
    final budgetPhp = trip.backendBudgetPhp;
    final use = TripBudgetUse.of(estimatedPhp, budgetPhp);
    String? budgetLabel;
    if (use != null) {
      final difference = repo.formatCurrencyAmount(use.differencePhp);
      final budget = repo.formatCurrencyAmount(budgetPhp!);
      budgetLabel = use.over
          ? '$difference over your $budget budget'
          : '$difference left of your $budget budget';
    }
    return TripKpiStrip(
      days: trip.daysCount,
      stops: stops,
      travelers: trip.travelerCount,
      budget: use,
      budgetLabel: budgetLabel,
    );
  }

  Widget _buildLifecycleSection(ItineraryTrip trip) {
    final activeKey = trip.isCompleted
        ? 'completed'
        : trip.backendStatus == 'ongoing'
            ? 'ongoing'
            : 'planned';

    final subtitleText = trip.isCompleted
        ? 'Trip finished — PDF export, memories, and itinerary stay available.'
        : trip.isArchived
            ? 'Archived trips are read-only for new memories.'
            : trip.isEndDatePassed
                ? 'Trip end date has passed — ready to wrap up?'
                : activeKey == 'ongoing'
                    ? 'Currently traveling — tap Completed when you return.'
                    : 'Switch status as your trip progresses.';

    Widget buildSegment(String key, String label, IconData icon) {
      final selected = activeKey == key;
      final Color activeColor = key == 'completed'
          ? LakbayColors.successGreen
          : LakbayColors.primary;
      return Expanded(
        child: InkWell(
          key: ValueKey('trip-status-$key'),
          borderRadius: BorderRadius.circular(10),
          onTap: (_updatingStatus || trip.isArchived)
              ? null
              : () => _setActiveStatus(trip, key),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: selected ? activeColor : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: MinTapHeight(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 14,
                    color: selected ? Colors.white : LakbayColors.textSecondary,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: selected
                            ? Colors.white
                            : LakbayColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: trip.isCompleted
            ? LakbayColors.successGreen.withValues(alpha: 0.06)
            : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: trip.isCompleted
              ? LakbayColors.successGreen.withValues(alpha: 0.35)
              : LakbayColors.cardBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!trip.isArchived)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: LakbayColors.canvasBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: LakbayColors.cardBorder),
              ),
              child: Row(
                children: [
                  buildSegment(
                    'planned',
                    'Planned',
                    Icons.event_note_outlined,
                  ),
                  buildSegment(
                    'ongoing',
                    'Ongoing',
                    Icons.directions_car_outlined,
                  ),
                  buildSegment(
                    'completed',
                    'Completed',
                    Icons.check_circle_outline_rounded,
                  ),
                ],
              ),
            ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                subtitleText,
                style: const TextStyle(
                  fontSize: 12,
                  color: LakbayColors.textSecondary,
                ),
              ),
              if (!trip.isArchived && trip.isCompleted)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.standard,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                  ),
                  onPressed: _updatingStatus ? null : () => _reopenTrip(trip),
                  icon: const Icon(Icons.replay_rounded, size: 15),
                  label: Text(
                    _updatingStatus ? 'Updating...' : 'Reopen Trip',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOverviewTab(
    ItineraryTrip trip, {
    bool hideEmbeddedMap = false,
  }) {
    final waypoints = trip.routeWaypoints;
    final markers = _buildTripMapMarkers(
      trip,
      activeDayNumber: _focusedDayNumber,
    );
    final combinedWarnings = <String>{
      ...trip.routeWarnings,
      ..._routeWarnings,
    }.toList();
    final optSummary = trip.optimizationSummary;
    final chip = RouteSummaryText.chip(
      route: _route,
      stops: trip.routeWaypoints,
      origin: widget.repo.routeOrigin,
      mode: _selectedTravelMode,
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      children: [
        _buildLifecycleSection(trip),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final avgTempLabel = trip.formattedAvgTemp(widget.repo.temperatureUnit);
            final chips = <Widget>[
              if (avgTempLabel.trim().isNotEmpty)
                _buildInfoChip(
                  iconWidget: trip.wmoWeatherCode == null
                      ? const Icon(Icons.wb_sunny_rounded,
                          color: LakbayColors.primary, size: 20)
                      : Image.asset(
                          'assets/png/weather/${trip.wmoWeatherCode}.png',
                          width: 22,
                          height: 22,
                          errorBuilder: (_, _, _) => const Icon(
                              Icons.wb_sunny_rounded,
                              color: LakbayColors.primary,
                              size: 20),
                        ),
                  label: 'Weather now',
                  value: avgTempLabel,
                ),
              if (trip.bestMonths.trim().isNotEmpty)
                _buildInfoChip(
                  iconWidget: const Icon(Icons.calendar_month_rounded,
                      color: LakbayColors.primary, size: 20),
                  label: 'Best time',
                  value: trip.bestMonths,
                ),
              _buildInfoChip(
                iconWidget: const Icon(Icons.route_rounded,
                    color: LakbayColors.primary, size: 20),
                label: chip == null
                    ? RouteSummaryText.modeLabel(_selectedTravelMode)
                    : '${RouteSummaryText.modeLabel(_selectedTravelMode)} • ${chip.qualifier}',
                value: chip?.value ?? 'Not set',
              ),
            ];
            final halfWidth = (constraints.maxWidth - 10) / 2;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (int i = 0; i < chips.length; i++)
                  SizedBox(
                    width: (chips.length.isOdd && i == chips.length - 1)
                        ? constraints.maxWidth
                        : halfWidth,
                    child: chips[i],
                  ),
              ],
            );
          },
        ),
        if (optSummary != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: LakbayColors.tealWash.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: LakbayColors.cardBorder),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.auto_graph_rounded,
                  color: LakbayColors.tealDeep,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // The route chip above already gives this trip's
                      // distance, so the card does not add a second total.
                      Text(
                        chip != null
                            ? optSummary.orderHeadline
                            : optSummary.savingsHeadline,
                        key: const ValueKey('trip-order-summary-headline'),
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                          color: LakbayColors.tealDeep,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${optSummary.methodLabel} · '
                        '${chip != null ? optSummary.orderBasisLabel : optSummary.sourceLabel}'
                        '${optSummary.minutesSaved >= 1 ? ' · Saves ${optSummary.minutesSaved.round()} min' : ''}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: LakbayColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),

        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              avatar: const Icon(Icons.directions_car_outlined, size: 16),
              label: const Text('Private Car'),
              selected: _selectedTravelMode == 'driving',
              onSelected: (_) => _changeTravelMode('driving'),
            ),
            ChoiceChip(
              avatar: const Icon(Icons.directions_bus_outlined, size: 16),
              label: const Text('Public Transit'),
              selected: _selectedTravelMode == 'public_transport',
              onSelected: (_) => _changeTravelMode('public_transport'),
            ),
            ChoiceChip(
              avatar: const Icon(Icons.directions_walk_outlined, size: 16),
              label: const Text('Walking'),
              selected: _selectedTravelMode == 'walking',
              onSelected: (_) => _changeTravelMode('walking'),
            ),
            ChoiceChip(
              avatar: const Icon(Icons.directions_bike_outlined, size: 16),
              label: const Text('Cycling'),
              selected: _selectedTravelMode == 'cycling',
              onSelected: (_) => _changeTravelMode('cycling'),
            ),
          ],
        ),
        if (_commuteStops().isNotEmpty) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('open-commute-directions'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => CommuteDirectionsScreen(
                    repo: widget.repo,
                    trip: trip,
                    stops: _commuteStops(),
                  ),
                ),
              ),
              icon: const Icon(Icons.directions_transit_rounded, size: 18),
              label: const Text('How to get there by commute'),
            ),
          ),
        ],
        if (combinedWarnings.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.amber.shade300),
            ),
            child: Text(
              combinedWarnings.join('\n'),
              style: const TextStyle(fontSize: 12.5, color: LakbayColors.tealDeep),
            ),
          ),
        ],
        const SizedBox(height: 12),

        const Text(
          'Route Preview',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: 'FigGrotesk',
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ActionChip(
              avatar: const Icon(Icons.group_add_outlined, size: 17),
              label: const Text('Collaborate'),
              onPressed: () => showTripCollaborationSheet(
                context,
                repo: widget.repo,
                trip: trip,
              ),
            ),
            ActionChip(
              avatar: const Icon(Icons.pie_chart_outline_rounded, size: 17),
              label: const Text('Budget & Split'),
              onPressed: () => showTripBudgetAndPdfSheet(
                context,
                repo: widget.repo,
                trip: trip,
              ),
            ),
            ActionChip(
              avatar: const Icon(Icons.photo_library_outlined, size: 17),
              label: const Text('Add memory'),
              onPressed: () => showAddTripMemorySheet(
                context,
                repo: widget.repo,
                initialTrip: trip,
              ),
            ),
            ActionChip(
              avatar: const Icon(Icons.rate_review_outlined, size: 17),
              label: const Text('Review & Survey'),
              onPressed: () => showTripReviewAndAssessmentSheet(
                context,
                repo: widget.repo,
                trip: trip,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (!hideEmbeddedMap)
          Builder(
          builder: (context) {
            final segments = _route != null && _route!.segments.isNotEmpty
                ? _route!.segments
                : trip.routeSegments;
            final (previewLat, previewLng, previewZoom) =
                _overviewCameraFrame(trip);
            return Container(
              height: 240,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: LakbayColors.cardBorder),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  LakbayMapboxMap(
                    repo: widget.repo,
                    initialLat: previewLat,
                    initialLng: previewLng,
                    initialZoom: previewZoom,
                    routePoints: waypoints,
                    roadGeometry: _route?.geometryPoints ?? const [],
                    routeSegments: segments,
                    markers: markers,
                    livePosition: widget.repo.livePosition,
                    showControls: false,
                    showLegend: true,
                    isLoadingRoute: _loadingLive,
                    focusedDayNumber: _focusedDayNumber,
                    onMarkerTap: (_) => _openFullRouteMap(),
                    onMapTap: (_, _) => _openFullRouteMap(),
                  ),
                  Positioned(
                    bottom: 10,
                    right: 10,
                    child: Material(
                      color: LakbayColors.tealDeep.withValues(alpha: 0.88),
                      borderRadius: BorderRadius.circular(18),
                      elevation: 3,
                      child: InkWell(
                        onTap: _openFullRouteMap,
                        borderRadius: BorderRadius.circular(18),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.open_in_full_rounded,
                                size: 13,
                                color: Colors.white,
                              ),
                              SizedBox(width: 5),
                              Text(
                                'Full Map',
                                style: TextStyle(
                                  color: Colors.white,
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
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 22),

        const Text(
          'Why You’ll Love This Davao Route',
          style: TextStyle(
            fontFamily: 'FigGrotesk',
            fontWeight: FontWeight.w700,
            fontSize: 20,
          ),
        ),
        const SizedBox(height: 10),
        if (trip.overviewText.isNotEmpty) ...[
          Text(
            trip.overviewText,
            style: const TextStyle(
              fontSize: 13.5,
              height: 1.45,
              color: LakbayColors.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
        ],
        for (final notice in accessNoticesForTrip(trip)) ...[
          AccessNoticeCard(notice: notice),
          const SizedBox(height: 16),
        ],
        if (trip.advisories.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.amber.shade300),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.health_and_safety_rounded,
                        color: Colors.deepOrange, size: 18),
                    SizedBox(width: 8),
                    Text(
                      'Smart Planning Advisories',
                      style: TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (final adv in trip.advisories.take(4))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '• $adv',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: LakbayColors.textPrimary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (_activeTrip.isCatalogFallback) ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: LakbayColors.tealWash.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: LakbayColors.primary.withValues(alpha: 0.3),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.route_rounded,
                  color: LakbayColors.tealDeep,
                  size: 20,
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    "Built from Lakbay's catalog, without AI",
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: _isRefining
                      ? null
                      : () => _handleAiRefine(
                          'Keep these destinations and improve timing, pacing, and local tips.'),
                  style: ElevatedButton.styleFrom(
                    minimumSize: Size.zero,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                  ),
                  icon: const Icon(Icons.auto_awesome_rounded, size: 15),
                  label: const Text(
                    'Improve with AI',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        Row(
          children: [
            const Expanded(
              child: Text(
                'Refine with Lakbay+ AI',
                style: TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontWeight: FontWeight.w700,
                  fontSize: 17,
                  color: LakbayColors.tealDeep,
                ),
              ),
            ),
            if (_isRefining)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: LakbayColors.primary,
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'Preview before & after changes — your pinned stops stay untouched.',
          style: TextStyle(
            fontSize: 12.5,
            color: LakbayColors.textSecondary,
          ),
        ),
        const SizedBox(height: 10),
        _buildRefineChipWrap(),
        const SizedBox(height: 18),
        const Text(
          'What to Bring & Weather Packing Checklist',
          style: TextStyle(
            fontFamily: 'FigGrotesk',
            fontWeight: FontWeight.w700,
            fontSize: 17,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: LakbayColors.cardBorder),
          ),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ..._derivePackingChecklist(trip).map((label) {
                final itemId = 'default_${label.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_')}';
                final checked = trip.checklist.any(
                  (c) => (c.id == itemId || c.label == label) && c.checked,
                );
                return FilterChip(
                  label: Text(label, style: const TextStyle(fontSize: 12)),
                  selected: checked,
                  selectedColor: LakbayColors.primaryLight,
                  onSelected: (_) => _toggleChecklistItem(itemId, label),
                );
              }),
              ...trip.checklist
                  .where((c) => !c.id.startsWith('default_'))
                  .map(
                    (c) => FilterChip(
                      label: Text(c.label, style: const TextStyle(fontSize: 12)),
                      selected: c.checked,
                      selectedColor: LakbayColors.primaryLight,
                      onSelected: (_) => _toggleChecklistItem(c.id, c.label),
                    ),
                  ),
              ActionChip(
                avatar: const Icon(Icons.add_rounded, size: 15),
                label: const Text('Add item', style: TextStyle(fontSize: 12)),
                onPressed: _showAddChecklistItemDialog,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        WeatherForecastCard(
          locationLabel: trip.destination,
          forecast: _detailedWeather,
          temperatureUnit: widget.repo.temperatureUnit,
          tripStartDate: trip.startDate,
          tripEndDate: trip.endDate,
          loading: _loadingWeather,
          requiresSignIn: false,
          onRetry: _loadDetailedWeather,
        ),
        const SizedBox(height: 18),

        // Travel notes from the catalog; hidden when there are none.
        if (trip.expertTip.trim().isNotEmpty) Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: LakbayColors.primarySoft,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
                color: LakbayColors.primary.withValues(alpha: 0.25)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const LakbayAvatar(size: 46),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      trip.expertName.trim().isNotEmpty
                          ? trip.expertName
                          : 'Travel notes',
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                        color: LakbayColors.primaryDark,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '"${trip.expertTip}"',
                      style: const TextStyle(
                        fontSize: 13.5,
                        height: 1.4,
                        color: LakbayColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),

        const Text(
          'Route Highlights Snapshot',
          style: TextStyle(
            fontFamily: 'FigGrotesk',
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
        const SizedBox(height: 12),
        ...trip.days.map(
          (day) => Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: LakbayColors.cardBorder),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: LakbayColors.tealDeep,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'D${day.dayNumber}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        day.cityTitle,
                        style: const TextStyle(
                          fontFamily: 'FigGrotesk',
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        day.summary,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: LakbayColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (day.wmoWeatherCode != null)
                  Image.asset(
                    'assets/png/weather/${day.wmoWeatherCode}.png',
                    width: 22,
                    height: 22,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                IconButton(
                  tooltip: 'View on map',
                  onPressed: () =>
                      _openFullRouteMap(dayIndex: trip.days.indexOf(day)),
                  icon: const Icon(Icons.location_on_outlined,
                      color: LakbayColors.primary, size: 20),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        _buildTravelDatesControl(trip),
        const SizedBox(height: 16),
        CommuterRouteGuideCard(
          trip: trip,
          repo: widget.repo,
          onOpenFullDirections: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => CommuteDirectionsScreen(
                trip: trip,
                repo: widget.repo,
                stops: _commuteStops(),
              ),
            ),
          ),
          onAddExpense: () => showTripBudgetAndPdfSheet(
            context,
            repo: widget.repo,
            trip: trip,
          ),
        ),
        const SizedBox(height: 18),
        _buildTripMemoriesSection(trip),
        if (trip.effectiveBackendDestinationIds.isNotEmpty) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: LakbayColors.cardBorder),
            ),
            child: DestinationMemoriesGallery(
              repo: widget.repo,
              destinationId: trip.effectiveBackendDestinationIds.first,
              destinationName: trip.destination,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTravelDatesControl(ItineraryTrip trip) {
    final start = trip.startDate;
    final end = trip.endDate;
    final dateText = start != null
        ? (end != null && end != start
            ? '${DayLabels.startsLabel(start).replaceFirst('Starts ', '')} – ${DayLabels.startsLabel(end).replaceFirst('Starts ', '')}'
            : DayLabels.startsLabel(start))
        : 'Choose your travel dates';

    return InkWell(
      key: const ValueKey('trip-travel-dates-btn'),
      onTap: () async {
        final now = DateTime.now();
        final initialStart = start ?? now;
        final initialEnd = end ??
            initialStart.add(Duration(days: (trip.daysCount - 1).clamp(0, 14)));
        final picked = await showDateRangePicker(
          context: context,
          firstDate: now.subtract(const Duration(days: 1)),
          lastDate: now.add(const Duration(days: 730)),
          initialDateRange: DateTimeRange(
            start: initialStart,
            end: initialEnd.isBefore(initialStart) ? initialStart : initialEnd,
          ),
        );
        if (picked == null || !mounted) return;
        _liveTripGeneration++;
        setState(() => _loadingWeather = true);
        var updated = await widget.repo.setTripStartDate(
          _activeTrip,
          picked.start,
        );
        updated = updated.copyWith(endDate: picked.end);
        if (_detailedWeather != null) {
          updated = _applyWeatherBundleToTrip(updated, _detailedWeather!);
        }
        if (mounted) {
          setState(() {
            _liveTrip = updated;
            _loadingWeather = false;
          });
          if (_detailedWeather == null) {
            _loadDetailedWeather();
          }
        }
      },
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: LakbayColors.cardBorder),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: LakbayColors.primarySoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.date_range_rounded,
                size: 19,
                color: LakbayColors.primary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Travel Dates',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: LakbayColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    dateText,
                    style: const TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                ],
              ),
            ),
            const Text(
              'Edit',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: LakbayColors.primary,
              ),
            ),
            const SizedBox(width: 2),
            const Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: LakbayColors.primary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTripMemoriesSection(ItineraryTrip trip) {
    return ListenableBuilder(
      listenable: widget.repo,
      builder: (context, _) {
        final tripMemories = widget.repo.memoriesForTrip(trip);
        final outboxCount = tripMemories.where((m) => m.isOutbox).length;
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: LakbayColors.cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Trip Memories',
                      style: TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontWeight: FontWeight.w800,
                        fontSize: 17,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                  ),
                  if (tripMemories.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: LakbayColors.primarySoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${tripMemories.length} ${tripMemories.length == 1 ? 'photo' : 'photos'}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: LakbayColors.primaryDark,
                        ),
                      ),
                    ),
                ],
              ),
              if (trip.isArchived)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'Read-only archive.',
                    style: TextStyle(
                      fontSize: 13,
                      color: LakbayColors.textSecondary,
                    ),
                  ),
                )
              else if (tripMemories.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    trip.hasEnded
                        ? 'Trip finished — capture your first memory from ${trip.title}!'
                        : 'Save photos and moments from ${trip.title} for your group.',
                    style: const TextStyle(
                      fontSize: 13.5,
                      height: 1.35,
                      color: LakbayColors.textSecondary,
                    ),
                  ),
                )
              else ...[
                if (outboxCount > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 6),
                    child: Text(
                      '$outboxCount photo(s) pending upload in your outbox.',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFE65100),
                      ),
                    ),
                  ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 88,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: tripMemories.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (context, idx) {
                      final m = tripMemories[idx];
                      return Container(
                        width: 120,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: m.isOutbox
                              ? const Color(0xFFFFF8E1)
                              : LakbayColors.canvasBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: m.isOutbox
                                ? const Color(0xFFFFB74D)
                                : LakbayColors.cardBorder,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              m.caption ?? m.locationTag ?? 'Trip photo',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: LakbayColors.tealDeep,
                              ),
                            ),
                            if (m.isOutbox)
                              InkWell(
                                onTap: () => widget.repo.retryOutboxMemory(m),
                                child: const Text(
                                  'Not uploaded · Retry',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFFE65100),
                                  ),
                                ),
                              )
                            else
                              Text(
                                '♥ ${m.likeCount}',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: LakbayColors.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: trip.isArchived
                        ? null
                        : () => showAddTripMemorySheet(
                              context,
                              repo: widget.repo,
                              initialTrip: trip,
                            ),
                    icon: const Icon(Icons.add_a_photo_outlined, size: 17),
                    label: const Text('Add memory'),
                  ),
                  OutlinedButton(
                    onPressed: () {
                      widget.repo.setActiveNavIndex(3);
                      Navigator.of(context).popUntil((r) => r.isFirst);
                    },
                    child: const Text('View album'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  String? _stayLengthLabel(String? stayType) {
    if (stayType == null || stayType.trim().isEmpty) return null;
    switch (normalizeStayDurationType(stayType)) {
      case 'short':
        return '1–2 h';
      case 'half_day':
        return 'Half day';
      case 'full_day':
        return 'Full day';
      case 'overnight':
        return 'Overnight';
      case 'multi_day':
        return 'Multi-day';
      default:
        return null;
    }
  }

  /// Always shows live current destination weather immediately without gating
  /// behind "Set date", with an optional date-matching helper link below.
  Widget _buildForecastNote(ItineraryTrip trip) {
    final start = trip.startDate;
    final hasDayWeather = trip.days.any((d) => d.wmoWeatherCode != null);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final isOutsideForecastWindow = start != null &&
        DateTime(start.year, start.month, start.day)
                .difference(today)
                .inDays >=
            16 &&
        !hasDayWeather;

    Future<void> pickStartDate() async {
      final now = DateTime.now();
      final picked = await showDatePicker(
        context: context,
        initialDate: start ?? now,
        firstDate: now.subtract(const Duration(days: 1)),
        lastDate: now.add(const Duration(days: 730)),
      );
      if (picked == null || !mounted) return;
      _liveTripGeneration++;
      setState(() => _loadingWeather = true);
      var updated = await widget.repo.setTripStartDate(_activeTrip, picked);
      if (_detailedWeather != null) {
        updated = _applyWeatherBundleToTrip(updated, _detailedWeather!);
      }
      if (mounted) {
        setState(() {
          _liveTrip = updated;
          _loadingWeather = false;
        });
        if (_detailedWeather == null) {
          _loadDetailedWeather();
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!hasDayWeather)
          Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: LakbayColors.canvasBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: LakbayColors.cardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const Icon(
                  Icons.calendar_today_outlined,
                  size: 16,
                  color: LakbayColors.tealDeep,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isOutsideForecastWindow
                        ? 'Your trip dates are outside the 16-day forecast window — showing current destination weather.'
                        : 'Showing current destination weather.',
                    style: const TextStyle(
                      fontSize: 12,
                      color: LakbayColors.textSecondary,
                    ),
                  ),
                ),
                  ],
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child:
                TextButton(
                  onPressed: pickStartDate,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: Text(
                    start == null
                        ? 'Add trip dates to match forecast'
                        : 'Change date',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                ),
              ],
            ),
          ),
      ],
    );
  }


  static const _weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _monthNames = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  /// "Mon, Dec 8" for a day of the trip, or null when the trip has no start date.
  String? _dayDateLabel(ItineraryTrip trip, int dayNumber) {
    final start = trip.startDate;
    if (start == null) return null;
    final date = DateTime(start.year, start.month, start.day + dayNumber - 1);
    return '${_weekdayNames[date.weekday - 1]}, ${_monthNames[date.month - 1]} ${date.day}';
  }

  /// The kind of place for a stop's subtitle ("Waterfall"). The catalog tag is
  /// sometimes a badge written in capitals ("TOP DAVAO PICK"), which is not a kind.
  String? _stopKindLabel(ExploreTrip? place) {
    final tag = place?.tag?.trim() ?? '';
    if (tag.isEmpty || tag == tag.toUpperCase()) return null;
    return tag[0].toUpperCase() + tag.substring(1);
  }

  /// "DAY 2 · MON, DEC 8 · DAVAO CITY", with Add stop and a collapse chevron. The
  /// date is shown only when the trip has a start date; the place is the day's
  /// own city title, since stops carry no separate district.
  Widget _buildDayHeader(
    ItineraryTrip trip,
    ItineraryDay day,
    int index,
    bool collapsed,
  ) {
    final city = day.cityTitle
        .replaceFirst(
          RegExp(r'^Day\s+\d+(?:\s*[•·\-]\s*)?', caseSensitive: false),
          '',
        )
        .trim();
    final date = _dayDateLabel(trip, day.dayNumber);
    final label = [
      'DAY ${day.dayNumber}',
      if (date != null) date.toUpperCase(),
      if (city.isNotEmpty) city.toUpperCase(),
    ].join(' · ');
    void toggle() => setState(() {
          if (!_collapsedDays.remove(day.dayNumber)) {
            _collapsedDays.add(day.dayNumber);
          }
        });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: InkWell(
                key: ValueKey('day-header-${day.dayNumber}'),
                onTap: toggle,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      letterSpacing: 0.6,
                      fontWeight: FontWeight.w800,
                      color: day.isContinuationDay
                          ? LakbayColors.textSecondary
                          : LakbayColors.tealDeep,
                    ),
                  ),
                ),
              ),
            ),
            if (!collapsed)
              TextButton.icon(
                onPressed: () => _showAddStopDialog(index),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.standard,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text(
                  'Add stop',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            IconButton(
              tooltip: collapsed ? 'Show this day' : 'Hide this day',
              visualDensity: VisualDensity.standard,
              onPressed: toggle,
              icon: Icon(
                collapsed
                    ? Icons.keyboard_arrow_down_rounded
                    : Icons.keyboard_arrow_up_rounded,
                color: LakbayColors.textMuted,
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (day.totalHours != null && !day.isContinuationDay)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: day.overloadWarning != null
                      ? Colors.amber.shade100
                      : LakbayColors.canvasBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${day.totalHours!.toStringAsFixed(1)} h',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: day.overloadWarning != null
                        ? Colors.deepOrange
                        : LakbayColors.tealDeep,
                  ),
                ),
              ),
            if (day.wmoWeatherCode != null && day.tempCelsius != null)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset(
                    'assets/png/weather/${day.wmoWeatherCode}.png',
                    width: 22,
                    height: 22,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    formatTemperature(day.tempCelsius, widget.repo.temperatureUnit),
                    style: const TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                ],
              ),
            if (!collapsed && _activeTrip.backendTripId != null && index == 0)
              IconButton(
                tooltip: 'Timeline revision history',
                visualDensity: VisualDensity.standard,
                onPressed: () => TripTimelineDrawer.show(
                  context,
                  repo: widget.repo,
                  backendTripId: _activeTrip.backendTripId!,
                  onRestored: _loadLiveDetails,
                ),
                icon: const Icon(Icons.history_rounded,
                    color: LakbayColors.tealDeep, size: 20),
              ),
            if (!collapsed)
              IconButton(
                tooltip: 'See this day on the map',
                visualDensity: VisualDensity.standard,
                onPressed: () => _openFullRouteMap(dayIndex: index),
                icon: const Icon(Icons.map_outlined,
                    color: LakbayColors.tealAccent, size: 20),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildDayByDayTab(ItineraryTrip trip) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 96),
      itemCount: trip.days.length + 1,
      itemBuilder: (context, idx) {
        if (idx == 0) {
          final canOptimize =
              trip.routeWaypoints.length >= 2 || trip.days.length >= 2;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildForecastNote(trip),
              Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Customize Daily Stops',
                    style: TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontWeight: FontWeight.w700,
                      fontSize: 17,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: canOptimize && !_isRefining
                      ? _handleOptimizeRoute
                      : null,
                  icon: _isRefining
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.alt_route_rounded, size: 17),
                  label: const Text('Reorder stops'),
                ),
              ],
            ),
          ),
            ],
          );
        }
        final index = idx - 1;
        final day = trip.days[index];
        final collapsed = _collapsedDays.contains(day.dayNumber);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (day.transportFromPrevious != null && !day.isContinuationDay)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: LakbayColors.tealWash.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.asset(
                      _transitSprite(day.transportFromPrevious!),
                      width: 18,
                      height: 18,
                      errorBuilder: (_, _, _) => const Icon(
                        Icons.directions_car_rounded,
                        size: 16,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      day.transportDuration ?? 'Transit leg included',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                  ],
                ),
              ),
            LakbayEntrance(
              key: ValueKey('trip-day-entrance-${day.dayNumber}'),
              child: Container(
                margin: const EdgeInsets.only(bottom: 18),
                padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: day.overloadWarning != null
                      ? Colors.amber.shade400
                      : LakbayColors.cardBorder,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildDayHeader(trip, day, index, collapsed),
                  if (!collapsed) ...[
                  if (day.isContinuationDay) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: LakbayColors.tealWash,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        'Leisure / Continuation Day — no road transit required',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: LakbayColors.tealDeep,
                        ),
                      ),
                    ),
                  ],
                  if (day.overloadWarning != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade50,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.amber.shade300),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.schedule_rounded,
                            size: 17,
                            color: Colors.deepOrange,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              day.overloadWarning!,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Colors.deepOrange,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: _isRefining ? null : _handleAddDayReplan,
                            child: const Text('Add a day'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    day.summary,
                    style: const TextStyle(
                      fontSize: 13,
                      color: LakbayColors.textSecondary,
                    ),
                  ),
                  const Divider(height: 22),
                  ReorderableListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    buildDefaultDragHandles: false,
                    itemCount: day.stops.length,
                    onReorder: (oldIdx, newIdx) =>
                        _reorderStop(index, oldIdx, newIdx),
                    itemBuilder: (context, sIdx) {
                      final stop = day.stops[sIdx];
                      final nonStayIdx = stop.category == 'stay'
                          ? -1
                          : day.stops
                              .sublist(0, sIdx)
                              .where((s) => s.category != 'stay')
                              .length;
                      final markerId = nonStayIdx >= 0
                          ? 'stop_${day.dayNumber}_$nonStayIdx'
                          : 'day_${day.dayNumber}';
                      final isFocused = _focusedMarkerId == markerId;
                      final isLast = sIdx == day.stops.length - 1;
                      final place = widget.repo.catalogPlaceForStop(stop.title);
                      final saysFree = stop.costEstimateUsd <= 0 &&
                          (place?.entranceFee ?? '').toLowerCase().contains('free');
                      final railColor = stop.category == 'stay'
                          ? LakbayColors.cocoaOrange
                          : LakbayColors.primary;
                      return Column(
                        key: ValueKey('day_${day.dayNumber}_stop_${sIdx}_${stop.title}'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (sIdx > 0 &&
                              stop.travelFromPrevMinutes != null &&
                              stop.travelFromPrevMinutes! > 0)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8, left: 32),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: LakbayColors.tealWash.withValues(alpha: 0.55),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      stop.isSeaCrossingFromPrev ||
                                              stop.travelFromPrevMode ==
                                                  TransportMode.ferry
                                          ? Icons.directions_boat_rounded
                                          : Icons.directions_car_outlined,
                                      size: 13.5,
                                      color: LakbayColors.tealDeep,
                                    ),
                                    const SizedBox(width: 6),
                                    // Wraps on a narrow phone instead of running past the edge.
                                    Flexible(
                                      child: Text(
                                        '${stop.isSeaCrossingFromPrev ? 'Boat + drive' : 'Drive'}: ~${stop.travelFromPrevMinutes} min'
                                        '${stop.travelFromPrevKm != null ? ' (${stop.travelFromPrevKm!.toStringAsFixed(1)} km)' : ''}',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: LakbayColors.tealDeep,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(
                                  width: 26,
                                  child: Column(
                                    children: [
                                      const SizedBox(height: 12),
                                      Container(
                                        width: 22,
                                        height: 22,
                                        decoration: BoxDecoration(
                                          color: railColor,
                                          shape: BoxShape.circle,
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(
                                          '${sIdx + 1}',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                      if (!isLast)
                                        Expanded(
                                          child: Container(
                                            width: 2,
                                            margin: const EdgeInsets.symmetric(
                                              vertical: 4,
                                            ),
                                            color: LakbayColors.cardBorder,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: ItineraryStopCard(
                                    stop: stop,
                                    dragIndex: sIdx,
                                    isFocused: isFocused,
                                    stayLengthLabel: _stayLengthLabel(
                                      stop.stayDurationType,
                                    ),
                                    thumbnail: place == null
                                        ? null
                                        : LakbayNetworkOrAssetImage(
                                            networkUrl: place.hasRemoteThumbnail
                                                ? place.thumbnailUrl
                                                : null,
                                            assetPath: place.localAssetPath,
                                            category: place.tag ?? stop.category,
                                            width: 56,
                                            height: 56,
                                          ),
                                    kindLabel: _stopKindLabel(place),
                                    district: place?.district,
                                    priceLabel: stop.costEstimateUsd > 0
                                        ? '~${widget.repo.formatPrice(stop.costEstimateUsd)}'
                                        : (saysFree ? 'Free' : null),
                                    isFree: saysFree,
                                    onTapFocus: () => _focusOnMapStop(
                                      dayIndex: index,
                                      dayNumber: day.dayNumber,
                                      markerId: markerId,
                                      lat: stop.lat,
                                      lng: stop.lng,
                                    ),
                                    onTogglePin: () =>
                                        _toggleStopPin(index, sIdx),
                                    onEdit: () => _editStop(index, sIdx),
                                    onRemove: () => _removeStop(index, sIdx),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  ],
                ],
              ),
            ),
            ),
          ],
        );
      },
    );
  }

  String _stayRangeLabel(({double min, double max}) r) {
    String f(double php) => widget.repo.formatPrice(php / widget.repo.phpPerUsd);
    return r.min == r.max ? f(r.min) : '${f(r.min)} – ${f(r.max)}';
  }

  Widget _buildStaysAndFlightsTab(ItineraryTrip trip) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      children: [
        if (trip.flights.isNotEmpty) ...[
          const Text(
            'Flights to Davao International (DVO)',
            style: TextStyle(
              fontFamily: 'FigGrotesk',
              fontWeight: FontWeight.w700,
              fontSize: 19,
            ),
          ),
          const SizedBox(height: 12),
          ...trip.flights.map(
            (f) => Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: LakbayColors.cardBorder),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: LakbayColors.primaryLight,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.flight_takeoff_rounded,
                        color: LakbayColors.primary),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${f.originCode} ↔ ${f.destinationCode} • ${f.duration}',
                          style: const TextStyle(
                            fontFamily: 'FigGrotesk',
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                        ),
                        Text(
                          '${f.airline} (${f.isDirect ? "Direct" : "1 Stop"})',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: LakbayColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        widget.repo.formatPrice(f.priceRoundtripUsd),
                        style: const TextStyle(
                          fontFamily: 'FigGrotesk',
                          fontWeight: FontWeight.w700,
                          fontSize: 17,
                          color: LakbayColors.tealDeep,
                        ),
                      ),
                      const Text(
                        'per traveler',
                        style:
                            TextStyle(fontSize: 11, color: LakbayColors.textMuted),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
        ] else ...[
          Container(
            margin: const EdgeInsets.only(bottom: 18),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: LakbayColors.cardBorder),
            ),
            child: const Row(
              children: [
                Icon(Icons.directions_bus_rounded,
                    color: LakbayColors.tealAccent, size: 26),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Regional Land & Ferry Transit',
                        style: TextStyle(
                          fontFamily: 'FigGrotesk',
                          fontWeight: FontWeight.w700,
                          fontSize: 15.5,
                          color: LakbayColors.tealDeep,
                        ),
                      ),
                      SizedBox(height: 3),
                      Text(
                        'Departing within Davao Region — no domestic airfare needed. Use buses, L300 vans, ferries (Sasa/Sta. Ana Wharf), or private car.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: LakbayColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        const Text(
          'Places to stay',
          style: TextStyle(
            fontFamily: 'FigGrotesk',
            fontWeight: FontWeight.w700,
            fontSize: 19,
          ),
        ),
        const SizedBox(height: 6),
        if (HotelOffer.nightlyRangePhp(trip.hotels) case final range?)
          Padding(
            key: const ValueKey('stays-price-range'),
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              '${_stayRangeLabel(range)} per night · catalog prices, '
              'not live availability',
              style: const TextStyle(
                fontSize: 12.5,
                color: LakbayColors.textSecondary,
              ),
            ),
          )
        else
          const SizedBox(height: 6),
        if (trip.hotels.isEmpty)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: LakbayColors.cardBorder),
            ),
            child: const Text(
              'No stays are listed for this place yet.',
              style: TextStyle(
                fontSize: 13.5,
                color: LakbayColors.textSecondary,
              ),
            ),
          ),
        ...trip.hotels.map(
          (h) => Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: LakbayColors.cardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.hotel_rounded,
                        color: LakbayColors.tealDeep, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        h.name,
                        style: const TextStyle(
                          fontFamily: 'FigGrotesk',
                          fontWeight: FontWeight.w700,
                          fontSize: 17,
                        ),
                      ),
                    ),
                    // Only when the catalog has a rating.
                    if (h.rating != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: LakbayColors.tealDeep,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '${h.rating} ★',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    if (h.stars != null) '★' * h.stars!,
                    if (h.capacity != null) 'Sleeps ${h.capacity}',
                    h.sourceLabel,
                  ].join(' • '),
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: LakbayColors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: h.facilities
                      .map(
                        (fac) => Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: LakbayColors.canvasBg,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            fac,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: LakbayColors.textSecondary,
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        h.pricePhp == null
                            ? 'Price not listed'
                            : [
                                widget.repo.formatCurrencyAmount(h.pricePhp!),
                                if ((h.chargingUnitLabel ?? '').trim().isNotEmpty)
                                  h.chargingUnitLabel!.trim(),
                              ].join(' '),
                        style: const TextStyle(
                          fontFamily: 'FigGrotesk',
                          fontWeight: FontWeight.w700,
                          fontSize: 16.5,
                          color: LakbayColors.tealDeep,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () {
                        widget.repo.saveTripToMyTrips(trip);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Pinned ${h.name} reference to "${trip.title}"!'),
                            backgroundColor: LakbayColors.tealAccent,
                          ),
                        );
                      },
                      style: OutlinedButton.styleFrom(
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                      icon: const Icon(Icons.bookmark_added_outlined, size: 16),
                      label: const Text('Pin Stay'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (trip.effectiveBackendDestinationIds.any(
          (id) => widget.repo.transportRatesForDestination(id).isNotEmpty,
        )) ...[
          const SizedBox(height: 4),
          const Text(
            'Local fares from the Lakbay catalog',
            style: TextStyle(
              fontFamily: 'FigGrotesk',
              fontWeight: FontWeight.w700,
              fontSize: 19,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Listed rates for these places. Actual fares can differ.',
            style: TextStyle(fontSize: 12.5, color: LakbayColors.textSecondary),
          ),
          const SizedBox(height: 10),
        ],
        for (final destId in trip.effectiveBackendDestinationIds)
          ...widget.repo.transportRatesForDestination(destId).map((tr) {
            final lowerMode = '${tr.vehicleType} ${tr.transportMode}'.toLowerCase();
            final icon = lowerMode.contains('ferry') || lowerMode.contains('boat')
                ? Icons.directions_boat_rounded
                : (lowerMode.contains('private') ||
                        lowerMode.contains('car') ||
                        lowerMode.contains('van') ||
                        lowerMode.contains('taxi') ||
                        lowerMode.contains('grab'))
                    ? Icons.directions_car_rounded
                    : Icons.directions_bus_rounded;
            final modePretty = tr.transportMode
                .replaceAll('_', ' ')
                .trim();
            final showMode = modePretty.isNotEmpty &&
                !tr.vehicleType.toLowerCase().contains(modePretty.toLowerCase()) &&
                modePretty.toLowerCase() != 'private vehicle';
            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: LakbayColors.cardBorder),
              ),
              child: Row(
                children: [
                  Icon(icon, color: LakbayColors.tealDeep),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          showMode
                              ? '${tr.vehicleType} ($modePretty)'
                              : tr.vehicleType,
                          style: const TextStyle(
                            fontFamily: 'FigGrotesk',
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                        Text(
                          '${tr.routeFrom} → ${tr.routeTo}${tr.durationText != null ? ' • ${tr.durationText}' : ''}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: LakbayColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    widget.repo.formatCurrencyAmount(tr.pricePhp),
                    style: const TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontWeight: FontWeight.w700,
                      fontSize: 15.5,
                      color: LakbayColors.primary,
                    ),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _buildInfoChip({
    required Widget iconWidget,
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: LakbayColors.cardBorder),
        ),
        child: Column(
          children: [
            iconWidget,
            const SizedBox(height: 4),
            Text(
              label,
              style: const TextStyle(
                fontSize: 11,
                color: LakbayColors.textMuted,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: 'FigGrotesk',
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ],
        ),
    );
  }
}
