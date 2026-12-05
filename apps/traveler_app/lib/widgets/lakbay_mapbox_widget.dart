import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import '../models/travel_models.dart';
import '../services/lakbay_api_catalog_service.dart';
import '../services/location_service.dart';
import '../services/mapbox_service.dart';
import '../services/travel_repository.dart';
import '../theme/lakbay_theme.dart';
import 'route_trail.dart';

/// How map pins are drawn. [dots] is for browsing many places: every pin is a
/// small round dot and only the selected one opens into its photo card.
enum LakbayPinStyle { classic, dots }

class LakbayMapMarker {
  final String id;
  final double lat;
  final double lng;
  final String badgeText;
  final String title;
  final String? subtitle;
  final String? imageUrl;
  final String? imageAsset;
  final bool isPrimary;
  final bool isOrigin;
  final bool isDestination;
  final bool isUserLocation;
  final bool isCompact;

  /// A catalog place near the trip but not part of it: drawn small and muted.
  final bool isNearby;
  final int? dayNumber;
  final bool isFerryPier;

  /// The place is already in the traveler's trip: its dot is orange, not teal.
  final bool isInTrip;

  const LakbayMapMarker({
    required this.id,
    required this.lat,
    required this.lng,
    this.badgeText = '',
    required this.title,
    this.subtitle,
    this.imageUrl,
    this.imageAsset,
    this.isPrimary = false,
    this.isOrigin = false,
    this.isDestination = false,
    this.isUserLocation = false,
    this.isCompact = false,
    this.isNearby = false,
    this.dayNumber,
    this.isFerryPier = false,
    this.isInTrip = false,
  });

  bool get hasThumbnail =>
      (imageUrl != null && imageUrl!.trim().isNotEmpty) ||
      (imageAsset != null && imageAsset!.trim().isNotEmpty);
}

class LakbayMapboxMap extends StatefulWidget {
  final TravelRepository repo;
  final double initialLat;
  final double initialLng;
  final double initialZoom;
  final List<GeoPoint> routePoints;
  final List<GeoPoint> roadGeometry;

  /// On-foot access trails (one line per place) drawn as a dashed brown line.
  final List<List<GeoPoint>> trails;

  /// A short note about the trails (for example that a place has none).
  final String? trailNotice;

  /// Road/sea parts from a pier-aware route. When set, it replaces
  /// [roadGeometry]: roads are solid, boat crossings dashed blue, and
  /// estimated parts dashed grey with no vehicle on them.
  final List<RouteSegmentGeometry> routeSegments;
  /// Why part or all of the road route is missing, from the route API.
  /// Replaces the generic "road route unavailable" notice when set.
  final String? routeNotice;
  final List<LakbayMapMarker> markers;

  /// Live GPS fix drawn as a moving dot with heading and accuracy circle.
  final LivePosition? livePosition;

  /// Optional walked/driven GPS breadcrumb path drawn behind [livePosition].
  final List<GeoPoint> liveBreadcrumb;

  /// Keep the camera centered on [livePosition]. Panning the map turns it off
  /// through [onFollowUserChanged].
  final bool followUser;
  final ValueChanged<bool>? onFollowUserChanged;
  final String? selectedMarkerId;
  final ValueChanged<LakbayMapMarker>? onMarkerTap;
  final void Function(double lat, double lng)? onMapTap;
  final bool showControls;

  /// With [showControls], draw only a small Satellite and recenter cluster.
  final bool compactControls;
  final LakbayPinStyle pinStyle;
  final bool interactive;
  final bool animateRoute;
  final bool clampToDavao;
  final double borderRadius;
  final double controlsBottomOffset;
  final double controlsTopOffset;
  final double? legendBottomOffset;
  final bool isFullScreen;
  final VoidCallback? onFullScreenToggle;
  final int? focusedDayNumber;
  final bool showLegend;
  final EdgeInsets boundsPadding;
  final bool isLoadingRoute;
  final String? routeError;
  final VoidCallback? onRetryRoute;
  final RouteTrafficInfo? routeTraffic;
  final List<RoadRouteSegment> detailSegments;
  final String travelMode;
  final double followLatOffset;
  final ValueChanged<({bool isFlying, bool isPaused, bool canReplay})>?
      onFlyRouteStateChanged;

  const LakbayMapboxMap({
    super.key,
    required this.repo,
    required this.initialLat,
    required this.initialLng,
    this.initialZoom = 8.4,
    this.routePoints = const [],
    this.roadGeometry = const [],
    this.trails = const [],
    this.trailNotice,
    this.routeSegments = const [],
    this.routeNotice,
    this.markers = const [],
    this.livePosition,
    this.liveBreadcrumb = const [],
    this.followUser = false,
    this.onFollowUserChanged,
    this.selectedMarkerId,
    this.onMarkerTap,
    this.onMapTap,
    this.showControls = true,
    this.compactControls = false,
    this.pinStyle = LakbayPinStyle.classic,
    this.interactive = true,
    this.animateRoute = true,
    this.clampToDavao = false,
    this.borderRadius = 20,
    this.controlsBottomOffset = 36,
    this.controlsTopOffset = 10,
    this.legendBottomOffset,
    this.isFullScreen = false,
    this.onFullScreenToggle,
    this.focusedDayNumber,
    this.showLegend = false,
    this.boundsPadding = const EdgeInsets.fromLTRB(40, 72, 40, 72),
    this.isLoadingRoute = false,
    this.routeError,
    this.onRetryRoute,
    this.routeTraffic,
    this.detailSegments = const [],
    this.travelMode = 'driving',
    this.followLatOffset = 0.0,
    this.onFlyRouteStateChanged,
  });

  @override
  State<LakbayMapboxMap> createState() => LakbayMapboxMapState();
}

class LakbayMapboxMapState extends State<LakbayMapboxMap>
    with TickerProviderStateMixin {
  late double _centerLat;
  late double _centerLng;
  late double _zoom;

  double get currentLat => _centerLat;
  double get currentLng => _centerLng;
  double get currentZoom => _zoom;

  late AnimationController _cameraAnimController;
  late AnimationController _pulseController;
  late AnimationController _liveDotAnimController;
  LivePosition? _fromLivePos;
  LivePosition? _toLivePos;
  LivePosition? _renderedLivePos;
  late RouteTrail _trail;
  late RouteTrailController _trailController;
  bool _trailInitializedDeps = false;
  Size? _lastViewportSize;

  RouteTrailController get trailController => _trailController;

  double _startLat = 0;
  double _startLng = 0;
  double _startZoom = 8.4;
  double _targetLat = 0;
  double _targetLng = 0;
  double _targetZoom = 8.4;
  double _gestureStartZoom = 8.4;
  Offset _prevFocalPoint = Offset.zero;

  RouteTrail _buildTrailFromWidget() {
    final congestion = widget.routeTraffic?.congestionSegments ?? const [];
    if (widget.routeSegments.isNotEmpty) {
      return RouteTrail.fromRoute(
        segments: widget.routeSegments,
        waypoints: widget.routePoints,
        congestionSegments: congestion,
        detailSegments: widget.detailSegments,
      );
    }
    if (_hasRoutedGeometry) {
      return RouteTrail.fromRoute(
        segments: const [],
        roadGeometry: widget.roadGeometry,
        waypoints: widget.routePoints,
        congestionSegments: congestion,
        detailSegments: widget.detailSegments,
      );
    }
    return RouteTrail.empty();
  }

  bool get _showTrafficColors =>
      widget.repo.showLiveTraffic &&
      widget.repo.canToggleLiveTraffic &&
      (widget.routeTraffic?.isLive ?? false) &&
      (widget.routeTraffic?.hasCongestionData ?? false);

  bool _followVehicle = false;
  bool _flyPaused = false;
  ({bool isFlying, bool isPaused, bool canReplay})? _lastFlyState;

  void _notifyFlyState() {
    final next = (
      isFlying: _followVehicle && _trailController.isPlaying,
      isPaused: _flyPaused,
      canReplay: _trail.hasAnimatedTrail && _trailController.isSettled,
    );
    if (_lastFlyState == next) return;
    _lastFlyState = next;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onFlyRouteStateChanged?.call(next);
    });
  }

  /// Starts a synchronized vehicle-following Fly Route from the start of the trail.
  bool startFlyRoute() {
    if (!_trail.hasAnimatedTrail) return false;
    _cameraAnimController.stop();
    _followVehicle = true;
    _flyPaused = false;
    _trailController.replay();
    _notifyFlyState();
    return true;
  }

  /// Toggles pause/resume for the synchronized Fly Route animation.
  void toggleFlyRoutePause() {
    if (!_trail.hasAnimatedTrail) return;
    if (_trailController.isPlaying) {
      _trailController.pause();
      _followVehicle = false;
      _flyPaused = true;
      _notifyFlyState();
    } else if (_flyPaused && !_trailController.isSettled) {
      _cameraAnimController.stop();
      _followVehicle = true;
      _flyPaused = false;
      _trailController.play();
      _notifyFlyState();
    } else {
      startFlyRoute();
    }
  }

  void _onTrailTick() {
    if (!mounted) return;
    if (_followVehicle && _trailController.isPlaying) {
      final pt = _trailController.currentPoint;
      if (pt != null) {
        final targetLat = pt.lat - widget.followLatOffset;
        final targetLng = pt.lng;
        final targetZoom = math.max(_zoom, 11.4);
        setState(() {
          _centerLat = _centerLat + (targetLat - _centerLat) * 0.18;
          _centerLng = _centerLng + (targetLng - _centerLng) * 0.18;
          _zoom = _zoom + (targetZoom - _zoom) * 0.12;
        });
      }
    }
    if (_trailController.isSettled && (_followVehicle || _flyPaused)) {
      _followVehicle = false;
      _flyPaused = false;
    }
    _notifyFlyState();
  }

  void replayTrail() => _trailController.replay();

  void seekTrailToDay(int dayNumber) => _trailController.seekToDay(dayNumber);

  @override
  void initState() {
    super.initState();
    _centerLat = widget.initialLat;
    _centerLng = widget.initialLng;
    _zoom = widget.initialZoom;

    _cameraAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 620),
    )..addListener(() {
        final t = Curves.easeInOutCubic.transform(_cameraAnimController.value);
        setState(() {
          _centerLat = _startLat + (_targetLat - _startLat) * t;
          _centerLng = _startLng + (_targetLng - _startLng) * t;
          _zoom = _startZoom + (_targetZoom - _startZoom) * t;
        });
      });

    _trail = _buildTrailFromWidget();
    _trailController = RouteTrailController(
      vsync: this,
      trail: _trail,
      disableAnimations: !widget.animateRoute,
      autoPlay: false,
    )..addListener(_onTrailTick);

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();

    _toLivePos = widget.livePosition;
    _renderedLivePos = widget.livePosition;
    _liveDotAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    )..addListener(_onLiveDotTick);
  }

  void _onLiveDotTick() {
    final from = _fromLivePos;
    final to = _toLivePos;
    if (to == null) return;
    if (from == null) {
      setState(() => _renderedLivePos = to);
      return;
    }
    final t = Curves.easeOutCubic.transform(_liveDotAnimController.value);
    double? heading = to.headingDegrees ?? from.headingDegrees;
    if (from.headingDegrees != null && to.headingDegrees != null) {
      var diff = (to.headingDegrees! - from.headingDegrees!) % 360.0;
      if (diff > 180.0) diff -= 360.0;
      if (diff < -180.0) diff += 360.0;
      heading = (from.headingDegrees! + diff * t + 360.0) % 360.0;
    }
    setState(() {
      _renderedLivePos = LivePosition(
        lat: from.lat + (to.lat - from.lat) * t,
        lng: from.lng + (to.lng - from.lng) * t,
        accuracyMeters:
            from.accuracyMeters + (to.accuracyMeters - from.accuracyMeters) * t,
        headingDegrees: heading,
        speedMetersPerSecond: to.speedMetersPerSecond,
        timestamp: to.timestamp,
      );
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableSystemAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final disableAnim = disableSystemAnim || !widget.animateRoute;
    if (disableSystemAnim) {
      if (_pulseController.isAnimating) {
        _pulseController.stop();
        _pulseController.value = 0.0;
      }
    } else if (!_pulseController.isAnimating) {
      _pulseController.repeat();
    }
    if (!_trailInitializedDeps) {
      _trailInitializedDeps = true;
      _trailController.updateTrail(
        _trail,
        disableAnimations: disableAnim,
        autoPlay: widget.animateRoute && !disableSystemAnim,
      );
      if (widget.animateRoute &&
          !disableSystemAnim &&
          _trail.hasAnimatedTrail &&
          !_trailController.isPlaying) {
        _trailController.replay();
      }
    } else if (disableAnim != _trailController.disableAnimations) {
      _trailController.updateTrail(
        _trail,
        disableAnimations: disableAnim,
        autoPlay: !disableAnim,
      );
    }
  }

  @override
  void didUpdateWidget(covariant LakbayMapboxMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedMarkerId != null &&
        widget.selectedMarkerId != oldWidget.selectedMarkerId) {
      final found = widget.markers
          .where((m) => m.id == widget.selectedMarkerId)
          .firstOrNull;
      if (found != null) {
        flyTo(found.lat, found.lng, zoom: math.max(_zoom, 9.6));
      }
    }
    final live = widget.livePosition;
    final followJustEnabled = widget.followUser && !oldWidget.followUser;
    if (live != oldWidget.livePosition) {
      if (live == null) {
        _fromLivePos = null;
        _toLivePos = null;
        _renderedLivePos = null;
      } else {
        _fromLivePos = _renderedLivePos ?? oldWidget.livePosition ?? live;
        _toLivePos = live;
        _liveDotAnimController.forward(from: 0);
      }
    }
    if (live != null &&
        widget.followUser &&
        (followJustEnabled ||
            live.lat != oldWidget.livePosition?.lat ||
            live.lng != oldWidget.livePosition?.lng)) {
      flyTo(
        live.lat - (widget.followUser ? widget.followLatOffset : 0.0),
        live.lng,
        zoom: followJustEnabled ? math.max(_zoom, 15.0) : _zoom,
      );
    }

    final disableSystemAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final disableAnim = disableSystemAnim || !widget.animateRoute;
    final nextTrail = _buildTrailFromWidget();
    final segmentsChanged =
        widget.routeSegments.length != oldWidget.routeSegments.length ||
            !_sameRouteSegments(widget.routeSegments, oldWidget.routeSegments);
    final geometryChanged =
        widget.roadGeometry.length != oldWidget.roadGeometry.length ||
            (widget.roadGeometry.isNotEmpty &&
                oldWidget.roadGeometry.isNotEmpty &&
                (widget.roadGeometry.first != oldWidget.roadGeometry.first ||
                    widget.roadGeometry.last != oldWidget.roadGeometry.last));
    final changed =
        segmentsChanged ||
            geometryChanged ||
            (nextTrail.totalAnimatedMeters - _trail.totalAnimatedMeters).abs() > 1.0 ||
            nextTrail.animatedLegs.length != _trail.animatedLegs.length ||
            nextTrail.estimatedLegs.length != _trail.estimatedLegs.length ||
            widget.animateRoute != oldWidget.animateRoute ||
            widget.routeTraffic?.status != oldWidget.routeTraffic?.status ||
            widget.routeTraffic?.congestionSegments.length !=
                oldWidget.routeTraffic?.congestionSegments.length;
    if (changed) {
      _trail = nextTrail;
      _trailController.updateTrail(
        _trail,
        disableAnimations: disableAnim,
        autoPlay: widget.animateRoute && !disableSystemAnim,
      );
    }
  }

  /// True only when every drawn part follows provider geometry.
  bool get _hasRoutedGeometry => widget.routeSegments.isNotEmpty
      ? widget.routeSegments.every((segment) => !segment.isEstimated)
      : widget.roadGeometry.length >= 2;

  bool _sameRouteSegments(
    List<RouteSegmentGeometry> a,
    List<RouteSegmentGeometry> b,
  ) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i].mode != b[i].mode ||
          a[i].isEstimated != b[i].isEstimated ||
          a[i].points.length != b[i].points.length ||
          (a[i].points.isNotEmpty &&
              (a[i].points.first != b[i].points.first ||
                  a[i].points.last != b[i].points.last))) {
        return false;
      }
    }
    return true;
  }

  void flyTo(double lat, double lng, {double? zoom}) {
    _startLat = _centerLat;
    _startLng = _centerLng;
    _startZoom = _zoom;

    if (widget.clampToDavao) {
      final (cLat, cLng) = MapboxService.clampToDavaoRegion(lat, lng);
      _targetLat = cLat;
      _targetLng = cLng;
    } else {
      _targetLat = lat.clamp(-84.0, 84.0);
      _targetLng = ((lng + 180.0) % 360.0) - 180.0;
    }
    _targetZoom = (zoom ?? _zoom).clamp(4.0, 17.5);
    _cameraAnimController.forward(from: 0);
  }

  void fitBounds({List<GeoPoint>? points}) {
    final List<GeoPoint> pts;
    if (points != null) {
      pts = points;
    } else {
      final routePts = <GeoPoint>[
        ...widget.routePoints,
        for (final seg in widget.routeSegments) ...seg.points,
        if (widget.routeSegments.isEmpty) ...widget.roadGeometry,
      ];
      pts = <GeoPoint>[
        ...routePts,
        for (final m in widget.markers)
          if (!m.isNearby &&
              (!m.isUserLocation ||
                  routePts.isEmpty ||
                  routePts.any(
                    (p) =>
                        MapboxService.haversineKm(p.lat, p.lng, m.lat, m.lng) <=
                        120.0,
                  )))
            GeoPoint(lat: m.lat, lng: m.lng),
      ];
    }
    if (pts.isEmpty) {
      flyTo(widget.initialLat, widget.initialLng, zoom: widget.initialZoom);
      return;
    }
    final (cLat, cLng, cZoom) = MapboxService.computeBoundsCenterAndZoom(
      pts,
      viewportSize: _lastViewportSize,
      padding: widget.boundsPadding,
    );
    flyTo(cLat, cLng, zoom: cZoom);
  }

  @override
  void dispose() {
    _cameraAnimController.dispose();
    _trailController.removeListener(_onTrailTick);
    _trailController.dispose();
    _pulseController.dispose();
    _liveDotAnimController.removeListener(_onLiveDotTick);
    _liveDotAnimController.dispose();
    super.dispose();
  }

  Offset _latLngToViewportOffset(double lat, double lng, Size viewportSize) {
    final int tileZ = _zoom.floor().clamp(1, 16);
    final double scale = math.pow(2.0, _zoom - tileZ).toDouble();
    final double tileSize = 256.0 * scale;

    final (centerTileX, centerTileY) =
        MapboxService.latLngToTileXY(_centerLat, _centerLng, tileZ.toDouble());
    final (ptTileX, ptTileY) =
        MapboxService.latLngToTileXY(lat, lng, tileZ.toDouble());

    final dx = (ptTileX - centerTileX) * tileSize + (viewportSize.width / 2.0);
    final dy =
        (ptTileY - centerTileY) * tileSize + (viewportSize.height / 2.0);
    return Offset(dx, dy);
  }

  (double lat, double lng) _viewportOffsetToLatLng(
    Offset offset,
    Size viewportSize,
  ) {
    final int tileZ = _zoom.floor().clamp(1, 16);
    final double scale = math.pow(2.0, _zoom - tileZ).toDouble();
    final double tileSize = 256.0 * scale;

    final (centerTileX, centerTileY) =
        MapboxService.latLngToTileXY(_centerLat, _centerLng, tileZ.toDouble());
    final ptTileX =
        centerTileX + (offset.dx - viewportSize.width / 2.0) / tileSize;
    final ptTileY =
        centerTileY + (offset.dy - viewportSize.height / 2.0) / tileSize;
    return MapboxService.tileXYToLatLng(ptTileX, ptTileY, tileZ.toDouble());
  }

  void _handleScaleStart(ScaleStartDetails details) {
    if (!widget.interactive) return;
    if (widget.followUser) widget.onFollowUserChanged?.call(false);
    if (_followVehicle) {
      _followVehicle = false;
      _flyPaused = true;
      _trailController.pause();
      _notifyFlyState();
    }
    _cameraAnimController.stop();
    _gestureStartZoom = _zoom;
    _prevFocalPoint = details.localFocalPoint;
  }

  void _handleScaleUpdate(ScaleUpdateDetails details, Size viewportSize) {
    if (!widget.interactive) return;
    final panDelta = details.localFocalPoint - _prevFocalPoint;
    _prevFocalPoint = details.localFocalPoint;

    final (cX, cY) =
        MapboxService.latLngToTileXY(_centerLat, _centerLng, _zoom);
    var shiftedCenterX = cX - (panDelta.dx / 256.0);
    var shiftedCenterY = cY - (panDelta.dy / 256.0);

    final newZoom = (details.scale - 1.0).abs() > 0.0005
        ? (_gestureStartZoom +
                (math.log(details.scale.clamp(0.2, 5.0)) / math.ln2))
            .clamp(4.0, 17.5)
        : _zoom;

    if ((newZoom - _zoom).abs() > 1e-4) {
      final fx =
          (details.localFocalPoint.dx - viewportSize.width / 2.0) / 256.0;
      final fy =
          (details.localFocalPoint.dy - viewportSize.height / 2.0) / 256.0;
      final zoomRatio = math.pow(2.0, newZoom - _zoom).toDouble();
      shiftedCenterX = (shiftedCenterX + fx) * zoomRatio - fx;
      shiftedCenterY = (shiftedCenterY + fy) * zoomRatio - fy;
    }

    final (newLat, newLng) =
        MapboxService.tileXYToLatLng(shiftedCenterX, shiftedCenterY, newZoom);

    setState(() {
      _zoom = newZoom;
      if (widget.clampToDavao) {
        final (cLat, cLng) = MapboxService.clampToDavaoRegion(newLat, newLng);
        _centerLat = cLat;
        _centerLng = cLng;
      } else {
        _centerLat = newLat.clamp(-84.0, 84.0);
        _centerLng = ((newLng + 180.0) % 360.0) - 180.0;
      }
    });
  }

  void _handlePointerScroll(PointerScrollEvent event, Size viewportSize) {
    if (!widget.interactive || event.scrollDelta.dy == 0) return;
    if (widget.followUser) widget.onFollowUserChanged?.call(false);
    if (_followVehicle) {
      _followVehicle = false;
      _flyPaused = true;
      _trailController.pause();
      _notifyFlyState();
    }
    _cameraAnimController.stop();
    final zoomStep = event.scrollDelta.dy < 0 ? 0.55 : -0.55;
    final newZoom = (_zoom + zoomStep).clamp(4.0, 17.5);
    if ((newZoom - _zoom).abs() < 1e-4) return;
    final (cX, cY) =
        MapboxService.latLngToTileXY(_centerLat, _centerLng, _zoom);
    final fx = (event.localPosition.dx - viewportSize.width / 2.0) / 256.0;
    final fy = (event.localPosition.dy - viewportSize.height / 2.0) / 256.0;
    final zoomRatio = math.pow(2.0, newZoom - _zoom).toDouble();
    final nextX = (cX + fx) * zoomRatio - fx;
    final nextY = (cY + fy) * zoomRatio - fy;
    final (newLat, newLng) =
        MapboxService.tileXYToLatLng(nextX, nextY, newZoom);
    setState(() {
      _zoom = newZoom;
      if (widget.clampToDavao) {
        final (cLat, cLng) = MapboxService.clampToDavaoRegion(newLat, newLng);
        _centerLat = cLat;
        _centerLng = cLng;
      } else {
        _centerLat = newLat.clamp(-84.0, 84.0);
        _centerLng = ((newLng + 180.0) % 360.0) - 180.0;
      }
    });
  }

  void _showMapboxConfigDialog() {
    final tokenController =
        TextEditingController(text: widget.repo.mapbox.accessToken);
    final staticPreviewUrl = widget.repo.mapbox.buildStaticRouteImageUrl(
      waypoints: widget.routePoints,
      centerLat: _centerLat,
      centerLng: _centerLng,
      zoom: _zoom,
      style: widget.repo.activeMapStyle,
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: 22,
          right: 22,
          top: 22,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: LakbayColors.tealWash,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.map_rounded,
                      color: LakbayColors.tealDeep),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Mapbox Style & API Configuration',
                        style: TextStyle(
                          fontFamily: 'FigGrotesk',
                          fontWeight: FontWeight.w700,
                          fontSize: 19,
                        ),
                      ),
                      Text(
                        'Configure MAPBOX_ACCESS_TOKEN for Davao vector tiles & Static Route API',
                        style: TextStyle(
                          fontSize: 12,
                          color: LakbayColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: tokenController,
              decoration: InputDecoration(
                labelText: 'MAPBOX_ACCESS_TOKEN (Public pk.eyJ1... token)',
                hintText: 'pk.eyJ1IjoieW91ci11c2VybmFtZSIsImEiOiJ...',
                prefixIcon: const Icon(Icons.key_rounded,
                    color: LakbayColors.primary),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (staticPreviewUrl != null)
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: LakbayColors.canvasBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Active Static Route API URL:\n$staticPreviewUrl',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: LakbayColors.tealDeep,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: () {
                widget.repo.setMapboxToken(tokenController.text);
                Navigator.of(ctx).pop();
                setState(() {});
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      widget.repo.mapbox.hasValidToken
                          ? 'Mapbox Access Token activated!'
                          : 'Using built-in Davao coastal map tiles (no pk. token set).',
                    ),
                    backgroundColor: LakbayColors.tealDeep,
                  ),
                );
              },
              icon: const Icon(Icons.check_circle_outline_rounded),
              label: const Text('Save Mapbox Settings'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.repo.activeMapStyle;
    final isDarkStyle = style == MapboxStylePreset.navigationNight ||
        style == MapboxStylePreset.satelliteStreets;

    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = Size(constraints.maxWidth, constraints.maxHeight);
          _lastViewportSize = size;
          final hasTrailData =
              _trail.hasAnimatedTrail || _trail.estimatedLegs.isNotEmpty;
          final effectiveRoute = _hasRoutedGeometry
              ? widget.roadGeometry
              : widget.routePoints;
          final projectedRoute = effectiveRoute
              .map((p) => _latLngToViewportOffset(p.lat, p.lng, size))
              .toList();
          final projectedAnimatedLegs = [
            for (final leg in _trail.animatedLegs)
              (
                leg,
                leg.points
                    .map((p) => _latLngToViewportOffset(p.lat, p.lng, size))
                    .toList(),
              ),
          ];
          final projectedEstimatedLegs = [
            for (final leg in _trail.estimatedLegs)
              (
                leg,
                leg.points
                    .map((p) => _latLngToViewportOffset(p.lat, p.lng, size))
                    .toList(),
              ),
          ];

          return Listener(
            onPointerSignal: (event) {
              if (event is PointerScrollEvent) {
                _handlePointerScroll(event, size);
              }
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleStart: widget.interactive ? _handleScaleStart : null,
              onScaleUpdate: widget.interactive
                  ? (details) => _handleScaleUpdate(details, size)
                  : null,
              onDoubleTap: widget.interactive
                  ? () => flyTo(_centerLat, _centerLng, zoom: _zoom + 1.1)
                  : null,
              onTapUp: widget.interactive && widget.onMapTap != null
                  ? (details) {
                      final (lat, lng) =
                          _viewportOffsetToLatLng(details.localPosition, size);
                      widget.onMapTap!(lat, lng);
                    }
                  : null,
              child: Stack(
              fit: StackFit.expand,
              children: [
                // 1. Stylized Ocean/Topographic Base Layer
                CustomPaint(
                  size: size,
                  painter: _MapGraticuleBackgroundPainter(
                    centerLat: _centerLat,
                    centerLng: _centerLng,
                    zoom: _zoom,
                    isDark: isDarkStyle,
                  ),
                ),

                // 2. Web-Mercator Slippy Raster Tiles (Mapbox Styles API or Carto Fallback)
                ..._buildSlippyTiles(size, style),

                // Access trails (the last stretch on foot), under the route.
                for (final trail in widget.trails)
                  if (trail.length >= 2)
                    CustomPaint(
                      size: size,
                      painter: _AccessTrailPainter(
                        points: [
                          for (final p in trail)
                            _latLngToViewportOffset(p.lat, p.lng, size),
                        ],
                      ),
                    ),

                // 3a. No road geometry: never draw a vehicle crossing land or sea.
                // Show only dashed stop-order connectors and say so.
                if (!hasTrailData && !widget.isLoadingRoute && projectedRoute.length >= 2)
                  CustomPaint(
                    size: size,
                    painter: _UnroutedConnectorPainter(
                      points: projectedRoute,
                      isDark: isDarkStyle,
                      isPublicTransit: widget.travelMode == 'public_transport',
                    ),
                  ),

                // 3b. Progressive per-day road trail + dashed boat crossings +
                //     static dashed grey estimated connectors (never animated).
                if (hasTrailData)
                  RepaintBoundary(
                    child: AnimatedBuilder(
                      animation: _trailController,
                      builder: (context, _) {
                        final activeLeg = _trailController.currentLeg;
                        final activePoint = _trailController.currentPoint;
                        final showVehicleHead = widget.animateRoute &&
                            _trail.estimatedLegs.isEmpty &&
                            !_trailController.disableAnimations &&
                            !_trailController.isSettled &&
                            activeLeg != null &&
                            activeLeg.mode != RouteTrailMode.estimated &&
                            activePoint != null;
                        final headOffset = showVehicleHead
                            ? _latLngToViewportOffset(
                                activePoint.lat,
                                activePoint.lng,
                                size,
                              )
                            : null;

                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            CustomPaint(
                              size: size,
                              painter: RouteTrailPainter(
                                trail: _trail,
                                animatedProjectedLegs: projectedAnimatedLegs,
                                estimatedProjectedLegs: projectedEstimatedLegs,
                                currentDistanceMeters:
                                    _trailController.currentDistanceMeters,
                                isSettled: _trailController.isSettled,
                                isDark: isDarkStyle,
                                highlightedDayNumber: widget.focusedDayNumber,
                                showTrafficColors: _showTrafficColors,
                                isPublicTransit:
                                    widget.travelMode == 'public_transport',
                              ),
                            ),
                            if (showVehicleHead && headOffset != null)
                              _buildTrailVehicleSprite(
                                screenPos: headOffset,
                                bearingRadians:
                                    _trailController.currentBearingRadians,
                                mode: activeLeg.mode == RouteTrailMode.sea
                                    ? TransportMode.ferry
                                    : TransportMode.car,
                                dayNumber: activeLeg.dayNumber,
                              ),
                          ],
                        );
                      },
                    ),
                  ),

                // 4. Interactive Pin Markers (sorted so selected/primary sit on top)
                ..._sortedMarkersForRender(widget.markers).map((marker) {
                  // When a live GPS layer is active, anchor the "You" badge neatly
                  // below the live dot instead of drawing a second blue dot.
                  final lat = (marker.isUserLocation && widget.livePosition != null)
                      ? widget.livePosition!.lat
                      : marker.lat;
                  final lng = (marker.isUserLocation && widget.livePosition != null)
                      ? widget.livePosition!.lng
                      : marker.lng;
                  final offset = _latLngToViewportOffset(lat, lng, size);
                  if (offset.dx < -60 ||
                      offset.dx > size.width + 60 ||
                      offset.dy < -60 ||
                      offset.dy > size.height + 60) {
                    return const SizedBox.shrink();
                  }
                  final isSelected = widget.selectedMarkerId == marker.id;
                  return Positioned(
                    left: offset.dx - 55,
                    top: (marker.isUserLocation && widget.livePosition != null)
                        ? offset.dy + 12
                        : offset.dy - 74,
                    width: 110,
                    height: (marker.isUserLocation && widget.livePosition != null)
                        ? 24
                        : 74,
                    child: Align(
                      alignment:
                          (marker.isUserLocation && widget.livePosition != null)
                              ? Alignment.topCenter
                              : Alignment.bottomCenter,
                      child: GestureDetector(
                        onTap: () {
                          flyTo(lat, lng, zoom: math.max(_zoom, 9.6));
                          widget.onMarkerTap?.call(marker);
                        },
                        child: _buildMarkerWidget(
                          marker,
                          isSelected,
                          showUserDot: widget.livePosition == null,
                        ),
                      ),
                    ),
                  );
                }),

                // 5. Top Bar: Single Compact Map Layers & Token Menu
                if (widget.showControls && !widget.compactControls)
                  Positioned(
                    top: widget.controlsTopOffset,
                    left: 12,
                    child: PopupMenuButton<String>(
                      onSelected: (value) {
                        if (value == '__token__') {
                          _showMapboxConfigDialog();
                          return;
                        }
                        final chosen = MapboxStylePreset.values
                            .where((s) => s.id == value)
                            .firstOrNull;
                        if (chosen != null) {
                          widget.repo.setMapboxStyle(chosen);
                          setState(() {});
                        }
                      },
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      itemBuilder: (_) => [
                        ...MapboxStylePreset.values.map(
                          (s) => PopupMenuItem<String>(
                            value: s.id,
                            child: Row(
                              children: [
                                Icon(
                                  s == style
                                      ? Icons.radio_button_checked_rounded
                                      : Icons.layers_outlined,
                                  size: 18,
                                  color: LakbayColors.primary,
                                ),
                                const SizedBox(width: 8),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      s.title,
                                      style: const TextStyle(
                                        fontFamily: 'FigGrotesk',
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    Text(
                                      s.subtitle,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: LakbayColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (kDebugMode) ...[
                          const PopupMenuDivider(),
                          PopupMenuItem<String>(
                          value: '__token__',
                          child: Row(
                            children: [
                              Icon(
                                widget.repo.mapbox.hasValidToken
                                    ? Icons.verified_rounded
                                    : Icons.key_rounded,
                                size: 17,
                                color: widget.repo.mapbox.hasValidToken
                                    ? LakbayColors.successGreen
                                    : LakbayColors.cocoaOrange,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                widget.repo.mapbox.hasValidToken
                                    ? 'Mapbox Token (Live)'
                                    : 'Set Mapbox Access Token',
                                style: const TextStyle(
                                  fontFamily: 'FigGrotesk',
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                        ],
                      ],
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.70),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.22),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.layers_rounded,
                              color: LakbayColors.primary,
                              size: 14,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              style.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 3),
                            const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              color: Colors.white70,
                              size: 15,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                // 5b. Live GPS breadcrumb + position: accuracy circle, pulse halo, dot, heading cone.
                if (widget.liveBreadcrumb.length >= 2)
                  IgnorePointer(
                    child: CustomPaint(
                      size: size,
                      painter: _LiveBreadcrumbPainter(
                        points: [
                          for (final p in widget.liveBreadcrumb)
                            _latLngToViewportOffset(p.lat, p.lng, size),
                        ],
                      ),
                    ),
                  ),
                if (_renderedLivePos != null)
                  _buildLivePositionLayer(_renderedLivePos!, size),

                // 5c. Top-Right Route Loading / Error Retry Status Pill
                if (widget.isLoadingRoute || widget.routeError != null)
                  Positioned(
                    top: 10,
                    right: 12,
                    child: widget.isLoadingRoute
                        ? _buildRouteStatusPill(
                            isError: false,
                            text: 'Finding route…',
                          )
                        : _buildRouteStatusPill(
                            isError: true,
                            text: widget.routeError!,
                            onRetry: widget.onRetryRoute,
                          ),
                  ),

                // 5b. Top-Right Fullscreen Map Toggle (when requested)
                if (widget.showControls &&
                    !widget.compactControls &&
                    widget.onFullScreenToggle != null)
                  Positioned(
                    top: widget.controlsTopOffset,
                    right: 12,
                    child: _buildMapIconButton(
                      buttonKey: const ValueKey('discover-map-fullscreen-btn'),
                      icon: widget.isFullScreen
                          ? Icons.close_fullscreen_rounded
                          : Icons.open_in_full_rounded,
                      tooltip: widget.isFullScreen
                          ? 'Exit full screen'
                          : 'Full screen map',
                      activeColor:
                          widget.isFullScreen ? LakbayColors.tealDeep : null,
                      onTap: widget.onFullScreenToggle!,
                    ),
                  ),

                // 6. Right-Side Location, Zoom & Fit-Route Controls
                if (widget.showControls && widget.compactControls)
                  Positioned(
                    right: 12,
                    bottom: widget.controlsBottomOffset,
                    child: _buildCompactCornerCluster(),
                  ),
                if (widget.showControls && !widget.compactControls)
                  Positioned(
                    right: 12,
                    bottom: widget.controlsBottomOffset,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.livePosition != null &&
                            widget.onFollowUserChanged != null) ...[
                          _buildMapIconButton(
                            icon: widget.followUser
                                ? Icons.navigation_rounded
                                : Icons.navigation_outlined,
                            tooltip: widget.followUser
                                ? 'Stop Following Me'
                                : 'Follow My Location',
                            activeColor: widget.followUser
                                ? const Color(0xFF1A73E8)
                                : null,
                            onTap: () => widget.onFollowUserChanged!
                                .call(!widget.followUser),
                          ),
                          const SizedBox(height: 6),
                        ],
                        if (widget.repo.hasUserLocation) ...[
                          _buildMapIconButton(
                            icon: Icons.my_location_rounded,
                            tooltip: 'Center on My Location',
                            onTap: () {
                              final lat = widget.repo.userLat;
                              final lng = widget.repo.userLng;
                              if (lat != null && lng != null) {
                                flyTo(lat, lng, zoom: math.max(_zoom, 10.6));
                              }
                            },
                          ),
                          const SizedBox(height: 6),
                        ],
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.94),
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.16),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Tooltip(
                                message: 'Zoom In',
                                child: InkWell(
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(12),
                                  ),
                                  onTap: () => flyTo(
                                    _centerLat,
                                    _centerLng,
                                    zoom: _zoom + 1.0,
                                  ),
                                  child: const SizedBox(
                                    width: 44,
                                    height: 44,
                                    child: Icon(
                                      Icons.add_rounded,
                                      size: 20,
                                      color: LakbayColors.tealDeep,
                                    ),
                                  ),
                                ),
                              ),
                              Container(
                                width: 26,
                                height: 1,
                                color: Colors.black.withValues(alpha: 0.08),
                              ),
                              Tooltip(
                                message: 'Zoom Out',
                                child: InkWell(
                                  borderRadius: const BorderRadius.vertical(
                                    bottom: Radius.circular(12),
                                  ),
                                  onTap: () => flyTo(
                                    _centerLat,
                                    _centerLng,
                                    zoom: _zoom - 1.0,
                                  ),
                                  child: const SizedBox(
                                    width: 44,
                                    height: 44,
                                    child: Icon(
                                      Icons.remove_rounded,
                                      size: 20,
                                      color: LakbayColors.tealDeep,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        _buildMapIconButton(
                          icon: Icons.center_focus_strong_rounded,
                          tooltip: 'Fit Route Stops',
                          onTap: fitBounds,
                        ),
                      ],
                    ),
                  ),

                // 6b. Bottom-Left Notices, Legend & Replay Controls
                if (widget.interactive &&
                    ((!hasTrailData && projectedRoute.length >= 2) ||
                        (hasTrailData && _trail.estimatedLegs.isNotEmpty) ||
                        (widget.trailNotice != null && widget.trails.isNotEmpty) ||
                        (widget.showLegend &&
                            (hasTrailData ||
                                widget.markers.any(
                                  (m) => m.dayNumber != null || m.isFerryPier,
                                )))))
                  Positioned(
                    left: 12,
                    right: widget.showControls ? 68 : 12,
                    bottom: widget.legendBottomOffset ??
                        (widget.showControls
                            ? widget.controlsBottomOffset + 4
                            : 32),
                    child: IgnorePointer(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.showLegend &&
                              (hasTrailData ||
                                  widget.markers.any(
                                    (m) => m.dayNumber != null || m.isFerryPier,
                                  )))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: _buildCompactLegend(hasSea: _hasSeaLegsOrPiers()),
                            ),
                          if (widget.trailNotice != null &&
                              widget.trails.isNotEmpty &&
                              widget.showControls)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.92),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  widget.trailNotice!,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: LakbayColors.tealDeep,
                                  ),
                                ),
                              ),
                            ),
                          if (!hasTrailData && !widget.isLoadingRoute && projectedRoute.length >= 2)
                            widget.routeNotice != null
                                ? _buildUnroutedNotice(widget.routeNotice!)
                                : _buildUnroutedNotice()
                          else if (hasTrailData && _trail.estimatedLegs.isNotEmpty)
                            _buildUnroutedNotice(
                              widget.routeNotice ??
                                  'Part of this road route is unavailable — grey dashed lines are estimates.',
                            ),
                        ],
                      ),
                    ),
                  ),

                // 6c. Standalone Play/Fly-Along overlay removed per UX declutter spec.

                // 7. Compact Mapbox / OSM Attribution (moves to top beside Layer pill if bottom carousel occupies >80px)
                Positioned(
                  left: widget.showControls && widget.controlsBottomOffset > 80
                      ? 124
                      : 10,
                  top: widget.showControls && widget.controlsBottomOffset > 80
                      ? widget.controlsTopOffset + 4
                      : null,
                  bottom: widget.showControls && widget.controlsBottomOffset > 80
                      ? null
                      : 8,
                  child: IgnorePointer(
                    child: Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.42),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        widget.repo.mapbox.tileAttribution(style),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.88),
                          fontSize: 9.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            ),
          );
        },
      ),
    );
  }

  List<LakbayMapMarker> _sortedMarkersForRender(List<LakbayMapMarker> markers) {
    int rank(LakbayMapMarker m) {
      if (m.id == widget.selectedMarkerId) return 5;
      if (m.isUserLocation) return 4;
      if (m.isPrimary) return 3;
      if (m.isFerryPier || m.badgeText == '⚓') return 2;
      if (m.isNearby) return 0;
      return 1;
    }

    final sorted = List<LakbayMapMarker>.from(markers);
    sorted.sort((a, b) => rank(a).compareTo(rank(b)));
    return sorted;
  }

  bool _hasSeaLegsOrPiers() =>
      _trail.animatedLegs.any((l) => l.mode == RouteTrailMode.sea) ||
      widget.routeSegments.any((s) => s.isSea) ||
      widget.markers.any((m) => m.isFerryPier || m.badgeText == '⚓');

  Widget _buildRouteStatusPill({
    required bool isError,
    required String text,
    VoidCallback? onRetry,
  }) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 280),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isError
            ? const Color(0xFFB3261E).withValues(alpha: 0.92)
            : Colors.black.withValues(alpha: 0.74),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isError)
            const Icon(Icons.error_outline_rounded, size: 14, color: Colors.white)
          else
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (isError && onRetry != null) ...[
            const SizedBox(width: 8),
            InkWell(
              key: const ValueKey('route-retry-button'),
              onTap: onRetry,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                constraints: const BoxConstraints(minHeight: 30, minWidth: 52),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.24),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'Retry',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCompactLegend({required bool hasSea}) {
    final markerDayNums = <int>{
      for (final m in widget.markers)
        if (m.dayNumber != null) m.dayNumber!,
    };
    final dayNums = (markerDayNums.isNotEmpty
            ? markerDayNums
            : <int>{for (final leg in _trail.animatedLegs) leg.dayNumber})
        .toList()
      ..sort();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.68),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (widget.travelMode == 'public_transport')
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 12,
                  height: 3.5,
                  decoration: BoxDecoration(
                    color: LakbayColors.cocoaOrange,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 4),
                const Text(
                  'Transit',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            )
          else
            for (final d in dayNums.take(4))
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: RouteTrail.colorForDay(d, RouteTrailMode.road),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 1),
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  'D$d',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          if (hasSea)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 12,
                  height: 3,
                  decoration: BoxDecoration(
                    color: RouteTrail.seaRouteColor,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 4),
                const Text(
                  'Ferry',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          if (widget.trails.isNotEmpty)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 12,
                  height: 3,
                  decoration: BoxDecoration(
                    color: const Color(0xFF8A5A2B),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 4),
                const Text(
                  'Trail',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          if (_showTrafficColors)
            for (final item in const [
              (label: 'Clear', color: Color(0xFF2E7D4F)),
              (label: 'Slow', color: Color(0xFFF59E0B)),
              (label: 'Heavy', color: Color(0xFFE65100)),
            ])
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: item.color,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    item.label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
        ],
      ),
    );
  }

  /// Rotating car or boat sprite rendered at the active progressive trail head.
  IconData _iconForTravelMode(TransportMode mode) {
    if (mode == TransportMode.ferry) return Icons.directions_boat_rounded;
    switch (widget.travelMode) {
      case 'public_transport':
        return Icons.directions_bus_rounded;
      case 'cycling':
        return Icons.directions_bike_rounded;
      case 'walking':
        return Icons.directions_walk_rounded;
      default:
        return Icons.directions_car_filled_rounded;
    }
  }

  String? _spriteAssetForActiveMode(TransportMode mode) {
    if (mode == TransportMode.ferry) return 'assets/map_sprites/means-boat.png';
    switch (widget.travelMode) {
      case 'public_transport':
        return 'assets/map_sprites/means-bus.png';
      case 'driving':
        return 'assets/map_sprites/means-car.png';
      default:
        return null;
    }
  }

  Widget _buildTrailVehicleSprite({
    required Offset screenPos,
    required double bearingRadians,
    required TransportMode mode,
    required int dayNumber,
  }) {
    final borderColor = mode == TransportMode.ferry
        ? RouteTrail.seaRouteColor
        : (widget.travelMode == 'public_transport'
            ? LakbayColors.cocoaOrange
            : RouteTrail.colorForDay(dayNumber, RouteTrailMode.road));
    final modeIcon = _iconForTravelMode(mode);
    final spriteAsset = _spriteAssetForActiveMode(mode);
    return Positioned(
      key: const ValueKey('trail_vehicle_sprite'),
      left: screenPos.dx - 17,
      top: screenPos.dy - 17,
      child: Container(
        width: 34,
        height: 34,
        padding: spriteAsset != null ? const EdgeInsets.all(4) : EdgeInsets.zero,
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          border: Border.all(color: borderColor, width: 2.4),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 8,
            ),
          ],
        ),
        child: spriteAsset != null
            ? Image.asset(
                spriteAsset,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => Icon(
                  modeIcon,
                  size: 18,
                  color: borderColor,
                ),
              )
            : Icon(
                modeIcon,
                size: 18,
                color: borderColor,
              ),
      ),
    );
  }

  Widget _buildUnroutedNotice([
    String message =
        'Road route unavailable — dashed lines show stop order only.',
  ]) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: LakbayColors.tealDeep.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline_rounded, size: 14, color: Colors.white),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(color: Colors.white, fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildSlippyTiles(Size viewportSize, MapboxStylePreset style) {
    final int tileZ = _zoom.floor().clamp(1, 16);
    final int maxTileIndex = 1 << tileZ;
    final double scale = math.pow(2.0, _zoom - tileZ).toDouble();
    final double tileSize = 256.0 * scale;

    final (centerTileX, centerTileY) =
        MapboxService.latLngToTileXY(_centerLat, _centerLng, tileZ.toDouble());

    final int centerXFloor = centerTileX.floor();
    final int centerYFloor = centerTileY.floor();

    final int horizTiles = ((viewportSize.width / tileSize) / 2).ceil() + 1;
    final int vertTiles = ((viewportSize.height / tileSize) / 2).ceil() + 1;

    final tiles = <Widget>[];
    for (int dx = -horizTiles; dx <= horizTiles; dx++) {
      for (int dy = -vertTiles; dy <= vertTiles; dy++) {
        final int rawX = centerXFloor + dx;
        final int rawY = centerYFloor + dy;
        if (rawY < 0 || rawY >= maxTileIndex) continue;

        final int wrappedX =
            ((rawX % maxTileIndex) + maxTileIndex) % maxTileIndex;

        final double screenLeft =
            (rawX - centerTileX) * tileSize + (viewportSize.width / 2.0);
        final double screenTop =
            (rawY - centerTileY) * tileSize + (viewportSize.height / 2.0);

        final url = widget.repo.mapbox.buildTileUrl(
          style: style,
          z: tileZ,
          x: wrappedX,
          y: rawY,
        );

        tiles.add(
          Positioned(
            key: ValueKey('${style.id}_${tileZ}_${rawX}_$rawY'),
            left: screenLeft,
            top: screenTop,
            width: tileSize + 0.6,
            height: tileSize + 0.6,
            child: Image.network(
              url,
              fit: BoxFit.fill,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        );
      }
    }
    return tiles;
  }

  Widget _buildMarkerImageThumb(LakbayMapMarker marker) {
    final url = marker.imageUrl?.trim() ?? '';
    final asset = marker.imageAsset?.trim() ?? '';
    const fallbackIcon = ColoredBox(
      color: LakbayColors.tealWash,
      child: Center(
        child: Icon(
          Icons.place_rounded,
          size: 18,
          color: LakbayColors.tealDeep,
        ),
      ),
    );
    Widget foreground;
    if (url.isNotEmpty) {
      foreground = Image.network(
        url,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => asset.isNotEmpty
            ? Image.asset(
                asset,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              )
            : const SizedBox.shrink(),
      );
    } else if (asset.isNotEmpty) {
      foreground = Image.asset(
        asset,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    } else {
      return fallbackIcon;
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        fallbackIcon,
        foreground,
      ],
    );
  }

  Widget _buildMarkerWidget(
    LakbayMapMarker marker,
    bool isSelected, {
    bool showUserDot = true,
  }) {
    final isDimmedByDay = widget.focusedDayNumber != null &&
        marker.dayNumber != null &&
        marker.dayNumber != widget.focusedDayNumber &&
        !isSelected;
    final core = _buildMarkerCore(
      marker,
      isSelected,
      showUserDot: showUserDot,
    );
    return isDimmedByDay ? Opacity(opacity: 0.45, child: core) : core;
  }

  Widget _buildMarkerCore(
    LakbayMapMarker marker,
    bool isSelected, {
    bool showUserDot = true,
  }) {
    if (marker.isUserLocation) {
      if (!showUserDot) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
          decoration: BoxDecoration(
            color: LakbayColors.tealDeep,
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Text(
            'You',
            style: TextStyle(
              color: Colors.white,
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      }
      return Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          AnimatedBuilder(
            animation: _pulseController,
            builder: (_, _) {
              final t = _pulseController.value;
              return Transform.scale(
                scale: 0.8 + (t * 1.1),
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFF1A73E8)
                        .withValues(alpha: (1.0 - t) * 0.45),
                  ),
                ),
              );
            },
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF1A73E8),
                  border: Border.all(color: Colors.white, width: 2.5),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.3),
                      blurRadius: 6,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 2),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: LakbayColors.tealDeep,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'You',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    }

    final isPier = marker.isFerryPier || marker.badgeText == '⚓';
    if (widget.pinStyle == LakbayPinStyle.dots &&
        !isPier &&
        !isSelected &&
        !marker.isPrimary &&
        marker.isCompact &&
        !marker.id.startsWith('cluster:')) {
      // The dot's centre sits on the place; the marker box is anchored at its foot.
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Container(
          key: ValueKey('pin-dot-${marker.id}'),
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: marker.isInTrip
                ? LakbayColors.cocoaOrange
                : LakbayColors.primary,
            border: Border.all(color: Colors.white, width: 2.5),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 4,
              ),
            ],
          ),
        ),
      );
    }
    if (isPier) {
      const pierBlue = Color(0xFF1E88E5);
      final showLabel = isSelected || _zoom >= 10.0;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showLabel && marker.title.trim().isNotEmpty)
            Container(
              constraints: const BoxConstraints(maxWidth: 104),
              margin: const EdgeInsets.only(bottom: 3),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.95),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: pierBlue, width: 1.2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.2),
                    blurRadius: 4,
                  ),
                ],
              ),
              child: Text(
                marker.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: pierBlue,
                ),
              ),
            ),
          Container(
            width: isSelected ? 30 : 25,
            height: isSelected ? 30 : 25,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isSelected ? pierBlue : Colors.white,
              border: Border.all(
                color: isSelected ? Colors.white : pierBlue,
                width: 2.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Icon(
              Icons.directions_boat_rounded,
              size: isSelected ? 16 : 14,
              color: isSelected ? Colors.white : pierBlue,
            ),
          ),
          const CustomPaint(
            size: Size(9, 5),
            painter: _PinTrianglePainter(color: pierBlue),
          ),
        ],
      );
    }

    if ((marker.isCompact || marker.isNearby) &&
        !isSelected &&
        !marker.isPrimary) {
      final pinColor = marker.isNearby
          ? const Color(0xFF8A9A9A)
          : LakbayColors.tealDeep;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: marker.isNearby ? 14 : 18,
            height: marker.isNearby ? 14 : 18,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: pinColor,
              border: Border.all(color: Colors.white, width: 2.2),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.25),
                  blurRadius: 5,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
          ),
          CustomPaint(
            size: const Size(8, 5),
            painter: _PinTrianglePainter(color: pinColor),
          ),
        ],
      );
    }

    final dayColor = marker.dayNumber != null
        ? RouteTrail.colorForDay(marker.dayNumber!, RouteTrailMode.road)
        : null;

    if (marker.hasThumbnail) {
      final dayAccent = dayColor ??
          (marker.isPrimary ? LakbayColors.primary : LakbayColors.tealDeep);
      final ringColor = isSelected ? LakbayColors.primary : dayAccent;
      final thumbSize = isSelected || marker.isPrimary ? 44.0 : 38.0;
      return Stack(
        alignment: Alignment.bottomCenter,
        clipBehavior: Clip.none,
        children: [
          if (isSelected || marker.isPrimary)
            Positioned(
              bottom: 10,
              child: AnimatedBuilder(
                animation: _pulseController,
                builder: (_, _) {
                  final t = _pulseController.value;
                  return Transform.scale(
                    scale: 0.8 + (t * 0.65),
                    child: Container(
                      width: thumbSize + 6,
                      height: thumbSize + 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: ringColor.withValues(alpha: (1.0 - t) * 0.42),
                      ),
                    ),
                  );
                },
              ),
            ),
          AnimatedScale(
            scale: isSelected ? 1.1 : 1.0,
            duration: const Duration(milliseconds: 200),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: thumbSize,
                      height: thumbSize,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white,
                        border: Border.all(
                          color: ringColor,
                          width: isSelected ? 3.0 : 2.2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.32),
                            blurRadius: 8,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      padding: const EdgeInsets.all(1.5),
                      child: ClipOval(child: _buildMarkerImageThumb(marker)),
                    ),
                    if (marker.isOrigin || marker.isDestination)
                      Positioned(
                        left: -8,
                        top: -5,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: marker.isOrigin
                                ? LakbayColors.successGreen
                                : LakbayColors.cocoaOrange,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: Colors.white, width: 1),
                          ),
                          child: Text(
                            marker.isOrigin ? 'START' : 'END',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 7.5,
                            ),
                          ),
                        ),
                      ),
                    if (marker.badgeText.isNotEmpty)
                      Positioned(
                        right: -6,
                        bottom: -3,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 68),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: dayAccent,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.white, width: 1.1),
                          ),
                          child: Text(
                            marker.badgeText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'FigGrotesk',
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 9.5,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                CustomPaint(
                  size: const Size(12, 7),
                  painter: _PinTrianglePainter(color: dayAccent),
                ),
              ],
            ),
          ),
        ],
      );
    }

    final spritePath = marker.isOrigin
        ? 'assets/map_sprites/map_from.png'
        : (marker.isDestination
            ? 'assets/map_sprites/map_to.png'
            : 'assets/map_sprites/map-pin-filled.png');
    final pillColor = dayColor;
    final pillGradient = dayColor != null
        ? null
        : (isSelected || marker.isPrimary
            ? LakbayColors.brandGradient
            : LakbayColors.deepTealGradient);
    final tipColor = dayColor ??
        (isSelected || marker.isPrimary
            ? LakbayColors.primary
            : LakbayColors.tealDeep);

    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
          if (isSelected || marker.isPrimary)
            AnimatedBuilder(
              animation: _pulseController,
              builder: (_, _) {
                final t = _pulseController.value;
                return Transform.scale(
                  scale: 0.7 + (t * 0.9),
                  child: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: tipColor.withValues(alpha: (1.0 - t) * 0.45),
                    ),
                  ),
                );
              },
            ),
          AnimatedScale(
            scale: isSelected ? 1.16 : 1.0,
            duration: (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
                ? Duration.zero
                : const Duration(milliseconds: 220),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: pillColor,
                    gradient: pillGradient,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Colors.white,
                      width: isSelected ? 2.2 : 1.4,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.32),
                        blurRadius: 8,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Image.asset(
                        spritePath,
                        width: 12,
                        height: 12,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                      const SizedBox(width: 4),
                      // A long label shrinks with an ellipsis instead of overflowing the pin.
                      Flexible(
                        child: Text(
                          marker.badgeText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'FigGrotesk',
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                CustomPaint(
                  size: const Size(12, 7),
                  painter: _PinTrianglePainter(color: tipColor),
                ),
              ],
            ),
          ),
        ],
      );
  }

  Widget _buildLivePositionLayer(LivePosition live, Size size) {
    final center = _latLngToViewportOffset(live.lat, live.lng, size);
    // Web-Mercator meters per screen pixel at this latitude and zoom (256px tiles).
    final metersPerPixel = 156543.03392 *
        math.cos(live.lat * math.pi / 180) /
        math.pow(2, _zoom);
    final accuracyRadius =
        (live.accuracyMeters / metersPerPixel).clamp(0.0, 400.0);
    const liveBlue = Color(0xFF1A73E8);
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _pulseController,
        builder: (_, _) => CustomPaint(
          size: size,
          painter: _LivePositionPainter(
            center: center,
            accuracyRadius: accuracyRadius,
            headingRadians: live.headingDegrees == null
                ? null
                : live.headingDegrees! * math.pi / 180,
            pulseValue: _pulseController.value,
            color: liveBlue,
          ),
        ),
      ),
    );
  }

  /// Satellite and Google-Maps follow/recenter controls for compact map overlays.
  Widget _buildCompactCornerCluster() {
    final satellite =
        widget.repo.activeMapStyle == MapboxStylePreset.satelliteStreets;
    final hasLive = _renderedLivePos != null || widget.repo.hasUserLocation;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildMapIconButton(
          icon: satellite ? Icons.map_outlined : Icons.satellite_alt_rounded,
          tooltip: satellite ? 'Standard map' : 'Satellite view',
          onTap: () {
            widget.repo.setMapboxStyle(
              satellite
                  ? MapboxStylePreset.outdoors
                  : MapboxStylePreset.satelliteStreets,
            );
            setState(() {});
          },
        ),
        const SizedBox(height: 6),
        _buildMapIconButton(
          icon: widget.followUser
              ? Icons.navigation_rounded
              : (hasLive ? Icons.my_location_rounded : Icons.location_searching_rounded),
          tooltip: widget.onFollowUserChanged != null
              ? (widget.followUser
                  ? 'Following your live location'
                  : 'Follow my live location')
              : 'Recenter',
          activeColor: widget.followUser ? const Color(0xFF1A73E8) : null,
          onTap: () {
            if (widget.onFollowUserChanged != null && hasLive) {
              final nextFollow = !widget.followUser;
              widget.onFollowUserChanged!(nextFollow);
              final lat = _renderedLivePos?.lat ?? widget.repo.userLat;
              final lng = _renderedLivePos?.lng ?? widget.repo.userLng;
              if (nextFollow && lat != null && lng != null) {
                flyTo(lat, lng, zoom: math.max(_zoom, 15.0));
              }
              return;
            }
            final lat = _renderedLivePos?.lat ?? widget.repo.userLat;
            final lng = _renderedLivePos?.lng ?? widget.repo.userLng;
            if (hasLive && lat != null && lng != null) {
              flyTo(lat, lng, zoom: math.max(_zoom, 13.5));
            } else {
              fitBounds();
            }
          },
        ),
      ],
    );
  }

  Widget _buildMapIconButton({
    Key? buttonKey,
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    Color? activeColor,
  }) {
    return Material(
      color: activeColor ?? Colors.black.withValues(alpha: 0.72),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
      ),
      child: InkWell(
        key: buttonKey,
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Tooltip(
          message: tooltip,
          preferBelow: true,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            child: Center(
              child: Icon(icon, color: Colors.white, size: 21),
            ),
          ),
        ),
      ),
    );
  }
}

class _PinTrianglePainter extends CustomPainter {
  final Color color;

  const _PinTrianglePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width / 2, size.height)
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _PinTrianglePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _LiveBreadcrumbPainter extends CustomPainter {
  final List<Offset> points;

  const _LiveBreadcrumbPainter({required this.points});

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      path.lineTo(points[i].dx, points[i].dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFF1A73E8).withValues(alpha: 0.78)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _LiveBreadcrumbPainter oldDelegate) =>
      oldDelegate.points != points;
}

class _LivePositionPainter extends CustomPainter {
  final Offset center;
  final double accuracyRadius;
  final double? headingRadians;
  final double pulseValue;
  final Color color;

  const _LivePositionPainter({
    required this.center,
    required this.accuracyRadius,
    required this.headingRadians,
    this.pulseValue = 0.0,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Subtle pulsing GPS halo so live location feels alive like Google Maps.
    final haloRadius = 14.0 + (pulseValue * 14.0);
    final haloAlpha = ((1.0 - pulseValue) * 0.28).clamp(0.0, 0.28);
    canvas.drawCircle(
      center,
      haloRadius,
      Paint()..color = color.withValues(alpha: haloAlpha),
    );
    if (accuracyRadius > 10) {
      canvas.drawCircle(
          center, accuracyRadius, Paint()..color = color.withValues(alpha: 0.12));
      canvas.drawCircle(
        center,
        accuracyRadius,
        Paint()
          ..color = color.withValues(alpha: 0.35)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
    final heading = headingRadians;
    if (heading != null) {
      // Heading cone pointing the direction of travel (0 = north, clockwise).
      final cone = Path()
        ..moveTo(center.dx, center.dy)
        ..arcTo(
          Rect.fromCircle(center: center, radius: 32),
          heading - math.pi / 2 - 0.45,
          0.9,
          false,
        )
        ..close();
      canvas.drawPath(
        cone,
        Paint()
          ..shader = RadialGradient(colors: [
            color.withValues(alpha: 0.6),
            color.withValues(alpha: 0.0),
          ]).createShader(Rect.fromCircle(center: center, radius: 32)),
      );
    }
    canvas.drawCircle(
      center,
      11.5,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.18)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawCircle(center, 11, Paint()..color = Colors.white);
    canvas.drawCircle(center, 8, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _LivePositionPainter oldDelegate) =>
      oldDelegate.center != center ||
      oldDelegate.accuracyRadius != accuracyRadius ||
      oldDelegate.headingRadians != headingRadians ||
      oldDelegate.pulseValue != pulseValue;
}

/// Stop-order connectors shown when no road route is available. Thin, grey
/// and dashed so they never read as a drivable path.
/// A dashed brown line for an on-foot access trail.
class _AccessTrailPainter extends CustomPainter {
  final List<Offset> points;

  const _AccessTrailPainter({required this.points});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF8A5A2B)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round;
    const dash = 9.0;
    const gap = 6.0;
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1];
      final b = points[i];
      final length = (b - a).distance;
      if (length <= 0) continue;
      final dir = (b - a) / length;
      for (double d = 0; d < length; d += dash + gap) {
        final end = math.min(d + dash, length);
        canvas.drawLine(a + dir * d, a + dir * end, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _AccessTrailPainter oldDelegate) =>
      oldDelegate.points != points;
}

class _UnroutedConnectorPainter extends CustomPainter {
  final List<Offset> points;
  final bool isDark;
  final bool isPublicTransit;

  const _UnroutedConnectorPainter({
    required this.points,
    required this.isDark,
    this.isPublicTransit = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final lineColor = isPublicTransit
        ? LakbayColors.cocoaOrange
        : (isDark
            ? const Color(0xFFE2E8F0)
            : LakbayColors.tealDeep.withValues(alpha: 0.90));
    final casingPaint = Paint()
      ..color = (isDark ? const Color(0xFF0B1F23) : Colors.white)
          .withValues(alpha: 0.95)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6.4
      ..strokeCap = StrokeCap.round;
    final paint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.8
      ..strokeCap = StrokeCap.round;
    const dash = 10.0;
    const gap = 7.0;
    for (int i = 1; i < points.length; i++) {
      final a = points[i - 1];
      final b = points[i];
      final length = (b - a).distance;
      if (length <= 0) continue;
      final dir = (b - a) / length;
      for (double d = 0; d < length; d += dash + gap) {
        final end = math.min(d + dash, length);
        canvas.drawLine(a + dir * d, a + dir * end, casingPaint);
        canvas.drawLine(a + dir * d, a + dir * end, paint);
      }
    }
    for (final pt in points) {
      canvas.drawCircle(pt, 5.4, Paint()..color = Colors.white);
      canvas.drawCircle(pt, 3.4, Paint()..color = lineColor);
    }
  }

  @override
  bool shouldRepaint(covariant _UnroutedConnectorPainter oldDelegate) =>
      oldDelegate.points != points ||
      oldDelegate.isDark != isDark ||
      oldDelegate.isPublicTransit != isPublicTransit;
}

class _MapGraticuleBackgroundPainter extends CustomPainter {
  final double centerLat;
  final double centerLng;
  final double zoom;
  final bool isDark;

  const _MapGraticuleBackgroundPainter({
    required this.centerLat,
    required this.centerLng,
    required this.zoom,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bgGradient = LinearGradient(
      colors: isDark
          ? const [Color(0xFF071E26), Color(0xFF0B3C49)]
          : const [Color(0xFFD8F1F5), Color(0xFFE9F7F8)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    );
    canvas.drawRect(
      Offset.zero & size,
      Paint()..shader = bgGradient.createShader(Offset.zero & size),
    );

    final gridPaint = Paint()
      ..color = (isDark ? Colors.white : LakbayColors.tealAccent)
          .withValues(alpha: 0.12)
      ..strokeWidth = 1;

    const spacing = 48.0;
    final offsetX = (centerLng * zoom * 6) % spacing;
    final offsetY = (centerLat * zoom * 6) % spacing;

    for (double x = offsetX; x < size.width; x += spacing) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = offsetY; y < size.height; y += spacing) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _MapGraticuleBackgroundPainter oldDelegate) =>
      oldDelegate.centerLat != centerLat ||
      oldDelegate.centerLng != centerLng ||
      oldDelegate.zoom != zoom ||
      oldDelegate.isDark != isDark;
}
