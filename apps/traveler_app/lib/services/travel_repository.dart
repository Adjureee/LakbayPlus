import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import '../core/day_labels.dart';
import '../models/commute.dart';
import '../models/timeline_models.dart';
import '../models/travel_models.dart';
import '../models/weather_models.dart';
import 'analytics_service.dart';
import 'cloudinary_service.dart';
import 'google_auth_service.dart';
import 'lakbay_ai_service.dart';
import 'mapbox_service.dart';
import 'trip_itinerary_controller.dart';
import 'lakbay_api_catalog_service.dart';
import 'location_service.dart';
import 'notification_routing.dart';
import 'push_notification_service.dart';
import 'route_optimizer.dart';
import '../core/error_text.dart';

/// A trip taken off the list that can still be brought back.
class _PendingTripRemoval {
  _PendingTripRemoval(this.trip, this.index, this.timer);
  final ItineraryTrip trip;
  final int index;
  final Timer timer;
}

class TravelRepository extends ChangeNotifier {
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _catalogRetryTimer?.cancel();
    _liveSubscription?.cancel();
    _notificationTimer?.cancel();
    // A removal still waiting to be undone is made final, not lost.
    for (final id in _pendingRemovals.keys.toList()) {
      _finishRemoval(id);
    }
    pushService.dispose();
    super.dispose();
  }

  TravelRepository({
    LakbayApiCatalogService? apiCatalog,
    LocationService? locationService,
    GoogleAuthService? googleAuthService,
    PushNotificationService? pushService,
    AnalyticsService? analytics,
  })  : apiCatalog = apiCatalog ?? LakbayApiCatalogService(),
        locationService = locationService ?? LocationService(),
        googleAuthService = googleAuthService ?? GoogleAuthService(),
        pushService = pushService ?? PushNotificationService(),
        analytics = analytics ?? AnalyticsService() {
    this.apiCatalog.onUnauthorizedRefresh = _refreshAuthAccessToken;
    this.apiCatalog.onReachabilityChanged = () {
      if (_disposed) return;
      notifyListeners();
      // The connection is back: load the catalog again so the banner clears by
      // itself instead of waiting for a tap.
      if (this.apiCatalog.isReachable && _isOfflineCatalog) {
        unawaited(refreshFromApi());
      }
    };
  }

  /// Anonymous usage counts; does nothing unless Firebase is set up.
  final AnalyticsService analytics;
  bool get analyticsEnabled => analytics.enabled;

  Future<void> setAnalyticsEnabled(bool enabled) async {
    await analytics.setEnabled(enabled);
    notifyListeners();
  }

  final MapboxService mapbox = MapboxService();
  late final LakbayAiService aiService = LakbayAiService(
    backend: apiCatalog,
    accessToken: () => _authSession?.accessToken,
  );
  final CloudinaryService cloudinary = CloudinaryService();
  final LakbayApiCatalogService apiCatalog;
  final LocationService locationService;
  final GoogleAuthService googleAuthService;
  final PushNotificationService pushService;

  bool _isAiTyping = false;
  bool get isAiTyping => _isAiTyping;
  String? _aiTypingStatus;
  String? get aiTypingStatus => _aiTypingStatus;

  MapboxStylePreset _activeMapStyle = MapboxStylePreset.outdoors;
  MapboxStylePreset get activeMapStyle => _activeMapStyle;

  bool _showLiveTraffic = false;
  bool get showLiveTraffic => _showLiveTraffic;
  MapboxStylePreset? _styleBeforeTraffic;

  bool get canToggleLiveTraffic =>
      _activeMapStyle != MapboxStylePreset.satelliteStreets;

  void setMapboxStyle(MapboxStylePreset style) {
    final prevStyle = _activeMapStyle;
    final prevTraffic = _showLiveTraffic;
    final prevBefore = _styleBeforeTraffic;

    if (style == MapboxStylePreset.satelliteStreets) {
      _activeMapStyle = style;
      _showLiveTraffic = false;
      _styleBeforeTraffic = null;
    } else if (style == MapboxStylePreset.navigationDay) {
      if (!_showLiveTraffic) {
        _styleBeforeTraffic = _activeMapStyle;
      }
      _activeMapStyle = style;
      _showLiveTraffic = true;
    } else if (style == MapboxStylePreset.navigationNight) {
      _activeMapStyle = style;
      if (_showLiveTraffic) {
        _styleBeforeTraffic = MapboxStylePreset.navigationNight;
      }
    } else {
      _activeMapStyle = style;
      _showLiveTraffic = false;
      _styleBeforeTraffic = null;
    }

    if (_activeMapStyle == prevStyle &&
        _showLiveTraffic == prevTraffic &&
        _styleBeforeTraffic == prevBefore) {
      return;
    }
    _scheduleSaveState();
    notifyListeners();
  }

  void setLiveTrafficEnabled(bool enabled) {
    if (enabled == _showLiveTraffic) return;
    if (enabled) {
      if (!canToggleLiveTraffic) return;
      _styleBeforeTraffic = _activeMapStyle;
      _showLiveTraffic = true;
      _activeMapStyle = _activeMapStyle == MapboxStylePreset.navigationNight
          ? MapboxStylePreset.navigationNight
          : MapboxStylePreset.navigationDay;
    } else {
      _showLiveTraffic = false;
      _activeMapStyle = _styleBeforeTraffic ??
          (_activeMapStyle == MapboxStylePreset.navigationDay
              ? MapboxStylePreset.outdoors
              : _activeMapStyle);
      _styleBeforeTraffic = null;
    }
    _scheduleSaveState();
    notifyListeners();
  }

  void setMapboxToken(String token) {
    mapbox.setCustomToken(token);
    notifyListeners();
  }

  bool _isInitialized = false;
  bool get isInitialized => _isInitialized;

  bool _hasCompletedOnboarding = false;
  bool get hasCompletedOnboarding => _hasCompletedOnboarding;

  /// The traveler chose "Continue as guest" on the sign-in screen. Saved so a
  /// returning guest lands in the app instead of back on the sign-in screen.
  bool _isGuestBrowsing = false;
  bool get isGuestBrowsing => _isGuestBrowsing;

  bool _hasCompletedPostAuthSetup = false;
  bool get hasCompletedPostAuthSetup => _hasCompletedPostAuthSetup;

  bool _needsPostAuthSetup = false;
  bool get needsPostAuthSetup => _needsPostAuthSetup;

  String _locale = 'en';
  String get locale => _locale;

  static const List<String> supportedAiLanguages = [
    'auto',
    'english',
    'filipino',
    'bisaya',
  ];
  String _aiLanguage = 'auto';
  String get aiLanguage => _aiLanguage;

  /// Lakbay+ shows prices in pesos only.
  String get currency => 'PHP';

  /// Pesos per US dollar. Catalog prices are stored in dollars.
  final Map<String, double> _currencyRates = {'PHP': 57.0};

  List<BackdropItem> _backdrops = [];
  List<BackdropItem> get backdrops => _backdrops;
  int _activeBackdropIndex = 0;
  int get activeBackdropIndex => _activeBackdropIndex;

  BackdropItem get currentBackdrop => _backdrops.isNotEmpty
      ? _backdrops[_activeBackdropIndex % _backdrops.length]
      : const BackdropItem(
          id: '01-samal-island',
          place: 'Samal Island',
          country: 'Davao Region',
          photographer: 'Lakbay+ Curated',
          unsplashUrl: '',
        );

  List<OnboardingStep> _onboardingSteps = [];
  List<OnboardingStep> get onboardingSteps => _onboardingSteps;

  final Map<String, ExploreTrip> _tripsById = {};
  List<ExploreTrip> _allTrips = [];
  List<ExploreTrip> get allTrips => _allTrips;

  ExploreTrip? _heroTrip;
  ExploreTrip? get heroTrip => _heroTrip;

  List<DiscoverySection> _discoverySections = [];
  List<DiscoverySection> get discoverySections => _discoverySections;

  List<SuggestedRoute> _suggestedRoutes = [];
  List<SuggestedRoute> get suggestedRoutes => List.unmodifiable(_suggestedRoutes);

  List<CityDescription> _cityDescriptions = [];
  List<CityDescription> get cityDescriptions => _cityDescriptions;

  // User Preferences collected during Onboarding
  // Chosen by the traveler from the catalog's preference groups; nothing is
  // pre-selected.
  final Set<String> selectedVibes = <String>{};
  final Set<String> selectedHelpNeeds = {
    'choose_where_to_go',
    'build_itinerary'
  };
  String travelCompanion = '';
  bool priceDropAlertsEnabled = true;
  bool locationSharingEnabled = true;
  double? _userLat;
  double? _userLng;
  double? _manualOriginLat;
  double? _manualOriginLng;
  String? _manualOriginLabel;

  double? get userLat => _userLat;
  double? get userLng => _userLng;
  bool get hasUserLocation => _userLat != null && _userLng != null;

  double? get originLat => _manualOriginLat ?? _userLat;
  double? get originLng => _manualOriginLng ?? _userLng;
  bool get hasManualOrigin =>
      _manualOriginLat != null && _manualOriginLng != null;
  bool get hasOrigin =>
      hasUserLocation ||
      hasManualOrigin ||
      _profile.location.trim().isNotEmpty;

  bool get isOriginOutsideRegionXi {
    final lat = originLat;
    final lng = originLng;
    if (lat == null || lng == null) return false;
    return !MapboxService.isInsideDavaoRegion(lat, lng);
  }

  String? get originRegionNote => isOriginOutsideRegionXi
      ? 'Your starting point is outside the Davao Region. Road routes are planned inside the Davao Region.'
      : null;

  // ── Live location tracking ────────────────────────────────────────────────
  LivePosition? _livePosition;
  StreamSubscription<LivePosition>? _liveSubscription;
  int _liveTrackingClients = 0;

  /// Latest GPS fix while live tracking runs; null otherwise.
  LivePosition? get livePosition => _livePosition;
  bool get isLiveTracking => _liveSubscription != null;

  /// Starts following the device position. Reference counted, so each screen
  /// that calls this must call [stopLiveTracking] when it goes away. Returns
  /// false when location sharing is off or permission is not granted.
  Future<bool> startLiveTracking({bool navigation = false}) async {
    if (!locationSharingEnabled) return false;
    _liveTrackingClients++;
    if (_liveSubscription != null) return true;
    final allowed = await locationService.ensurePermission();
    if (!allowed || _liveTrackingClients == 0) {
      if (!allowed) _liveTrackingClients = math.max(0, _liveTrackingClients - 1);
      return false;
    }
    _liveSubscription = locationService
        .watchPosition(navigation: navigation)
        .listen(_onLivePosition, onError: (_) {});
    return true;
  }

  void stopLiveTracking() {
    if (_liveTrackingClients > 0) _liveTrackingClients--;
    if (_liveTrackingClients > 0) return;
    _liveSubscription?.cancel();
    _liveSubscription = null;
    _livePosition = null;
    // Defer notification so calling stopLiveTracking() from State.dispose()
    // never fires listeners while the widget tree is locked.
    Future<void>.microtask(() {
      if (!_disposed && _liveTrackingClients == 0 && hasListeners) {
        notifyListeners();
      }
    });
  }

  void _onLivePosition(LivePosition position) {
    if (!locationSharingEnabled) return;
    final prev = _livePosition;
    var resolved = position;
    if (resolved.headingDegrees == null && prev != null) {
      final movedMeters =
          MapboxService.haversineKm(prev.lat, prev.lng, resolved.lat, resolved.lng) *
              1000.0;
      if (movedMeters >= 3.0) {
        resolved = resolved.copyWith(
          headingDegrees: LivePosition.bearingDegreesBetween(
            prev.lat,
            prev.lng,
            resolved.lat,
            resolved.lng,
          ),
        );
      } else if (prev.headingDegrees != null) {
        resolved = resolved.copyWith(headingDegrees: prev.headingDegrees);
      }
    }
    _livePosition = resolved;
    // Routing uses the freshest position as its origin. Not persisted per fix;
    // the next regular save stores the last one.
    _userLat = resolved.lat;
    _userLng = resolved.lng;
    notifyListeners();
  }
  String temperatureUnit = 'C'; // 'C' or 'F'
  LocationPermissionOutcome _lastLocationOutcome =
      LocationPermissionOutcome.denied;
  LocationPermissionOutcome get lastLocationOutcome =>
      (locationSharingEnabled && hasUserLocation)
          ? LocationPermissionOutcome.granted
          : _lastLocationOutcome;
  String get travelerId =>
      _authSession != null ? 'usr_${_authSession!.userId}' : 'guest';

  // Saved Trips & Bucket List
  final List<ItineraryTrip> _savedTrips = [];
  List<ItineraryTrip> get savedTrips => List.unmodifiable(_savedTrips);

  final Set<String> _bucketListTripIds = {};
  Set<String> get bucketListTripIds => _bucketListTripIds;

  final Set<String> _bucketListCities = {};
  Set<String> get bucketListCities => _bucketListCities;

  List<ExploreTrip> get savedPlaces => [
        for (final exp in _allTrips)
          if (_bucketListTripIds.contains(exp.id)) exp,
      ];

  int get savedPlacesCount =>
      _bucketListTripIds.where((id) => _tripsById.containsKey(id)).length;

  // Explore Multi-Stop Trip Builder & Stateful AI Planning
  final List<ExploreTrip> _tripBuilderStops = [];
  List<ExploreTrip> get tripBuilderStops => List.unmodifiable(_tripBuilderStops);
  Map<String, dynamic>? _planningState;
  int _planningRevision = 0;

  bool isInTripBuilder(String exploreTripId) =>
      _tripBuilderStops.any((s) => s.id == exploreTripId);

  ExploreTrip resolveExploreTripForRecommendation(TopPlaceRecommendation item) {
    final targetApiId = 'api_${item.destinationId}';
    for (final trip in _allTrips) {
      if (trip.apiDestinationId == item.destinationId || trip.id == targetApiId) {
        return trip;
      }
    }
    final normalizedName = item.name.trim().toLowerCase();
    for (final trip in _allTrips) {
      if (trip.title.trim().toLowerCase() == normalizedName) {
        return trip;
      }
    }
    // The server sends each card's own pin. Only an older server omits it; then
    // the place sits at the traveler's start point (or the region center)
    // until the catalog syncs, rather than at an invented spot.
    final fallbackLat =
        item.lat ?? (hasOrigin ? originLat! : MapboxService.davaoCenterLat);
    final fallbackLng =
        item.lng ?? (hasOrigin ? originLng! : MapboxService.davaoCenterLng);
    return ExploreTrip(
      locale: _locale,
      id: targetApiId,
      title: item.name,
      days: 1,
      lat: fallbackLat,
      lng: fallbackLng,
      thumbnailUrl: item.imageUrl ?? '',
      tag: item.category,
      apiDestinationId: item.destinationId,
      district: item.district,
      estimatedCostPhp: item.estimatedCost,
    );
  }

  /// Ranks up to [limit] catalog places locally using Simple Additive Weighting
  /// over real catalog metadata (selected vibes, budget fit, and proximity) so
  /// guests and offline travelers still get transparent Top 5 recommendations.
  /// The words of the traveler's interests ("beaches", "food_markets"), each
  /// with its singular form, because place tags are singular ("Beach",
  /// "Museum"): "beaches" alone never matched a beach.
  static Map<String, Set<String>> _interestTokens(Iterable<String> interests) {
    String singular(String w) {
      if (w.endsWith('ies') && w.length > 4) return '${w.substring(0, w.length - 3)}y';
      if (RegExp(r'(ch|sh|ss|x)es$').hasMatch(w)) return w.substring(0, w.length - 2);
      if (w.endsWith('s') && !w.endsWith('ss')) return w.substring(0, w.length - 1);
      return w;
    }

    return {
      for (final tok in interests
          .map((v) => v.trim().toLowerCase())
          .expand((v) => v.split(RegExp(r'[\s_,/&]+')))
          .where((tok) => tok.length >= 3))
        tok: {tok, singular(tok)},
    };
  }

  /// The interest words [p] matches, by its tag, activities, description,
  /// name or town.
  static List<String> _matchedInterests(
    ExploreTrip p,
    Map<String, Set<String>> tokens,
  ) {
    if (tokens.isEmpty) return const [];
    final hay = [
      p.tag ?? '',
      p.activities ?? '',
      p.description ?? '',
      p.title,
      p.municipalityLabel,
    ].join(' ').toLowerCase();
    return [
      for (final entry in tokens.entries)
        if (entry.value.any(hay.contains)) entry.key,
    ];
  }

  List<TopPlaceRecommendation> computeGuestTop5Places({
    Set<String>? interests,
    double? budgetPhp,
    int limit = 5,
  }) {
    if (_allTrips.isEmpty || limit <= 0) return const [];
    final activeVibes = _interestTokens(interests ?? selectedVibes);
    final baseLat = hasOrigin ? originLat! : MapboxService.davaoCenterLat;
    final baseLng = hasOrigin ? originLng! : MapboxService.davaoCenterLng;

    final scored = <({ExploreTrip place, double score, List<String> reasons, int tier})>[];
    for (final p in _allTrips) {
      final matchedVibes = _matchedInterests(p, activeVibes);

      final distKm = MapboxService.haversineKm(baseLat, baseLng, p.lat, p.lng);
      final proximityNorm = (1.0 - (distKm / 120.0)).clamp(0.0, 1.0);
      final vibeNorm = activeVibes.isEmpty
          ? 0.5
          : (matchedVibes.length / activeVibes.length.clamp(1, 3)).clamp(0.0, 1.0);

      final cost = p.estimatedCostPhp;
      var budgetNorm = 0.65;
      var budgetExceeded = false;
      if (budgetPhp != null && budgetPhp > 0 && cost != null) {
        if (cost <= budgetPhp) {
          budgetNorm = cost == 0 ? 1.0 : (1.0 - (cost / (budgetPhp * 2))).clamp(0.6, 1.0);
        } else {
          budgetExceeded = true;
          budgetNorm = (1.0 - ((cost - budgetPhp) / budgetPhp)).clamp(0.0, 0.35);
        }
      } else if (cost == 0) {
        budgetNorm = 0.9;
      }

      var completenessNorm = 0.0;
      if ((p.description ?? '').trim().isNotEmpty) completenessNorm += 0.35;
      if ((p.activities ?? '').trim().isNotEmpty) completenessNorm += 0.25;
      if ((p.howToGetThere ?? '').trim().isNotEmpty ||
          p.apiDestinationId != null &&
              (_commuteRoutesByDestId[p.apiDestinationId]?.isNotEmpty ?? false)) {
        completenessNorm += 0.2;
      }
      if (p.hasRemoteThumbnail) completenessNorm += 0.2;

      final totalScore = ((vibeNorm * 0.45) +
              (budgetNorm * 0.25) +
              (proximityNorm * 0.20) +
              (completenessNorm * 0.10)) *
          100.0;

      final reasons = <String>[
        if (matchedVibes.isNotEmpty)
          'Matches ${(p.tag ?? matchedVibes.first).toLowerCase()}',
        if (cost == 0)
          'Free entry'
        else if (budgetPhp != null && budgetPhp > 0 && cost != null && cost <= budgetPhp)
          'Within your ${formatCurrencyAmount(budgetPhp)} budget'
        else if (budgetExceeded && cost != null)
          'Above budget (${formatCurrencyAmount(cost)} est.)',
        '${distKm.toStringAsFixed(1)} km from ${hasOrigin ? effectiveOriginLabel : "Davao City"}',
      ];

      scored.add((
        place: p,
        score: totalScore,
        reasons: reasons,
        tier: budgetExceeded ? 2 : 1,
      ));
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    final top = scored.take(limit).toList();
    return [
      for (var i = 0; i < top.length; i++)
        TopPlaceRecommendation(
          rank: i + 1,
          destinationId: top[i].place.apiDestinationId ?? (900000 + i),
          name: top[i].place.title,
          district: top[i].place.municipalityLabel,
          category: top[i].place.tag,
          imageUrl: top[i].place.hasRemoteThumbnail ? top[i].place.thumbnailUrl : null,
          estimatedCost: top[i].place.estimatedCostPhp,
          score: top[i].score,
          reasons: top[i].reasons,
          routeVerified: false,
          travelMode: preferredTravelMode,
          travelDistanceKm: MapboxService.haversineKm(
            baseLat,
            baseLng,
            top[i].place.lat,
            top[i].place.lng,
          ),
          lat: top[i].place.lat,
          lng: top[i].place.lng,
          matchTier: top[i].tier,
        ),
    ];
  }

  List<ExploreTrip> localTop5ExploreTrips({
    Set<String>? interests,
    double? budgetPhp,
    int limit = 5,
  }) {
    final recs = computeGuestTop5Places(
      interests: interests,
      budgetPhp: budgetPhp,
      limit: limit,
    );
    return [for (final rec in recs) resolveExploreTripForRecommendation(rec)];
  }

  static const int maxTripBuilderStops = 12;

  final RouteOptimizer _routeOptimizer = RouteOptimizer();
  String? _builderLockedFirstStopId;
  final Set<String> _builderOptionalStopIds = <String>{};
  String _builderStartMode = 'gps'; // 'gps' | 'hotel' | 'first_stop'
  GeoPoint? _builderHotelOrigin;
  bool _builderRoundtrip = false;
  TripPace _builderPace = TripPace.balanced;

  static const List<GeoPoint> davaoHotelPresets = [
    GeoPoint(
      lat: 7.1056,
      lng: 125.6378,
      label: 'Waterfront Insular Hotel Davao',
    ),
    GeoPoint(
      lat: 7.0644,
      lng: 125.5960,
      label: 'Acacia Hotel Davao / SM Lanang',
    ),
    GeoPoint(
      lat: 7.0731,
      lng: 125.6128,
      label: 'Marco Polo / Downtown Davao',
    ),
    GeoPoint(
      lat: 7.0970,
      lng: 125.6275,
      label: 'Dusit D2 Davao (Lanang)',
    ),
  ];

  String? get builderLockedFirstStopId => _builderLockedFirstStopId;
  String get builderStartMode => _builderStartMode;
  GeoPoint get builderHotelOrigin =>
      _builderHotelOrigin ?? davaoHotelPresets.first;
  bool get builderRoundtrip => _builderRoundtrip;
  TripPace get builderPace => _builderPace;

  bool isStopMustVisit(String stopId) =>
      !_builderOptionalStopIds.contains(stopId);

  void toggleTripBuilderStop(ExploreTrip stop) {
    final idx = _tripBuilderStops.indexWhere((s) => s.id == stop.id);
    if (idx >= 0) {
      _tripBuilderStops.removeAt(idx);
      _builderOptionalStopIds.remove(stop.id);
      if (_builderLockedFirstStopId == stop.id) {
        _builderLockedFirstStopId = null;
      }
    } else if (_tripBuilderStops.length < maxTripBuilderStops) {
      _tripBuilderStops.add(stop);
      analytics.placeAdded();
    }
    notifyListeners();
  }

  void removeTripBuilderStop(String stopId) {
    _tripBuilderStops.removeWhere((s) => s.id == stopId);
    _builderOptionalStopIds.remove(stopId);
    if (_builderLockedFirstStopId == stopId) {
      _builderLockedFirstStopId = null;
    }
    notifyListeners();
  }

  void toggleLockedFirstStop(String stopId) {
    if (_builderLockedFirstStopId == stopId) {
      _builderLockedFirstStopId = null;
    } else {
      _builderLockedFirstStopId = stopId;
      // Locking a stop as first requires keeping it in the itinerary.
      _builderOptionalStopIds.remove(stopId);
    }
    notifyListeners();
  }

  void toggleStopMustVisit(String stopId) {
    if (_builderLockedFirstStopId == stopId) return;
    if (_builderOptionalStopIds.contains(stopId)) {
      _builderOptionalStopIds.remove(stopId);
    } else {
      _builderOptionalStopIds.add(stopId);
    }
    notifyListeners();
  }

  void setBuilderStartMode(String mode, {GeoPoint? hotelOrigin}) {
    _builderStartMode = mode;
    if (hotelOrigin != null) {
      _builderHotelOrigin = hotelOrigin;
    }
    if (mode == 'first_stop') {
      _builderRoundtrip = false;
    }
    notifyListeners();
  }

  void setBuilderRoundtrip(bool value) {
    _builderRoundtrip = value;
    notifyListeners();
  }

  void setBuilderPace(TripPace pace) {
    if (_builderPace == pace) return;
    _builderPace = pace;
    _scheduleSaveState();
    notifyListeners();
  }

  /// Pre-fills the Trip Tray with single places from a curated suggested route.
  int applySuggestedRoute(SuggestedRoute route) {
    _tripBuilderStops.clear();
    _builderOptionalStopIds.clear();
    _builderLockedFirstStopId = null;
    for (final destId in route.destinationIds) {
      if (_tripBuilderStops.length >= maxTripBuilderStops) break;
      final place = _tripsById[destId];
      if (place != null && !_tripBuilderStops.any((s) => s.id == place.id)) {
        _tripBuilderStops.add(place);
      }
    }
    notifyListeners();
    return _tripBuilderStops.length;
  }

  void clearTripBuilder() {
    if (_tripBuilderStops.isEmpty &&
        _builderLockedFirstStopId == null &&
        _builderOptionalStopIds.isEmpty) {
      return;
    }
    _tripBuilderStops.clear();
    _builderOptionalStopIds.clear();
    _builderLockedFirstStopId = null;
    notifyListeners();
  }

  /// Pre-fills the Trip Builder from catalog places matching [cityOrQuery].
  /// Used by Davao Region Encyclopedia and Explore offline/instant plans.
  int seedTripBuilderForPlace(String cityOrQuery, {int limit = 5}) {
    final needle = cityOrQuery.trim().toLowerCase();
    if (needle.isEmpty) return 0;

    final ignoreTokens = {'city', 'island', 'region', 'municipality', 'province'};
    final terms = needle
        .split(RegExp(r'[^a-z0-9]+'))
        .where((t) => t.length >= 2 && !ignoreTokens.contains(t))
        .toList();

    final primary = <ExploreTrip>[];
    final secondary = <ExploreTrip>[];
    final seenIds = <String>{};

    bool matchesField(String field) {
      final lower = field.toLowerCase();
      if (lower.contains(needle)) return true;
      return terms.isNotEmpty && terms.every(lower.contains);
    }

    for (final place in _allTrips) {
      if (matchesField('${place.regionName} ${place.district ?? ''} ${place.title}')) {
        if (seenIds.add(place.id)) primary.add(place);
      } else if (matchesField('${place.description} ${place.tag}')) {
        if (seenIds.add(place.id)) secondary.add(place);
      }
    }

    final candidates = [...primary, ...secondary];
    if (candidates.isEmpty && terms.isNotEmpty) {
      for (final place in _allTrips) {
        final hay =
            '${place.regionName} ${place.district ?? ''} ${place.title} ${place.description}'
                .toLowerCase();
        if (terms.any((t) => t != 'davao' && hay.contains(t)) &&
            seenIds.add(place.id)) {
          candidates.add(place);
        }
      }
    }

    _tripBuilderStops.clear();
    _builderOptionalStopIds.clear();
    _builderLockedFirstStopId = null;
    for (final place in candidates.take(limit)) {
      _tripBuilderStops.add(place);
    }
    notifyListeners();
    return _tripBuilderStops.length;
  }

  RouteStopInput _exploreTripToRouteStop(
    ExploreTrip stop, {
    bool mustVisit = true,
  }) {
    final cleanTitle = stop.title.split('—').first.trim();
    return RouteStopInput(
      id: stop.id,
      name: cleanTitle.isEmpty ? stop.title : cleanTitle,
      lat: stop.lat,
      lng: stop.lng,
      islandGroup: stop.islandGroup,
      stayDurationType: normalizeStayDurationKey(
        normalizeStayDurationType(
          stop.stayDurationType,
          category: stop.tag ?? '',
          overnightFee: stop.overnightFee ?? '',
        ),
      ),
      mustVisit: mustVisit,
    );
  }

  GeoPoint? resolveBuilderOriginPoint({
    String? startMode,
    GeoPoint? hotelOrigin,
  }) {
    final effectiveMode = startMode ?? _builderStartMode;
    switch (effectiveMode) {
      case 'hotel':
        return hotelOrigin ?? builderHotelOrigin;
      case 'first_stop':
        return null;
      case 'gps':
      default:
        return _routeOriginFromUserLocation();
    }
  }

  GeoCoord? _resolveBuilderOriginCoord({
    String? startMode,
    GeoPoint? hotelOrigin,
  }) {
    final pt = resolveBuilderOriginPoint(
      startMode: startMode,
      hotelOrigin: hotelOrigin,
    );
    if (pt == null) return null;
    return GeoCoord(
      lat: pt.lat,
      lng: pt.lng,
      islandGroup: _inferIslandGroupFromCoords(pt.lat, pt.lng),
      label: pt.label ?? 'Starting Point',
    );
  }

  int suggestedTripBuilderDays({TripPace? pace}) {
    if (_tripBuilderStops.isEmpty) return 1;
    return previewTripBuilderPlan(days: 1, pace: pace).suggestedDays;
  }

  /// Instant synchronous multi-day route preview computed purely on device.
  RoutePlanResult previewTripBuilderPlan({
    required int days,
    TripPace? pace,
    String? startMode,
    GeoPoint? hotelOrigin,
    bool? roundtrip,
    bool pruneOptionalToFit = false,
  }) {
    final inputs = _tripBuilderStops
        .map((s) => _exploreTripToRouteStop(s, mustVisit: isStopMustVisit(s.id)))
        .toList();
    final effectiveMode = startMode ?? _builderStartMode;
    final originCoord = _resolveBuilderOriginCoord(
      startMode: effectiveMode,
      hotelOrigin: hotelOrigin,
    );
    final effectiveRoundtrip =
        (roundtrip ?? _builderRoundtrip) && originCoord != null;
    return _routeOptimizer.planRoute(
      stops: inputs,
      days: days.clamp(1, 14),
      pace: pace ?? _builderPace,
      origin: originCoord,
      roundtrip: effectiveRoundtrip,
      lockedFirstId: _builderLockedFirstStopId,
      driving: preferredTravelMode == 'driving',
      pruneOptionalToFit: pruneOptionalToFit,
    );
  }

  void resetPlanningState() {
    _planningState = null;
    _planningRevision = 0;
    _prioritySkipped = false;
    _preflightCostConfirmed = false;
  }

  /// Prepares a fresh, clean planning session when entering onboarding without
  /// notifying listeners during widget initialization.
  void resetPlanningForOnboarding() {
    _chatMessages.clear();
    _tripBuilderStops.clear();
    _builderOptionalStopIds.clear();
    _builderLockedFirstStopId = null;
    resetPlanningState();
    _ensurePlanningState();
  }

  /// Updates whole-trip budget in the current planning state and bumps revision.
  void updatePlanningBudget(double totalBudgetPhp) {
    final state = _ensurePlanningState();
    state['total_budget'] = totalBudgetPhp.clamp(500, 9999999).toStringAsFixed(2);
    state['budget_scope'] = 'whole_trip';
    _planningRevision++;
    notifyListeners();
  }

  // AI Strict Budget & Route Mode Preferences
  bool strictBudgetFilter = false;
  String preferredTravelMode = 'driving'; // driving | public_transport | walking | cycling

  void setStrictBudgetFilter(bool value) {
    if (strictBudgetFilter == value) return;
    strictBudgetFilter = value;
    _scheduleSaveState();
    notifyListeners();
  }

  void setPreferredTravelMode(String mode) {
    final normalized = mode == 'commute' ? 'public_transport' : mode;
    if (preferredTravelMode == normalized) return;
    preferredTravelMode = normalized;
    _scheduleSaveState();
    notifyListeners();
  }

  // Trip Memories & Notifications (replacing deprecated Booking Basket)
  final List<TripMemoryItem> _memories = [];
  List<TripMemoryItem> get memories => List.unmodifiable(_memories);

  final List<AppNotificationItem> _notifications = [];
  List<AppNotificationItem> get notifications =>
      List.unmodifiable(_notifications);
  int _unreadNotificationCount = 0;
  int get unreadNotificationCount => _unreadNotificationCount;

  final List<FriendListItem> _friends = [];
  List<FriendListItem> get friends => List.unmodifiable(_friends);

  final List<FriendRequestItem> _incomingFriendRequests = [];
  List<FriendRequestItem> get incomingFriendRequests =>
      List.unmodifiable(_incomingFriendRequests);

  final List<FriendRequestItem> _outgoingFriendRequests = [];
  List<FriendRequestItem> get outgoingFriendRequests =>
      List.unmodifiable(_outgoingFriendRequests);

  int get incomingFriendRequestCount => _incomingFriendRequests.length;
  bool _loadingFriends = false;
  bool get loadingFriends => _loadingFriends;

  bool _isAppInForeground = true;
  bool get isAppInForeground => _isAppInForeground;
  final Set<int> _hydratedAiRunIds = {};
  int? _pendingAiSinceEpochMs;

  void setAppForegroundState(bool inForeground) {
    _isAppInForeground = inForeground;
  }

  // User Profile & Navigation State
  UserProfile _profile = const UserProfile();
  bool _placeholderNameMigrated = false;
  bool _legacyFavoritesMigrated = false;
  UserProfile get profile => _profile;

  int _activeNavIndex = 2; // 0: Trips, 1: Discover, 2: Chat (center), 3: Memories, 4: Profile
  int get activeNavIndex => _activeNavIndex;

  bool _discoverMapFullScreen = false;
  bool get discoverMapFullScreen => _discoverMapFullScreen;

  void setDiscoverMapFullScreen(bool value) {
    if (_discoverMapFullScreen == value) return;
    _discoverMapFullScreen = value;
    notifyListeners();
  }

  /// Takes the traveler to the chat and asks Lakbay AI to plan, instead of
  /// building a ready-made itinerary from a template.
  Future<void> planInChat(String prompt) {
    setActiveNavIndex(2);
    return sendChatMessage(prompt);
  }

  void setActiveNavIndex(int index) {
    if (_activeNavIndex == index) return;
    _activeNavIndex = index;
    if (index != 1) _discoverMapFullScreen = false;
    notifyListeners();
  }

  void updateProfile({
    required String firstName,
    required String lastName,
    required String headline,
    required String location,
    required String email,
  }) {
    final cleanFirst = firstName.trim();
    final cleanLast = lastName.trim();
    final combined = '$cleanFirst $cleanLast'.trim().toLowerCase();
    final rejectPlaceholder = combined == 'lakbay traveler';
    final cleanHeadline = headline.trim();
    final cleanLocation = location.trim();
    _profile = _profile.copyWith(
      firstName: rejectPlaceholder ? '' : cleanFirst,
      lastName: rejectPlaceholder ? '' : cleanLast,
      headline: cleanHeadline,
      location: cleanLocation,
      email: email.trim(),
    );
    _scheduleSaveState();
    notifyListeners();
    if (isSignedIn && apiCatalog.isConfigured) {
      final serverFullName = !rejectPlaceholder && combined.isNotEmpty
          ? '$cleanFirst $cleanLast'.trim()
          : null;
      unawaited(
        apiCatalog.updateMyProfile(
          _authSession!.accessToken,
          fullName: serverFullName,
          headline: cleanHeadline,
          location: cleanLocation,
        ),
      );
    }
  }

  /// Loads this traveler's username, avatar, cover, headline, and location.
  Future<void> refreshUsername() async {
    if (!isSignedIn || !apiCatalog.isConfigured) return;
    final account = await apiCatalog.fetchMyAccount(_authSession!.accessToken);
    if (account == null) return;
    final username = account.username ?? _profile.username;
    final avatar = account.avatarUrl ?? _profile.avatarUrl;
    // The server is the source of truth: no cover there means the default.
    final cover = account.coverUrl ?? '';
    final headline = account.headline ?? _profile.headline;
    final location = account.location ?? _profile.location;
    if (username == _profile.username &&
        avatar == _profile.avatarUrl &&
        cover == _profile.coverUrl &&
        headline == _profile.headline &&
        location == _profile.location) {
      return;
    }
    _profile = _profile.copyWith(
      username: username,
      avatarUrl: avatar,
      coverUrl: cover,
      headline: headline,
      location: location,
    );
    _scheduleSaveState();
    notifyListeners();
  }

  /// Uploads a new profile photo. Returns null on success, or the reason it
  /// failed, in the server's words, to show to the traveler.
  Future<String?> uploadProfilePhoto({
    Uint8List? bytes,
    String? path,
    String? filename,
  }) async {
    if (!isSignedIn) return 'Sign in to add a profile photo.';
    try {
      final url = await apiCatalog.uploadMyAvatar(
        _authSession!.accessToken,
        fileBytes: bytes,
        filePath: path,
        filename: filename,
      );
      _profile = _profile.copyWith(avatarUrl: url);
      _scheduleSaveState();
      notifyListeners();
      return null;
    } on LakbayApiException catch (e) {
      return e.message;
    } catch (_) {
      return "Couldn't upload the photo. Please try again.";
    }
  }

  /// Uploads a new profile cover photo. Returns null on success, or the reason
  /// it failed, in the server's words.
  Future<String?> uploadCoverPhoto({
    Uint8List? bytes,
    String? path,
    String? filename,
  }) async {
    if (!isSignedIn) return 'Sign in to add a cover photo.';
    try {
      final url = await apiCatalog.uploadMyCover(
        _authSession!.accessToken,
        fileBytes: bytes,
        filePath: path,
        filename: filename,
      );
      _profile = _profile.copyWith(coverUrl: url);
      _scheduleSaveState();
      notifyListeners();
      return null;
    } on LakbayApiException catch (e) {
      return e.message;
    } catch (_) {
      return "Couldn't upload the photo. Please try again.";
    }
  }

  /// Removes the cover photo, back to the default banner. Returns null on
  /// success, or the reason it failed.
  Future<String?> removeCoverPhoto() async {
    if (!isSignedIn) return null;
    try {
      await apiCatalog.removeMyCover(_authSession!.accessToken);
      _profile = _profile.copyWith(coverUrl: '');
      _scheduleSaveState();
      notifyListeners();
      return null;
    } on LakbayApiException catch (e) {
      return e.message;
    } catch (_) {
      return "Couldn't remove the photo. Please try again.";
    }
  }

  /// Saves a new username. Returns null on success, or the reason it was
  /// refused (taken, not allowed, offline) to show to the traveler.
  Future<String?> saveUsername(String input) async {
    final wanted = input.trim().replaceFirst(RegExp(r'^@'), '');
    if (wanted.isEmpty || wanted == _profile.username) return null;
    if (!isSignedIn) return 'Sign in to choose a username.';
    try {
      final saved = await apiCatalog.updateMyUsername(
        _authSession!.accessToken,
        wanted,
      );
      _profile = _profile.copyWith(username: saved);
      _scheduleSaveState();
      notifyListeners();
      return null;
    } on LakbayApiException catch (e) {
      return e.message;
    } catch (_) {
      return "Couldn't save your username. Check your connection and try again.";
    }
  }

  // Conversational AI Chat Sessions & Active Messages
  final List<ChatSession> _chatSessions = [];
  List<ChatSession> get chatSessions => List.unmodifiable(_chatSessions);
  String _activeChatId = 'chat_new';
  String get activeChatId => _activeChatId;

  final List<ChatMessage> _chatMessages = [];
  List<ChatMessage> get chatMessages => List.unmodifiable(_chatMessages);

  // Local persistence & optional cloud sync state
  SharedPreferences? _prefs;
  static const String _storageKey = 'lakbay_traveler_state_v1';
  LakbayAuthSession? _authSession;
  LakbayAuthSession? get authSession => _authSession;
  bool get isSignedIn =>
      _authSession != null && _authSession!.accessToken.isNotEmpty;

  bool _isSyncingCatalog = false;
  bool get isSyncingCatalog => _isSyncingCatalog;
  bool _isOfflineCatalog = false;
  bool get isOfflineCatalog => _isOfflineCatalog;

  /// True when the saved catalog is all there is, or a request just failed to
  /// reach the server. The offline banner shows while this is true.
  bool get isOffline => _isOfflineCatalog || !apiCatalog.isReachable;
  DateTime? _lastCatalogSyncAt;
  DateTime? get lastCatalogSyncAt => _lastCatalogSyncAt;

  final Map<int, List<HotelOffer>> _hotelRatesByDestId = {};
  final Map<int, List<AdminTransportRate>> _transportRatesByDestId = {};
  final Map<int, List<CommuteRoute>> _commuteRoutesByDestId = {};

  List<AdminTransportRate> transportRatesForDestination(int destId) =>
      List.unmodifiable(_transportRatesByDestId[destId] ?? const []);

  List<CommuteRoute> commuteRoutesForDestination(int destId) =>
      List.unmodifiable(_commuteRoutesByDestId[destId] ?? const []);

  Future<List<CommuteRoute>> ensureCommuteRoutesLoaded(int destId) async {
    if (_commuteRoutesByDestId.containsKey(destId)) {
      return commuteRoutesForDestination(destId);
    }
    if (!apiCatalog.isConfigured) return const [];
    final routes = await apiCatalog.fetchCommuteRoutes(destId);
    if (routes != null) {
      _commuteRoutesByDestId[destId] = routes;
      notifyListeners();
      return List.unmodifiable(routes);
    }
    return const [];
  }

  void _scheduleSaveState() {
    final prefs = _prefs;
    if (prefs == null) return;
    try {
      final payload = <String, dynamic>{
        'hasCompletedOnboarding': _hasCompletedOnboarding,
        'isGuestBrowsing': _isGuestBrowsing,
        'hasCompletedPostAuthSetup': _hasCompletedPostAuthSetup,
        'locale': _locale,
        'aiLanguage': _aiLanguage,
        'temperatureUnit': temperatureUnit,
        'priceDropAlertsEnabled': priceDropAlertsEnabled,
        'locationSharingEnabled': locationSharingEnabled,
        'userLat': ?_userLat,
        'userLng': ?_userLng,
        'manualOriginLat': ?_manualOriginLat,
        'manualOriginLng': ?_manualOriginLng,
        if (_manualOriginLabel != null && _manualOriginLabel!.trim().isNotEmpty)
          'manualOriginLabel': _manualOriginLabel,
        'selectedVibes': selectedVibes.toList(),
        'preferenceGroups': _preferenceGroups.map((g) => g.toJson()).toList(),
        'categoryFacets': _categoryFacets.map((c) => c.toJson()).toList(),
        'travelCompanion': travelCompanion,
        'profile': _profile.toJson(),
        'placeholderNameMigrated': _placeholderNameMigrated,
        'legacyFavoritesMigrated': _legacyFavoritesMigrated,
        'bucketListTripIds': _bucketListTripIds.toList(),
        'bucketListCities': _bucketListCities.toList(),
        'savedTrips': _savedTrips.map((t) => t.toJson()).toList(),
        'memories': _memories.take(60).map((m) => m.toJson()).toList(),
        'strictBudgetFilter': strictBudgetFilter,
        'preferredTravelMode': preferredTravelMode,
        'builderPace': _builderPace.key,
        'activeMapStyle': _activeMapStyle.id,
        'showLiveTraffic': _showLiveTraffic,
        if (_styleBeforeTraffic != null)
          'styleBeforeTraffic': _styleBeforeTraffic!.id,
        'chatSessions': _chatSessions.take(12).map((s) => s.toJson()).toList(),
        'activeChatId': _activeChatId,
        'hydratedAiRunIds': _hydratedAiRunIds.toList().reversed.take(40).toList(),
        'preflightCostConfirmed': _preflightCostConfirmed,
        if (_locationPromptDismissedUntilMs != null)
          'locationPromptDismissedUntilMs': _locationPromptDismissedUntilMs,
        if (_notificationPromptDismissedUntilMs != null)
          'notificationPromptDismissedUntilMs':
              _notificationPromptDismissedUntilMs,
        if (_pendingAiSinceEpochMs != null)
          'pendingAiSinceEpochMs': _pendingAiSinceEpochMs,
        if (_authSession != null) 'authSession': _authSession!.toJson(),
      };
      prefs.setString(_storageKey, jsonEncode(payload));
    } catch (e) {
      debugPrint('Failed to persist Lakbay+ state: $e');
    }
  }

  void _restorePersistedState() {
    final raw = _prefs?.getString(_storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      _hasCompletedOnboarding =
          map['hasCompletedOnboarding'] as bool? ?? _hasCompletedOnboarding;
      _isGuestBrowsing = map['isGuestBrowsing'] as bool? ?? _isGuestBrowsing;
      _hasCompletedPostAuthSetup =
          map['hasCompletedPostAuthSetup'] as bool? ??
              _hasCompletedPostAuthSetup;
      final savedLocale = map['locale'] as String?;
      if (savedLocale != null && savedLocale.isNotEmpty) _locale = savedLocale;
      final savedAiLang = map['aiLanguage'] as String?;
      if (savedAiLang != null && supportedAiLanguages.contains(savedAiLang)) {
        _aiLanguage = savedAiLang;
      }
      final savedTemp = map['temperatureUnit'] as String?;
      if (savedTemp == 'C' || savedTemp == 'F') temperatureUnit = savedTemp!;
      priceDropAlertsEnabled =
          map['priceDropAlertsEnabled'] as bool? ?? priceDropAlertsEnabled;
      locationSharingEnabled =
          map['locationSharingEnabled'] as bool? ?? locationSharingEnabled;
      _userLat = (map['userLat'] as num?)?.toDouble();
      _userLng = (map['userLng'] as num?)?.toDouble();
      _manualOriginLat = (map['manualOriginLat'] as num?)?.toDouble();
      _manualOriginLng = (map['manualOriginLng'] as num?)?.toDouble();
      final savedManualLabel = (map['manualOriginLabel'] as String?)?.trim();
      _manualOriginLabel =
          (savedManualLabel != null && savedManualLabel.isNotEmpty)
              ? savedManualLabel
              : null;
      _preflightCostConfirmed =
          map['preflightCostConfirmed'] as bool? ?? _preflightCostConfirmed;
      _locationPromptDismissedUntilMs =
          (map['locationPromptDismissedUntilMs'] as num?)?.toInt();
      _notificationPromptDismissedUntilMs =
          (map['notificationPromptDismissedUntilMs'] as num?)?.toInt();

      final vibes = map['selectedVibes'] as List<dynamic>?;
      if (vibes != null) {
        selectedVibes
          ..clear()
          ..addAll(vibes.map((e) => e.toString()));
      }
      final savedGroups = map['preferenceGroups'] as List<dynamic>?;
      if (savedGroups != null) {
        _preferenceGroups = savedGroups
            .whereType<Map<String, dynamic>>()
            .map(PreferenceGroup.fromJson)
            .toList();
      }
      final savedCategories = map['categoryFacets'] as List<dynamic>?;
      if (savedCategories != null) {
        _categoryFacets = savedCategories
            .whereType<Map<String, dynamic>>()
            .map(CategoryFacet.fromJson)
            .where((c) => c.key.isNotEmpty && c.label.isNotEmpty)
            .toList();
      }
      travelCompanion =
          map['travelCompanion'] as String? ?? travelCompanion;
      _placeholderNameMigrated =
          map['placeholderNameMigrated'] as bool? ?? false;
      _legacyFavoritesMigrated =
          map['legacyFavoritesMigrated'] as bool? ?? false;
      var needsMigrationPersist = false;
      if (map['profile'] is Map<String, dynamic>) {
        var restored = UserProfile.fromJson(
          map['profile'] as Map<String, dynamic>,
        );
        if (!_placeholderNameMigrated) {
          if (restored.fullName.toLowerCase() == 'lakbay traveler') {
            restored = restored.copyWith(firstName: '', lastName: '');
          }
          _placeholderNameMigrated = true;
          needsMigrationPersist = true;
        }
        _profile = restored;
      }
      final bucketTrips = map['bucketListTripIds'] as List<dynamic>?;
      if (bucketTrips != null) {
        _bucketListTripIds
          ..clear()
          ..addAll(bucketTrips.map((e) => e.toString()));
      }
      final bucketCities = map['bucketListCities'] as List<dynamic>?;
      if (bucketCities != null) {
        _bucketListCities
          ..clear()
          ..addAll(bucketCities.map((e) => e.toString()));
      }
      final savedTripsList = map['savedTrips'] as List<dynamic>?;
      if (savedTripsList != null) {
        _savedTrips
          ..clear()
          ..addAll(
            savedTripsList
                .whereType<Map<String, dynamic>>()
                .map(ItineraryTrip.fromJson),
          );
      }
      final memoriesList = map['memories'] as List<dynamic>?;
      if (memoriesList != null) {
        _memories
          ..clear()
          ..addAll(
            memoriesList
                .whereType<Map<String, dynamic>>()
                .map(TripMemoryItem.fromJson),
          );
      }
      strictBudgetFilter = map['strictBudgetFilter'] as bool? ?? false;
      final savedMode = map['preferredTravelMode'] as String?;
      final normalizedMode =
          savedMode == 'commute' ? 'public_transport' : savedMode;
      if (normalizedMode == 'driving' ||
          normalizedMode == 'public_transport' ||
          normalizedMode == 'walking' ||
          normalizedMode == 'cycling') {
        preferredTravelMode = normalizedMode!;
      }
      final savedPace = map['builderPace'] as String?;
      if (savedPace != null && savedPace.isNotEmpty) {
        _builderPace = TripPace.fromKey(savedPace);
      }
      final savedMapStyleId = map['activeMapStyle'] as String?;
      if (savedMapStyleId != null) {
        final matched = MapboxStylePreset.values
            .where((s) => s.id == savedMapStyleId)
            .firstOrNull;
        if (matched != null) _activeMapStyle = matched;
      }
      final savedBeforeId = map['styleBeforeTraffic'] as String?;
      if (savedBeforeId != null) {
        _styleBeforeTraffic = MapboxStylePreset.values
            .where((s) => s.id == savedBeforeId)
            .firstOrNull;
      }
      _showLiveTraffic = map['showLiveTraffic'] as bool? ?? false;
      if (_activeMapStyle == MapboxStylePreset.satelliteStreets) {
        _showLiveTraffic = false;
        _styleBeforeTraffic = null;
      } else if (_showLiveTraffic &&
          _activeMapStyle != MapboxStylePreset.navigationNight) {
        _activeMapStyle = MapboxStylePreset.navigationDay;
      }
      final sessionsList = map['chatSessions'] as List<dynamic>?;
      if (sessionsList != null && sessionsList.isNotEmpty) {
        _chatSessions
          ..clear()
          ..addAll(
            sessionsList
                .whereType<Map<String, dynamic>>()
                .map(ChatSession.fromJson),
          );
        final activeId = map['activeChatId'] as String?;
        if (activeId != null &&
            _chatSessions.any((s) => s.id == activeId)) {
          _activeChatId = activeId;
          _chatMessages
            ..clear()
            ..addAll(
              _chatSessions.firstWhere((s) => s.id == activeId).messages,
            );
        }
      }
      final savedHydrated = map['hydratedAiRunIds'] as List<dynamic>?;
      if (savedHydrated != null) {
        _hydratedAiRunIds
          ..clear()
          ..addAll(savedHydrated.whereType<num>().map((e) => e.toInt()));
      }
      _pendingAiSinceEpochMs =
          (map['pendingAiSinceEpochMs'] as num?)?.toInt();
      if (map['authSession'] is Map<String, dynamic>) {
        _authSession = LakbayAuthSession.fromJson(
          map['authSession'] as Map<String, dynamic>,
        );
      }
      if (needsMigrationPersist) {
        _scheduleSaveState();
      }
    } catch (e) {
      debugPrint('Failed to restore Lakbay+ persisted state: $e');
    }
  }

  void startNewChat() {
    final newId = 'chat_${DateTime.now().millisecondsSinceEpoch}';
    final session = ChatSession(
      id: newId,
      title: 'New Trip',
      groupLabel: 'Today',
      isTrip: false,
      createdAt: DateTime.now(),
      messages: const [],
    );
    _chatSessions.insert(0, session);
    _activeChatId = newId;
    _chatMessages.clear();
    _pendingItineraryIntent = false;
    resetPlanningState();
    notifyListeners();
  }

  void selectChatSession(String id) {
    final idx = _chatSessions.indexWhere((s) => s.id == id);
    if (idx < 0) return;
    _activeChatId = id;
    _pendingItineraryIntent = false;
    _chatMessages
      ..clear()
      ..addAll(_chatSessions[idx].messages);
    resetPlanningState();
    notifyListeners();
  }

  /// Removes one chat from this phone. Returns the removed chat and where it
  /// was, so the caller can offer Undo through [restoreChatSession].
  ({ChatSession session, int index})? deleteChatSession(String id) {
    final idx = _chatSessions.indexWhere((s) => s.id == id);
    if (idx < 0) return null;
    final removed = _chatSessions.removeAt(idx);
    if (id == _activeChatId) _openFreshChatAfterDelete();
    notifyListeners();
    return (session: removed, index: idx);
  }

  /// Puts a chat deleted by [deleteChatSession] back where it was.
  void restoreChatSession(ChatSession session, int index) {
    if (_chatSessions.any((s) => s.id == session.id)) return;
    _chatSessions.insert(index.clamp(0, _chatSessions.length), session);
    notifyListeners();
  }

  /// Removes every chat from this phone and starts a blank one.
  void clearChatHistory() {
    _chatSessions.clear();
    _openFreshChatAfterDelete();
    notifyListeners();
  }

  void _openFreshChatAfterDelete() {
    final newId = 'chat_${DateTime.now().millisecondsSinceEpoch}';
    _chatSessions.insert(
      0,
      ChatSession(
        id: newId,
        title: 'New Trip',
        groupLabel: 'Today',
        isTrip: false,
        createdAt: DateTime.now(),
        messages: const [],
      ),
    );
    _activeChatId = newId;
    _chatMessages.clear();
    resetPlanningState();
  }

  static const _installIdKey = 'lakbay_install_id_v1';

  /// This install's id: made on first run and kept, including across sign-out, so
  /// a guest's AI allowance stays the same one (see `apiCatalog.installId`).
  String _loadOrCreateInstallId(SharedPreferences prefs) {
    final saved = prefs.getString(_installIdKey);
    if (saved != null && saved.isNotEmpty) return saved;
    final created = newInstallId();
    unawaited(prefs.setString(_installIdKey, created));
    return created;
  }

  Future<void> initialize() async {
    if (_isInitialized) return;

    await Future.wait([
      _loadBackdrops(),
      _loadOnboarding(),
      _loadExploreTripsAndSections(),
      _loadDavaoEncyclopedia(),
    ]);

    try {
      _prefs ??= await SharedPreferences.getInstance();
      apiCatalog.installId = _loadOrCreateInstallId(_prefs!);
      _restorePersistedState();
    } catch (_) {
      // Pure Dart / headless tests can skip SharedPreferences gracefully.
    }
    _migrateLegacyFavoriteComboIds();
    _seedInitialTripsAndChat();
    _isInitialized = true;
    notifyListeners();

    if (apiCatalog.isConfigured) {
      refreshFromApi();
      refreshPreferenceGroups();
      if (isSignedIn) {
        syncTripsFromBackend();
        _syncPushNotifications();
      }
    }
    refreshLiveFxRates();
    if (_hasCompletedOnboarding && locationSharingEnabled) {
      refreshCurrentLocationSilently(requireExistingGrant: true);
    }
  }

  Timer? _catalogRetryTimer;
  int _catalogRetryCount = 0;

  /// While the catalog cannot load for a reason that may clear by itself
  /// ([retry]), tries again: 5 s, 10 s, 20 s, 40 s, then every minute. A
  /// sleeping server can take a minute to wake and its first request times
  /// out without marking it unreachable, so nothing else would clear the
  /// offline banner until the traveler tapped it.
  void _scheduleCatalogRetry(bool retry) {
    _catalogRetryTimer?.cancel();
    _catalogRetryTimer = null;
    if (!retry || _disposed) {
      _catalogRetryCount = 0;
      return;
    }
    final seconds = math.min(60, 5 << math.min(_catalogRetryCount, 4));
    _catalogRetryCount++;
    _catalogRetryTimer = Timer(Duration(seconds: seconds), () {
      _catalogRetryTimer = null;
      if (!_disposed) unawaited(refreshFromApi());
    });
  }

  /// Syncs live active destinations from `/api/v1/destinations`: upserts active
  /// records, updates details/images/prices, and removes deactivated `api_*` items.
  Future<void> refreshFromApi() async {
    final remoteTrips = await apiCatalog.fetchAllActiveDestinations();
    var changed = false;
    final offlineNow =
        apiCatalog.lastDestinationsFetchFailed && remoteTrips.isEmpty;
    if (_isOfflineCatalog != offlineNow) {
      _isOfflineCatalog = offlineNow;
      changed = true;
    }
    _scheduleCatalogRetry(
      offlineNow && apiCatalog.lastDestinationsFailureTransient,
    );

    final remoteIds = remoteTrips.map((t) => t.id).toSet();
    final staleApiIds = _allTrips
        .where((t) => t.id.startsWith('api_') && !remoteIds.contains(t.id))
        .map((t) => t.id)
        .toList();
    if (staleApiIds.isNotEmpty) {
      _allTrips.removeWhere((t) => staleApiIds.contains(t.id));
      for (final staleId in staleApiIds) {
        _tripsById.remove(staleId);
      }
      changed = true;
    }

    for (final trip in remoteTrips) {
      final existing = _tripsById[trip.id];
      if (existing == null) {
        _tripsById[trip.id] = trip;
        _allTrips.insert(0, trip);
        changed = true;
      } else if (_catalogFingerprint(existing) != _catalogFingerprint(trip)) {
        // Any admin edit (fees, hours, notes, activities, ...) must land.
        _tripsById[trip.id] = trip;
        final idx = _allTrips.indexWhere((t) => t.id == trip.id);
        if (idx >= 0) {
          _allTrips[idx] = trip;
        }
        changed = true;
      }
    }

    final featuredTrips = await apiCatalog.fetchFeaturedDestinations(limit: 10);
    if (featuredTrips.isNotEmpty) {
      for (final f in featuredTrips) {
        _tripsById[f.id] = f;
      }
      _heroTrip = featuredTrips.first.copyWith(tag: 'TOP DAVAO PICK');
      _rebuildDynamicDiscoverySections(featuredTrips);
      changed = true;
    } else if (_heroTrip != null && _heroTrip!.id.startsWith('api_')) {
      final updatedHero = _tripsById[_heroTrip!.id];
      if (updatedHero != null) {
        _heroTrip = updatedHero.copyWith(tag: _heroTrip!.tag);
      }
    }

    if (_followMovedCatalogPins()) changed = true;

    _lastCatalogSyncAt = DateTime.now();
    if (changed) {
      notifyListeners();
    }
  }

  /// Rebuilds Explore discovery shelves dynamically from live catalog +
  /// admin-curated featured picks so Admin edits/deactivations reflect immediately.
  void _rebuildDynamicDiscoverySections(List<ExploreTrip> featured) {
    final sections = <DiscoverySection>[];
    if (featured.isNotEmpty) {
      sections.add(
        DiscoverySection(
          id: 'top_davao_picks',
          title: 'Top Davao Picks',
          subtitle: 'Handpicked across Davao Region',
          items: featured
              .map(
                (t) => DiscoverySectionItem(
                  tripId: t.id,
                  tag: t.tag ?? 'Place',
                ),
              )
              .toList(),
        ),
      );
    }

    final byRegion = <String, List<ExploreTrip>>{};
    for (final place in _allTrips) {
      final region = place.regionName;
      byRegion.putIfAbsent(region, () => []).add(place);
    }
    for (final entry in byRegion.entries) {
      if (entry.value.isEmpty) continue;
      sections.add(
        DiscoverySection(
          id: 'region_${entry.key.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_')}',
          title: entry.key,
          subtitle: '${DayLabels.countOf(entry.value.length, 'place')} to explore',
          items: entry.value
              .take(8)
              .map(
                (t) => DiscoverySectionItem(
                  tripId: t.id,
                  tag: t.tag ?? 'Place',
                ),
              )
              .toList(),
        ),
      );
    }
    if (sections.isNotEmpty) {
      _discoverySections = sections;
    }
  }

  Future<WeatherForecastBundle?> fetchDetailedWeather({
    required double lat,
    required double lng,
    int days = 16,
  }) async {
    if (!apiCatalog.isConfigured) return null;
    return apiCatalog.getDetailedWeatherForecast(
      _authSession?.accessToken,
      lat: lat,
      lng: lng,
      days: days,
    );
  }

  /// Active transport mode parsed from the current chat/planner state, or null.
  String? get activePlanningTravelMode {
    final raw = _planningState?['selected_transport_option_ids'];
    if (raw is! List || raw.isEmpty) return null;
    final modes = raw.map((e) => e.toString().trim()).toSet();
    if (modes.length == 1 && modes.contains('mode:personal_vehicle')) {
      return 'driving';
    }
    if (modes.length == 1 && modes.contains('mode:walking')) {
      return 'walking';
    }
    return 'public_transport';
  }

  /// Selected start date from active AI chat / planning state, or null.
  DateTime? get activePlanningStartDate {
    final raw = (_planningState?['travel_start_date'] ?? '').toString().trim();
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return null;
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  /// Every field an admin can edit, so a change to any of them is applied.
  static String _catalogFingerprint(ExploreTrip t) => [
        t.title,
        t.lat,
        t.lng,
        t.thumbnailUrl,
        t.tag,
        t.district,
        t.description,
        t.activities,
        t.estimatedCostPhp,
        t.entranceFee,
        t.overnightFee,
        t.operatingHours,
        t.bestTimeToVisit,
        t.travelNotes,
        t.whatToBring,
        t.islandGroup,
        t.normalizedStayDurationType ?? '',
        t.mediaUrl ?? '',
        t.mediaType ?? '',
        t.mediaDurationSeconds?.toString() ?? '',
      ].join('\u0001');

  /// Saved trips keep their own copy of each stop's coordinates. When an admin
  /// moves a destination's pin, move matching stops too and drop the cached
  /// road geometry, which ended at the old point. Returns true if any trip
  /// changed.
  bool _followMovedCatalogPins() {
    const movedMeters = 25.0;
    var anyChanged = false;
    for (var i = 0; i < _savedTrips.length; i++) {
      final trip = _savedTrips[i];
      var tripChanged = false;
      ExploreTrip? pinFor(int? destinationId) => destinationId == null
          ? null
          : _tripsById['api_$destinationId'];
      bool moved(ExploreTrip place, double lat, double lng) =>
          MapboxService.calculateRouteDistanceKm([
            GeoPoint(lat: lat, lng: lng),
            GeoPoint(lat: place.lat, lng: place.lng),
          ]) *
              1000 >
          movedMeters;

      final days = [
        for (final day in trip.days)
          () {
            var dayChanged = false;
            final stops = [
              for (final stop in day.stops)
                () {
                  final place = pinFor(stop.destinationId);
                  if (place == null || !moved(place, stop.lat, stop.lng)) {
                    return stop;
                  }
                  dayChanged = true;
                  return stop.copyWith(lat: place.lat, lng: place.lng);
                }(),
            ];
            final dayPlace = pinFor(day.apiDestinationId);
            final dayMoved =
                dayPlace != null && moved(dayPlace, day.lat, day.lng);
            if (!dayChanged && !dayMoved) return day;
            tripChanged = true;
            return day.copyWith(
              stops: stops,
              lat: dayMoved ? dayPlace.lat : null,
              lng: dayMoved ? dayPlace.lng : null,
            );
          }(),
      ];
      if (!tripChanged) continue;
      _savedTrips[i] = trip.copyWith(days: days, routeSegments: const []);
      anyChanged = true;
    }
    if (anyChanged) _scheduleSaveState();
    return anyChanged;
  }

  /// Catalog refresh when the app returns to the foreground, at most every
  /// [maxAge], so admin edits reach a long-open app without a restart.
  Future<void> refreshCatalogIfStale({
    Duration maxAge = const Duration(minutes: 15),
  }) async {
    if (!apiCatalog.isConfigured) return;
    final last = _lastCatalogSyncAt;
    if (last != null && DateTime.now().difference(last) < maxAge) return;
    await refreshFromApi();
  }

  Future<int> syncCatalogWithApi() async {
    _isSyncingCatalog = true;
    notifyListeners();
    try {
      await Future.wait([
        refreshFromApi(),
        refreshLiveFxRates(),
        if (isSignedIn) syncTripsFromBackend(),
      ]);
      return _allTrips.where((t) => t.id.startsWith('api_')).length;
    } finally {
      _isSyncingCatalog = false;
      notifyListeners();
    }
  }

  Future<void> refreshLiveFxRates() async {
    final rates = await apiCatalog.fetchLiveUsdRates();
    if (rates == null || rates.isEmpty) return;
    _currencyRates.addAll(rates);
    notifyListeners();
  }

  Future<void> signInWithBackend({
    required String email,
    required String password,
  }) async {
    final session = await apiCatalog.login(email: email, password: password);
    if (!_hasCompletedPostAuthSetup &&
        selectedVibes.isEmpty &&
        !locationSharingEnabled) {
      _needsPostAuthSetup = true;
    }
    _applyAuthSession(session);
    await syncTripsFromBackend();
  }

  Future<void> registerWithBackend({
    required String fullName,
    required String email,
    required String password,
    String? confirmPassword,
  }) async {
    final session = await apiCatalog.register(
      fullName: fullName,
      email: email,
      password: password,
      confirmPassword: confirmPassword,
    );
    final alreadyPersonalized = _hasCompletedOnboarding &&
        (selectedVibes.isNotEmpty ||
            locationSharingEnabled ||
            routeOrigin != null);
    _hasCompletedPostAuthSetup = alreadyPersonalized;
    _needsPostAuthSetup = !alreadyPersonalized;
    _applyAuthSession(session);
  }

  /// Signs in with Google. When there is no Lakbay account for that Google
  /// email, this throws [GoogleAccountNotRegistered] (carrying the Google
  /// token) so the screen can ask; call again with `existingIdToken` and
  /// `confirmNewAccount: true` to create it.
  Future<void> signInWithGoogleBackend({
    String? existingIdToken,
    bool confirmNewAccount = false,
  }) async {
    if (!apiCatalog.isConfigured) {
      throw const LakbayApiException(
        'Google sign-in is not available right now. Please try again later.',
      );
    }
    final idToken =
        existingIdToken ?? await googleAuthService.requestGoogleIdToken();
    if (idToken == null || idToken.isEmpty) {
      throw const LakbayApiException('Google sign-in did not return a token.');
    }
    final LakbayAuthSession session;
    try {
      session = await apiCatalog.googleLogin(
        idToken: idToken,
        confirmNewAccount: confirmNewAccount,
      );
    } on GoogleAccountNotRegistered catch (e) {
      e.idToken = idToken;
      rethrow;
    }
    if (confirmNewAccount ||
        (!_hasCompletedPostAuthSetup &&
            selectedVibes.isEmpty &&
            !locationSharingEnabled)) {
      _needsPostAuthSetup = true;
    }
    _applyAuthSession(session);
    await syncTripsFromBackend();
  }

  void _clearUserSessionData() {
    _profile = const UserProfile();
    _manualOriginLat = null;
    _manualOriginLng = null;
    _manualOriginLabel = null;
    _savedTrips.clear();
    _bucketListTripIds.clear();
    _bucketListCities.clear();
    _memories.clear();
    _notifications.clear();
    _unreadNotificationCount = 0;
    _friends.clear();
    _incomingFriendRequests.clear();
    _outgoingFriendRequests.clear();
    _pendingAiSinceEpochMs = null;
    _hydratedAiRunIds.clear();
    _chatMessages.clear();
    _chatSessions
      ..clear()
      ..add(
        ChatSession(
          id: 'chat_new',
          title: 'New Trip',
          groupLabel: 'Today',
          isTrip: false,
          createdAt: DateTime.now(),
          messages: const [],
        ),
      );
    _activeChatId = 'chat_new';
  }

  void _applyAuthSession(LakbayAuthSession session) {
    final switchingAccount =
        _authSession == null || _authSession!.userId != session.userId;
    if (switchingAccount) {
      _clearUserSessionData();
    }
    _authSession = session;
    _isGuestBrowsing = false;
    final cleanFull = session.fullName.trim();
    final isPlaceholder = cleanFull.toLowerCase() == 'lakbay traveler';
    final parts = isPlaceholder
        ? const <String>[]
        : cleanFull
            .split(RegExp(r'\s+'))
            .where((s) => s.isNotEmpty)
            .toList();
    _profile = _profile.copyWith(
      firstName: parts.isNotEmpty ? parts.first : '',
      lastName: parts.length > 1 ? parts.sublist(1).join(' ') : '',
      email: session.email,
    );
    _scheduleSaveState();
    notifyListeners();
    if (apiCatalog.isConfigured && session.accessToken.isNotEmpty) {
      _syncPushNotifications();
    }
  }

  /// True while the traveler scrolls down through a chat: the bottom bar
  /// slides away so the answer has the room. Scrolling up shows it again.
  final ValueNotifier<bool> chatNavHidden = ValueNotifier(false);

  /// Set when the traveler taps a push; cleared once the screen has handled it.
  final ValueNotifier<PushOpenRequest?> pushOpenRequest = ValueNotifier(null);

  Future<void> _syncPushNotifications() async {
    if (!isSignedIn || !apiCatalog.isConfigured) return;
    pushService.listen(
      onToken: (tok) async {
        final session = _authSession;
        if (session == null) return;
        await apiCatalog.registerDevicePushToken(
          session.accessToken,
          deviceToken: tok,
          platform: pushService.resolvePlatform(),
        );
      },
      onForegroundMessage: (data) {
        if (isSignedIn) refreshNotifications();
        final req = PushOpenRequest.fromPushData(data);
        final isAiEvent = req?.eventType == 'ai_itinerary_ready' ||
            req?.eventType == 'ai_chat_ready';
        if (isAiEvent && isSignedIn) {
          unawaited(recoverCompletedAiRuns());
        }
        final title = (data['_title'] ?? data['title'] ?? '').toString().trim();
        final body = (data['_body'] ?? data['body'] ?? '').toString().trim();
        final shouldSurfaceLocal = !isAiEvent ||
            !_isAppInForeground ||
            _activeNavIndex != 2;
        if (shouldSurfaceLocal && title.isNotEmpty) {
          unawaited(
            pushService.showLocalNotification(
              id: req?.notificationId ?? req?.entityId,
              title: title,
              body: body.isEmpty ? 'Tap to open in Lakbay+' : body,
              data: data,
            ),
          );
        }
      },
      // Tapping a push routes cleanly via PushOpenRequest in MainNavigationShell,
      // while also updating activeNavIndex immediately for headless callers/tests.
      onOpenedMessage: (data) {
        final request = PushOpenRequest.fromPushData(data);
        if (request != null) {
          if (request.eventType == 'ai_itinerary_ready' ||
              request.eventType == 'ai_chat_ready') {
            setActiveNavIndex(2);
          } else if (request.eventType != 'friend_request' &&
              request.eventType != 'friend_request_accepted') {
            setActiveNavIndex(0);
          }
          pushOpenRequest.value = request;
        }
        if (isSignedIn) refreshNotifications();
      },
    );
    final tok = await pushService.fetchToken();
    final session = _authSession;
    if (tok != null && session != null && !_disposed) {
      await apiCatalog.registerDevicePushToken(
        session.accessToken,
        deviceToken: tok,
        platform: pushService.resolvePlatform(),
      );
    }
  }

  Future<String?>? _refreshTokenInFlight;

  Future<String?> _refreshAuthAccessToken() {
    return _refreshTokenInFlight ??= _performAuthTokenRefresh().whenComplete(
      () => _refreshTokenInFlight = null,
    );
  }

  Future<String?> _performAuthTokenRefresh() async {
    final refreshToken = _authSession?.refreshToken.trim() ?? '';
    if (_disposed || refreshToken.isEmpty || !apiCatalog.isConfigured) {
      return null;
    }
    try {
      final refreshed = await apiCatalog.refreshSession(refreshToken);
      if (_disposed || _authSession == null) return null;
      _authSession = refreshed;
      _scheduleSaveState();
      notifyListeners();
      return refreshed.accessToken;
    } catch (_) {
      return null;
    }
  }

  Future<void> signOutBackend() async {
    final accessToken = _authSession?.accessToken ?? '';
    final refreshToken = _authSession?.refreshToken ?? '';
    final lastPushTok = pushService.lastRegisteredToken;
    if (accessToken.isNotEmpty &&
        lastPushTok != null &&
        lastPushTok.isNotEmpty &&
        apiCatalog.isConfigured) {
      await apiCatalog.unregisterDevicePushToken(
        accessToken,
        deviceToken: lastPushTok,
      );
    }
    _invitations.clear();
    _authSession = null;
    _isGuestBrowsing = false;
    _clearUserSessionData();
    await googleAuthService.signOut();
    if (refreshToken.isNotEmpty) {
      try {
        await apiCatalog.logout(refreshToken);
      } catch (_) {
        // Local sign-out still completes if the network request fails.
      }
    }
    _scheduleSaveState();
    notifyListeners();
  }

  Future<void> syncTripsFromBackend() async {
    // Cheap, and keeps the profile's username current after signing in.
    await refreshUsername();
    if (!isSignedIn) return;
    final remoteRows = await apiCatalog.getMyTrips(_authSession!.accessToken);
    if (remoteRows.isEmpty) return;
    var updated = false;
    final phpRate = _currencyRates['PHP'] ?? 57.0;
    for (final row in remoteRows) {
      final tripId = (row['trip_id'] as num?)?.toInt();
      final title = (row['title'] ?? '').toString().trim();
      if (tripId == null || title.isEmpty) continue;
      final existingIdx = _savedTrips.indexWhere(
        (t) => t.backendTripId == tripId || t.id == 'cloud_$tripId',
      );
      final rowStatus = (row['status'] ?? 'planned').toString().trim();
      final rowStartDate = DateTime.tryParse((row['start_date'] ?? '').toString());
      final rowEndDate = DateTime.tryParse((row['end_date'] ?? '').toString());
      final rowCompletedAt = DateTime.tryParse(
        (row['completed_at'] ?? '').toString(),
      );
      if (existingIdx >= 0) {
        final existingTrip = _savedTrips[existingIdx];
        if (existingTrip.backendStatus != rowStatus ||
            existingTrip.startDate != rowStartDate ||
            existingTrip.endDate != rowEndDate ||
            existingTrip.completedAt != rowCompletedAt) {
          _savedTrips[existingIdx] = existingTrip.copyWith(
            backendStatus: rowStatus,
            startDate: rowStartDate,
            endDate: rowEndDate,
            completedAt: rowCompletedAt,
            clearCompletedAt: rowCompletedAt == null && rowStatus != 'completed',
          );
          updated = true;
        }
        continue;
      }
      final estCostPhp =
          double.tryParse((row['estimated_total_cost'] ?? '0').toString()) ?? 0;
      final destIds = (row['destination_ids'] as List<dynamic>? ?? const [])
          .whereType<num>()
          .map((n) => n.toInt())
          .toList();
      // A save whose answer never arrived (a timeout) is on the server but was never
      // linked here. Link that local trip instead of adding a second copy of it.
      if (destIds.isNotEmpty) {
        final wanted = destIds.toSet();
        final unlinkedIdx = _savedTrips.indexWhere((t) {
          if (t.backendTripId != null || t.title.trim() != title) return false;
          final ids = t.effectiveBackendDestinationIds.toSet();
          return ids.length == wanted.length && ids.containsAll(wanted);
        });
        if (unlinkedIdx >= 0) {
          _savedTrips[unlinkedIdx] =
              _savedTrips[unlinkedIdx].copyWith(backendTripId: tripId);
          updated = true;
          continue;
        }
      }
      ExploreTrip? matchedCatalog;
      if (destIds.isNotEmpty) {
        final primaryId = destIds.first;
        for (final exp in _allTrips) {
          if (exp.apiDestinationId == primaryId) {
            matchedCatalog = exp;
            break;
          }
        }
      }
      final detail = await apiCatalog.getTripDetail(
        _authSession!.accessToken,
        tripId,
      );
      final parsedDays = detail != null
          ? _parseCloudItineraryDays(detail['itinerary_days'], phpRate)
          : <ItineraryDay>[];
      final parsedChecklist = detail != null && detail['checklist'] is List
          ? (detail['checklist'] as List<dynamic>)
              .whereType<Map<String, dynamic>>()
              .map(TripChecklistItem.fromJson)
              .toList()
          : const <TripChecklistItem>[];
      final base = generateCustomTrip(
        id: 'cloud_$tripId',
        title: title,
        destination: row['description']?.toString() ?? title,
        daysCount: parsedDays.isNotEmpty ? parsedDays.length : 3,
        vibe: 'Cloud Synced Trip',
        heroAsset: matchedCatalog?.localAssetPath,
        centerLat: matchedCatalog?.lat,
        centerLng: matchedCatalog?.lng,
      );
      _savedTrips.add(
        ItineraryTrip(
          id: base.id,
          title: base.title,
          destination: row['description']?.toString() ?? base.destination,
          daysCount: parsedDays.isNotEmpty ? parsedDays.length : base.daysCount,
          adults: (row['traveler_count'] as num?)?.toInt(),
          centerLat: base.centerLat,
          centerLng: base.centerLng,
          heroAsset: base.heroAsset,
          remoteImageUrl: matchedCatalog?.hasRemoteThumbnail == true
              ? matchedCatalog!.thumbnailUrl
              : null,
          vibeTag: base.vibeTag,
          overviewText: row['notes']?.toString() ??
              matchedCatalog?.description ??
              'Synced from your Lakbay+ cloud account (est. ₱${estCostPhp.toStringAsFixed(0)}, ~${(estCostPhp / phpRate).round()} USD).',
          bestMonths: matchedCatalog?.bestTimeToVisit ?? base.bestMonths,
          avgTemp: base.avgTemp,
          expertName: base.expertName,
          expertTip: matchedCatalog?.travelNotes ?? base.expertTip,
          days: parsedDays.isNotEmpty ? parsedDays : base.days,
          flights: const [],
          hotels: base.hotels,
          backendTripId: tripId,
          backendDestinationId: destIds.isNotEmpty ? destIds.first : null,
          backendDestinationIds: destIds,
          whatToBring: matchedCatalog?.whatToBring,
          entranceFee: matchedCatalog?.entranceFee,
          operatingHours: matchedCatalog?.operatingHours,
          isLocalOnly: true,
          backendEstimatedCostPhp: estCostPhp > 0 ? estCostPhp : null,
          backendBudgetPhp:
              double.tryParse((row['total_budget'] ?? '0').toString()),
          backendStatus: rowStatus,
          startDate: rowStartDate,
          endDate: rowEndDate,
          completedAt: rowCompletedAt,
          checklist: parsedChecklist,
        ),
      );
      updated = true;
    }
    if (updated) {
      _scheduleSaveState();
      notifyListeners();
    }
    await refreshNotifications();
    await refreshMemoriesForSavedTrips();
  }

  /// Sets the day the trip starts (so a forecast can be shown) and reloads the
  /// live details for it.
  Future<ItineraryTrip> setTripStartDate(
    ItineraryTrip trip,
    DateTime date,
  ) async {
    final cleanStart = DateTime(date.year, date.month, date.day);
    final cleanEnd = DateTime(
      cleanStart.year,
      cleanStart.month,
      cleanStart.day + (trip.daysCount - 1).clamp(0, 30),
    );
    final dated = trip.copyWith(startDate: cleanStart, endDate: cleanEnd);
    final savedIdx = _savedTrips.indexWhere((t) => t.id == trip.id);
    if (savedIdx >= 0) {
      _savedTrips[savedIdx] = dated;
      _scheduleSaveState();
      notifyListeners();
    }
    if (isSignedIn && dated.backendTripId != null && apiCatalog.isConfigured) {
      unawaited(
        apiCatalog.updateTrip(
          _authSession!.accessToken,
          dated.backendTripId!,
          startDate: cleanStart,
          endDate: cleanEnd,
        ),
      );
    }
    return loadLiveDetailsForTrip(dated);
  }

  /// Fetches live accommodations, transport rates, and live weather for a trip's
  /// backend destination(s).
  Future<ItineraryTrip> loadLiveDetailsForTrip(ItineraryTrip trip) async {
    if (!apiCatalog.isConfigured) return trip;
    final destIds = trip.effectiveBackendDestinationIds;
    final destId = destIds.isNotEmpty ? destIds.first : null;
    final targetDestIds = destIds.take(5).toList();
    final phpRate = _currencyRates['PHP'] ?? 57.0;

    final ratesFuture = targetDestIds.isNotEmpty
        ? Future.wait([
            for (final id in targetDestIds)
              apiCatalog.fetchDestinationMarketRates(
                id,
                city: trip.destination,
                lat: trip.centerLat,
                lng: trip.centerLng,
                phpPerUsd: phpRate,
              ),
          ])
        : Future.value(
            const <({List<HotelOffer> hotels, List<AdminTransportRate> transports})>[],
          );
    final weatherFuture = apiCatalog.getCurrentWeather(
      _authSession?.accessToken,
      lat: trip.centerLat,
      lng: trip.centerLng,
    );
    final forecastFuture = apiCatalog.getWeatherForecast(
      _authSession?.accessToken,
      lat: trip.centerLat,
      lng: trip.centerLng,
      days: 16,
    );
    final commutesFuture = targetDestIds.isNotEmpty
        ? Future.wait([
            for (final id in targetDestIds)
              apiCatalog.fetchCommuteRoutes(id),
          ])
        : Future.value(const <List<CommuteRoute>?>[]);

    final markets = await ratesFuture;
    final weather = await weatherFuture;
    final forecast = await forecastFuture;
    final commutes = await commutesFuture;

    // Partition per-destination rates cleanly instead of overwriting destIds.first.
    for (var i = 0; i < targetDestIds.length && i < markets.length; i++) {
      final targetId = targetDestIds[i];
      if (markets[i].hotels.isNotEmpty) {
        _hotelRatesByDestId[targetId] = markets[i].hotels;
      }
      if (markets[i].transports.isNotEmpty) {
        _transportRatesByDestId[targetId] = markets[i].transports;
      }
      if (i < commutes.length && commutes[i] != null) {
        _commuteRoutesByDestId[targetId] = commutes[i]!;
      }
    }

    // The stays and transport rates of every place, without repeats.
    final market = (
      hotels: {
        for (final m in markets)
          for (final h in m.hotels) h.id: h,
      }.values.toList(),
      transports: [for (final m in markets) ...m.transports],
    );

    final mergedHotels = market.hotels.isNotEmpty ? market.hotels : trip.hotels;

    // A day gets weather only when the trip has a start date and the forecast
    // covers that exact calendar date; otherwise it shows none rather than a guess.
    final updatedDays = trip.days.map((d) {
      final start = trip.startDate;
      if (start == null) return d.copyWith(clearWeather: true);
      final date = DateTime(
        start.year,
        start.month,
        start.day + (d.dayNumber - 1),
      );
      final match = forecast.where((f) => f.date == date).firstOrNull;
      if (match == null) return d.copyWith(clearWeather: true);
      return d.copyWith(tempCelsius: match.tempC, wmoWeatherCode: match.wmoCode);
    }).toList();

    ExploreTrip? matchedCatalog;
    if (destId != null) {
      for (final exp in _allTrips) {
        if (exp.apiDestinationId == destId) {
          matchedCatalog = exp;
          break;
        }
      }
    }

    final advisories = <String>[];
    if (isSignedIn && destIds.isNotEmpty) {
      final fb = await apiCatalog.evaluatePlanningFeedback(
        _authSession!.accessToken,
        state: {
          'destination_ids': destIds.take(10).toList(),
          'day_count': trip.daysCount.clamp(1, 30),
          'traveler_count': (trip.travelerCount ?? 1).clamp(1, 100),
          if (trip.backendBudgetPhp != null && trip.backendBudgetPhp! > 0)
            'total_budget': trip.backendBudgetPhp!.toStringAsFixed(2),
          if (market.hotels.isNotEmpty &&
              market.hotels.first.apiAccommodationId != null)
            'selected_accommodation_ids': [
              market.hotels.first.apiAccommodationId!,
            ],
        },
        travelingWithChildren: trip.children > 0,
      );
      if (fb != null) {
        advisories.addAll(
          fb.findings
              .map((f) => f.message.trim())
              .where((m) => m.isNotEmpty),
        );
      }
    }

    final firstDayForecast = updatedDays
        .where((d) => d.tempCelsius != null)
        .firstOrNull;
    final resolvedTempC =
        weather?.tempC.toDouble() ?? firstDayForecast?.tempCelsius?.toDouble();
    final avgTempLabel = weather != null
        ? '${formatTemperature(weather.tempC, temperatureUnit)}${weather.condition.isEmpty ? '' : ' • ${weather.condition}'}'
        : (firstDayForecast != null
            ? formatTemperature(firstDayForecast.tempCelsius, temperatureUnit)
            : null);

    final enriched = trip.copyWith(
      hotels: mergedHotels,
      avgTemp: avgTempLabel,
      avgTempC: resolvedTempC,
      weatherCondition: weather?.condition,
      wmoWeatherCode: weather?.wmoCode ?? firstDayForecast?.wmoWeatherCode,
      days: updatedDays,
      whatToBring: trip.whatToBring ?? matchedCatalog?.whatToBring,
      advisories: advisories.isNotEmpty ? advisories : trip.advisories,
    );

    final savedIdx = _savedTrips.indexWhere((t) => t.id == trip.id);
    if (savedIdx >= 0) {
      _savedTrips[savedIdx] = enriched;
      _scheduleSaveState();
      notifyListeners();
    }
    return enriched;
  }

  String? _lastRouteErrorCode;
  String? get lastRouteErrorCode => _lastRouteErrorCode;
  String? _lastRouteErrorReason;
  String? get lastRouteErrorReason => _lastRouteErrorReason;

  List<int> orderedBackendDestinationIdsForTrip(
    ItineraryTrip trip, {
    int? dayNumber,
    Set<int>? excludeIds,
  }) {
    final collected = <int>[];
    for (final day in trip.days) {
      if (day.isContinuationDay) continue;
      if (dayNumber != null && day.dayNumber != dayNumber) continue;
      final dayStopIds = <int>[
        for (final stop in day.stops)
          if (stop.category != 'stay' && stop.destinationId != null)
            stop.destinationId!,
      ];
      if (dayStopIds.isNotEmpty) {
        collected.addAll(dayStopIds);
      } else if (day.apiDestinationId != null) {
        collected.add(day.apiDestinationId!);
      }
    }
    var rawIds = collected;
    if (rawIds.isEmpty && dayNumber == null) {
      rawIds = trip.effectiveBackendDestinationIds;
    }
    if (excludeIds != null && excludeIds.isNotEmpty) {
      rawIds = [
        for (final id in rawIds)
          if (!excludeIds.contains(id)) id,
      ];
    }
    return LakbayApiCatalogService.dedupConsecutiveIds(rawIds);
  }

  /// [destinationIds] overrides the trip's stops, e.g. only the stops not yet
  /// reached when rerouting from the traveler's live position.
  Future<RoadRouteResult?> fetchRoadRouteForTrip(
    ItineraryTrip trip, {
    bool optimize = false,
    String? travelMode,
    List<int>? destinationIds,
    bool? useLiveTraffic,
    bool forceRefreshIds = false,
    bool dayOnlyFallback = false,
    int? selectedDayNumber,
  }) async {
    _lastRouteErrorCode = null;
    _lastRouteErrorReason = null;

    if (!apiCatalog.isConfigured) {
      _lastRouteErrorCode = 'not_configured';
      _lastRouteErrorReason = 'Routing API is not configured.';
      return null;
    }

    var workingTrip = trip;
    var didRefreshCatalog = false;
    final excludeIds = <int>{};

    if (forceRefreshIds) {
      await refreshFromApi();
      didRefreshCatalog = true;
      workingTrip = _remapStaleDestinationIdsIfNeeded(workingTrip, excludeIds);
    }

    var destIds = LakbayApiCatalogService.dedupConsecutiveIds(
      destinationIds ?? orderedBackendDestinationIdsForTrip(workingTrip, excludeIds: excludeIds),
    );
    if (destIds.isEmpty) {
      return null;
    }

    final mode = travelMode ?? preferredTravelMode;
    final effectiveTraffic =
        useLiveTraffic ?? (_showLiveTraffic && canToggleLiveTraffic && mode == 'driving');
    final origin = _routeOriginFromUserLocation();
    final coordCount =
        destIds.length + (origin != null ? 1 : 0) + (workingTrip.roundtrip && origin != null ? 1 : 0);

    // Proactively chunk only very long itineraries above single-request capacity;
    // server supports up to 50 destinations per call and chunks provider calls internally.
    if (!optimize && (destIds.length > 35 || coordCount > 45)) {
      final chunked = await _fetchChunkedRoadRoute(
        workingTrip,
        destIds: destIds,
        travelMode: mode,
        origin: origin,
        useLiveTraffic: effectiveTraffic,
      );
      if (chunked != null) return chunked;
    } else {
      final first = await _fetchRoadRouteWithDiagnostics(
        workingTrip,
        optimize: optimize,
        travelMode: mode,
        destinationIds: destIds,
        useLiveTraffic: effectiveTraffic,
      );
      if (first.isSuccess) return first.route;

      final errCode = first.errorCode;
      if (errCode == 'offline') {
        _lastRouteErrorCode = 'offline';
        _lastRouteErrorReason = first.errorMessage ?? 'You appear to be offline.';
        return null;
      }

      if ((errCode == 'route_destination_limit_exceeded' || errCode == 'timeout') &&
          destIds.length > 2) {
        final chunked = await _fetchChunkedRoadRoute(
          workingTrip,
          destIds: destIds,
          travelMode: mode,
          origin: origin,
          useLiveTraffic: effectiveTraffic,
        );
        if (chunked != null) return chunked;
      } else if (errCode == 'destination_not_found') {
        if (!didRefreshCatalog) {
          await refreshFromApi();
          didRefreshCatalog = true;
        }
        excludeIds.addAll(first.missingDestinationIds);
        workingTrip = _remapStaleDestinationIdsIfNeeded(workingTrip, excludeIds);
        destIds = LakbayApiCatalogService.dedupConsecutiveIds([
          for (final id in destIds)
            if (!excludeIds.contains(id)) id,
        ]);
        if (destIds.length >= 2 || (origin != null && destIds.isNotEmpty)) {
          if (!optimize && (destIds.length > 10 || destIds.length + (origin != null ? 1 : 0) > 22)) {
            final chunked = await _fetchChunkedRoadRoute(
              workingTrip,
              destIds: destIds,
              travelMode: mode,
              origin: origin,
              useLiveTraffic: effectiveTraffic,
            );
            if (chunked != null) return chunked;
          } else {
            final retried = await _fetchRoadRouteWithDiagnostics(
              workingTrip,
              optimize: optimize,
              travelMode: mode,
              destinationIds: destIds,
              useLiveTraffic: effectiveTraffic,
            );
            if (retried.isSuccess) return retried.route;
            _lastRouteErrorCode = retried.errorCode;
            _lastRouteErrorReason = retried.errorMessage;
          }
        }
      } else {
        // One warm-up retry for transient cold-start / server failures.
        final second = await _fetchRoadRouteWithDiagnostics(
          workingTrip,
          optimize: optimize,
          travelMode: mode,
          destinationIds: destIds,
          useLiveTraffic: effectiveTraffic,
        );
        if (second.isSuccess) return second.route;
        _lastRouteErrorCode = second.errorCode;
        _lastRouteErrorReason = second.errorMessage;
      }
    }

    if (dayOnlyFallback && selectedDayNumber != null) {
      final dayIds = orderedBackendDestinationIdsForTrip(
        workingTrip,
        dayNumber: selectedDayNumber,
        excludeIds: excludeIds,
      );
      final canRouteDay = dayIds.length >= 2 || (origin != null && dayIds.isNotEmpty);
      if (canRouteDay && dayIds.length < destIds.length) {
        final dayAttempt = await _fetchRoadRouteWithDiagnostics(
          workingTrip,
          optimize: false,
          travelMode: mode,
          destinationIds: dayIds,
          useLiveTraffic: effectiveTraffic,
        );
        if (dayAttempt.isSuccess && dayAttempt.route != null) {
          final warning =
              'Showing Day $selectedDayNumber route only — full multi-day route could not be loaded.';
          return dayAttempt.route!.copyWith(
            warnings: [warning, ...dayAttempt.route!.warnings],
          );
        }
      }
    }

    _lastRouteErrorCode ??= 'unavailable';
    _lastRouteErrorReason ??= 'Road directions unavailable.';
    return null;
  }

  ItineraryTrip _remapStaleDestinationIdsIfNeeded(
    ItineraryTrip trip,
    Set<int> excludeIds,
  ) {
    final hasApiCatalog = _allTrips.any((t) => t.isApiBacked);
    if (!hasApiCatalog) return trip;

    final activeByName = <String, int>{};
    for (final exp in _allTrips) {
      if (exp.isApiBacked && exp.apiDestinationId != null) {
        activeByName[exp.title.trim().toLowerCase()] = exp.apiDestinationId!;
      }
    }

    var changed = false;
    final updatedDays = <ItineraryDay>[];
    for (final day in trip.days) {
      final updatedStops = <ItineraryStop>[];
      for (final stop in day.stops) {
        final dId = stop.destinationId;
        if (dId != null && _tripsById['api_$dId'] == null) {
          final remapped = activeByName[stop.title.trim().toLowerCase()];
          if (remapped != null && _tripsById['api_$remapped'] != null) {
            updatedStops.add(stop.copyWith(destinationId: remapped));
            changed = true;
            continue;
          }
          excludeIds.add(dId);
        }
        updatedStops.add(stop);
      }
      var dayApiId = day.apiDestinationId;
      if (dayApiId != null && _tripsById['api_$dayApiId'] == null) {
        final remappedDay = updatedStops
            .map((s) => s.destinationId)
            .whereType<int>()
            .firstOrNull;
        if (remappedDay != null) {
          dayApiId = remappedDay;
          changed = true;
        } else {
          excludeIds.add(dayApiId);
        }
      }
      updatedDays.add(day.copyWith(apiDestinationId: dayApiId, stops: updatedStops));
    }
    return changed ? trip.copyWith(days: updatedDays) : trip;
  }

  Future<RouteFetchAttempt> _fetchRoadRouteWithDiagnostics(
    ItineraryTrip trip, {
    required bool optimize,
    required String travelMode,
    required List<int> destinationIds,
    required bool useLiveTraffic,
  }) async {
    final destIds = LakbayApiCatalogService.dedupConsecutiveIds(destinationIds);
    if (destIds.isEmpty || !apiCatalog.isConfigured) {
      return const RouteFetchAttempt(errorCode: 'not_configured');
    }
    final origin = _routeOriginFromUserLocation();
    RouteFetchAttempt? authedAttempt;
    if (isSignedIn) {
      authedAttempt = optimize && destIds.length >= 2
          ? await apiCatalog.optimizeRouteWithDiagnostics(
              _authSession!.accessToken,
              destinationIds: destIds,
              travelMode: travelMode,
              origin: origin,
              useLiveTraffic: useLiveTraffic,
            )
          : await apiCatalog.previewRouteWithDiagnostics(
              _authSession!.accessToken,
              destinationIds: destIds,
              travelMode: travelMode,
              origin: origin,
              useLiveTraffic: useLiveTraffic,
            );
      if (authedAttempt.isSuccess) return authedAttempt;
      if (authedAttempt.errorCode == 'offline' ||
          authedAttempt.errorCode == 'route_destination_limit_exceeded' ||
          authedAttempt.errorCode == 'destination_not_found') {
        return authedAttempt;
      }
    }
    final guestRes = await apiCatalog.planRouteWithDiagnostics(
      null,
      destinationIds: destIds,
      days: trip.daysCount.clamp(1, 14),
      pace: trip.pace,
      travelMode: travelMode,
      origin: origin,
      returnToOrigin: trip.roundtrip && origin != null,
      preserveFirstDestination: !optimize,
      useLiveTraffic: useLiveTraffic,
    );
    if (guestRes.plan != null) {
      return RouteFetchAttempt(
        route: RoadRouteResult.fromBackendRoute(guestRes.plan!.route),
      );
    }
    return guestRes.attempt.errorCode != null
        ? guestRes.attempt
        : (authedAttempt ?? const RouteFetchAttempt(errorCode: 'request_failed'));
  }

  Future<RoadRouteResult?> _fetchChunkedRoadRoute(
    ItineraryTrip trip, {
    required List<int> destIds,
    required String travelMode,
    required GeoPoint? origin,
    required bool useLiveTraffic,
  }) async {
    const maxStopsPerChunk = 8;
    final cleanIds = LakbayApiCatalogService.dedupConsecutiveIds(destIds);
    if (cleanIds.isEmpty) return null;

    if (cleanIds.length == 1) {
      if (origin == null) return null;
      final single = await _fetchChunkAttempt(
        trip,
        chunkIds: cleanIds,
        travelMode: travelMode,
        origin: origin,
        useLiveTraffic: useLiveTraffic,
      );
      return single.route;
    }

    final windows = <List<int>>[];
    const step = maxStopsPerChunk - 1;
    for (var i = 0; i < cleanIds.length - 1; i += step) {
      final end = (i + maxStopsPerChunk).clamp(0, cleanIds.length);
      windows.add(cleanIds.sublist(i, end));
    }

    final coordById = _stopCoordsByIdForTrip(trip);
    final chunkResults = <RoadRouteResult>[];

    for (var wIdx = 0; wIdx < windows.length; wIdx++) {
      final window = windows[wIdx];
      final chunkOrigin = wIdx == 0 ? origin : null;
      final attempt = await _fetchChunkAttempt(
        trip,
        chunkIds: window,
        travelMode: travelMode,
        origin: chunkOrigin,
        useLiveTraffic: useLiveTraffic,
      );
      if (attempt.isSuccess && attempt.route != null) {
        chunkResults.add(attempt.route!);
        continue;
      }
      if (attempt.errorCode == 'offline') {
        _lastRouteErrorCode = 'offline';
        _lastRouteErrorReason = attempt.errorMessage ?? 'You appear to be offline.';
        return null;
      }
      if (attempt.errorCode == 'destination_not_found' &&
          attempt.missingDestinationIds.isNotEmpty) {
        final missingSet = attempt.missingDestinationIds.toSet();
        final filtered = [
          for (final id in cleanIds)
            if (!missingSet.contains(id)) id,
        ];
        if (filtered.length >= 2 && filtered.length < cleanIds.length) {
          return _fetchChunkedRoadRoute(
            trip,
            destIds: filtered,
            travelMode: travelMode,
            origin: origin,
            useLiveTraffic: useLiveTraffic,
          );
        }
      }

      // Isolate failure down to pairwise legs inside this chunk.
      if (window.length > 2) {
        for (var k = 0; k < window.length - 1; k++) {
          final pair = [window[k], window[k + 1]];
          final pairOrigin = (wIdx == 0 && k == 0) ? origin : null;
          final pairAttempt = await _fetchChunkAttempt(
            trip,
            chunkIds: pair,
            travelMode: travelMode,
            origin: pairOrigin,
            useLiveTraffic: useLiveTraffic,
          );
          if (pairAttempt.isSuccess && pairAttempt.route != null) {
            chunkResults.add(pairAttempt.route!);
          } else {
            if (pairAttempt.errorCode == 'offline') {
              _lastRouteErrorCode = 'offline';
              _lastRouteErrorReason =
                  pairAttempt.errorMessage ?? 'You appear to be offline.';
              return null;
            }
            final synthetic = _syntheticUnroutedLeg(
              pair.first,
              pair.last,
              coordById: coordById,
              reason: pairAttempt.errorCode ?? 'unrouted_leg',
            );
            if (synthetic != null) {
              chunkResults.add(synthetic);
            }
          }
        }
      } else {
        final synthetic = _syntheticUnroutedLeg(
          window.first,
          window.last,
          coordById: coordById,
          reason: attempt.errorCode ?? 'unrouted_leg',
        );
        if (synthetic != null) {
          chunkResults.add(synthetic);
        }
      }
    }

    if (chunkResults.isEmpty) return null;
    final hasAnyRealRoad = chunkResults.any(
      (r) => !r.isEstimated || r.detailSegments.any((s) => !s.estimated),
    );
    if (!hasAnyRealRoad) {
      _lastRouteErrorCode ??= 'unavailable';
      _lastRouteErrorReason ??= 'Road directions unavailable.';
      return null;
    }
    return _mergeRoadRouteResults(chunkResults);
  }

  Future<RouteFetchAttempt> _fetchChunkAttempt(
    ItineraryTrip trip, {
    required List<int> chunkIds,
    required String travelMode,
    required GeoPoint? origin,
    required bool useLiveTraffic,
  }) async {
    if (isSignedIn) {
      final res = await apiCatalog.previewRouteWithDiagnostics(
        _authSession!.accessToken,
        destinationIds: chunkIds,
        travelMode: travelMode,
        origin: origin,
        useLiveTraffic: useLiveTraffic,
      );
      if (res.isSuccess ||
          res.errorCode == 'offline' ||
          res.errorCode == 'destination_not_found') {
        return res;
      }
    }
    final guestRes = await apiCatalog.planRouteWithDiagnostics(
      null,
      destinationIds: chunkIds,
      days: trip.daysCount.clamp(1, 14),
      pace: trip.pace,
      travelMode: travelMode,
      origin: origin,
      returnToOrigin: false,
      preserveFirstDestination: true,
      useLiveTraffic: useLiveTraffic,
    );
    if (guestRes.plan != null) {
      return RouteFetchAttempt(
        route: RoadRouteResult.fromBackendRoute(guestRes.plan!.route),
      );
    }
    return guestRes.attempt;
  }

  Map<int, ({GeoPoint point, String name})> _stopCoordsByIdForTrip(
    ItineraryTrip trip,
  ) {
    final map = <int, ({GeoPoint point, String name})>{};
    for (final day in trip.days) {
      for (final stop in day.stops) {
        if (stop.destinationId != null) {
          map[stop.destinationId!] = (
            point: GeoPoint(lat: stop.lat, lng: stop.lng, label: stop.title),
            name: stop.title,
          );
        }
      }
      if (day.apiDestinationId != null && !map.containsKey(day.apiDestinationId!)) {
        map[day.apiDestinationId!] = (
          point: GeoPoint(lat: day.lat, lng: day.lng, label: day.cityTitle),
          name: day.cityTitle,
        );
      }
    }
    for (final exp in _allTrips) {
      if (exp.apiDestinationId != null && !map.containsKey(exp.apiDestinationId!)) {
        map[exp.apiDestinationId!] = (
          point: GeoPoint(lat: exp.lat, lng: exp.lng, label: exp.title),
          name: exp.title,
        );
      }
    }
    return map;
  }

  RoadRouteResult? _syntheticUnroutedLeg(
    int fromId,
    int toId, {
    required Map<int, ({GeoPoint point, String name})> coordById,
    required String reason,
  }) {
    final from = coordById[fromId];
    final to = coordById[toId];
    if (from == null || to == null) return null;
    final km = MapboxService.haversineKm(
      from.point.lat,
      from.point.lng,
      to.point.lat,
      to.point.lng,
    );
    final mins = (km / 35.0 * 60.0).round().clamp(1, 600);
    final warning =
        'Road directions unavailable between ${from.name} and ${to.name}; straight-line estimate shown.';
    final seg = RoadRouteSegment(
      estimated: true,
      mode: 'unrouted',
      warning: warning,
      reason: reason,
      points: [from.point, to.point],
      fromName: from.name,
      toName: to.name,
    );
    return RoadRouteResult(
      routeProvider: 'haversine',
      isEstimated: true,
      totalDistanceKm: km,
      totalDurationMinutes: mins,
      geometryPoints: const [],
      warnings: [warning],
      orderedDestinationIds: [fromId, toId],
      segments: [seg.toGeometry()!],
      detailSegments: [seg],
      traffic: const RouteTrafficInfo(status: 'disabled'),
    );
  }

  RoadRouteResult _mergeRoadRouteResults(List<RoadRouteResult> chunks) {
    if (chunks.length == 1) return chunks.first;

    var totalDistance = 0.0;
    var totalMinutes = 0;
    final mergedGeometry = <GeoPoint>[];
    final mergedSegments = <RouteSegmentGeometry>[];
    final mergedDetailSegments = <RoadRouteSegment>[];
    final mergedSeaCrossings = <SeaCrossingInfo>[];
    final seenCrossings = <String>{};
    final mergedIds = <int>[];
    final mergedWarnings = <String>[];
    final mergedCongestion = <String>[];
    final skippedIds = <int>{};
    var delaySum = 0;
    var hasDelay = false;

    for (final chunk in chunks) {
      totalDistance += chunk.totalDistanceKm;
      totalMinutes += chunk.totalDurationMinutes;
      for (final pt in chunk.geometryPoints) {
        if (mergedGeometry.isEmpty ||
            (mergedGeometry.last.lat - pt.lat).abs() > 1e-6 ||
            (mergedGeometry.last.lng - pt.lng).abs() > 1e-6) {
          mergedGeometry.add(pt);
        }
      }
      if (chunk.detailSegments.isNotEmpty) {
        mergedDetailSegments.addAll(chunk.detailSegments);
      } else if (chunk.geometryPoints.length >= 2) {
        final fallbackSeg = RoadRouteSegment(
          estimated: chunk.isEstimated,
          mode: chunk.isEstimated ? 'unrouted' : 'road',
          points: chunk.geometryPoints,
        );
        mergedDetailSegments.add(fallbackSeg);
      }
      if (chunk.segments.isNotEmpty) {
        mergedSegments.addAll(chunk.segments);
      } else if (chunk.geometryPoints.length >= 2) {
        mergedSegments.add(
          RouteSegmentGeometry(
            mode: TransportMode.car,
            points: chunk.geometryPoints,
            fromName: '',
            toName: '',
            isEstimated: chunk.isEstimated,
          ),
        );
      }
      for (final crossing in chunk.seaCrossings) {
        final key = '${crossing.boardPort}->${crossing.landPort}';
        if (seenCrossings.add(key)) {
          mergedSeaCrossings.add(crossing);
        }
      }
      mergedIds.addAll(chunk.orderedDestinationIds);
      for (final w in chunk.warnings) {
        if (!mergedWarnings.contains(w)) mergedWarnings.add(w);
      }
      mergedCongestion.addAll(chunk.traffic.congestionSegments);
      if (chunk.traffic.delaySeconds != null) {
        delaySum += chunk.traffic.delaySeconds!;
        hasDelay = true;
      }
      skippedIds.addAll(chunk.skippedDestinationIds);
    }

    final statuses = chunks.map((c) => c.traffic.status).toSet();
    final String trafficStatus;
    if (statuses.every((s) => s == 'live')) {
      trafficStatus = 'live';
    } else if (statuses.contains('live')) {
      trafficStatus = 'limited_coverage';
    } else if (statuses.every((s) => s == 'disabled')) {
      trafficStatus = 'disabled';
    } else if (statuses.contains('limited_coverage')) {
      trafficStatus = 'limited_coverage';
    } else {
      trafficStatus = 'unavailable_no_provider';
    }

    final provider = chunks
        .map((c) => c.routeProvider)
        .firstWhere((p) => p != 'haversine' && p != 'none', orElse: () => chunks.first.routeProvider);
    final anyEstimated = chunks.any((c) => c.isEstimated);

    return RoadRouteResult(
      routeProvider: provider,
      isEstimated: anyEstimated,
      totalDistanceKm: totalDistance,
      totalDurationMinutes: totalMinutes,
      geometryPoints: anyEstimated ? const [] : mergedGeometry,
      warnings: mergedWarnings,
      orderedDestinationIds: LakbayApiCatalogService.dedupConsecutiveIds(mergedIds),
      segments: mergedSegments,
      detailSegments: mergedDetailSegments,
      seaCrossings: mergedSeaCrossings,
      skippedDestinationIds: skippedIds.toList(),
      traffic: RouteTrafficInfo(
        status: trafficStatus,
        provider: chunks
            .map((c) => c.traffic.provider)
            .whereType<String>()
            .firstOrNull,
        delaySeconds: hasDelay ? delaySum : null,
        congestionSegments: mergedCongestion,
      ),
    );
  }

  /// Where the traveler is starting from (GPS or the place they chose), or null.
  GeoPoint? get routeOrigin => _routeOriginFromUserLocation();

  /// The traveler's GPS or manually chosen starting location. Coordinates
  /// outside Region XI are allowed; route UI notes that road routes are
  /// planned inside Region XI.
  GeoPoint? _routeOriginFromUserLocation() {
    final lat = originLat;
    final lng = originLng;
    if (lat == null || lng == null) return null;
    return GeoPoint(
      lat: lat,
      lng: lng,
      label: resolvedOriginLabel ?? 'Starting Point',
    );
  }

  // ── Notifications ──────────────────────────────────────────────────────────

  Future<void> refreshNotifications() async {
    if (!isSignedIn || !apiCatalog.isConfigured) return;
    final token = _authSession!.accessToken;
    final invitationsFuture = apiCatalog.listTripInvitations(token);
    final items = await apiCatalog.fetchNotifications(token);
    final unread = await apiCatalog.getUnreadNotificationCount(token);
    final invitations = await invitationsFuture;
    _notifications
      ..clear()
      ..addAll(items);
    _unreadNotificationCount = unread;
    _invitations
      ..clear()
      ..addAll(invitations);
    notifyListeners();
    if (items.any(
      (n) =>
          n.eventType == 'friend_request' ||
          n.eventType == 'friend_request_accepted',
    )) {
      unawaited(refreshFriends());
    }
  }

  /// Trips the traveler was invited to and has not answered yet.
  final List<TripInvitationItem> _invitations = [];
  List<TripInvitationItem> get invitations => List.unmodifiable(_invitations);

  bool hasPendingInvitation(int? tripId) =>
      tripId != null && _invitations.any((i) => i.tripId == tripId);

  /// Accepts or declines an invitation. Accepting brings the trip into the
  /// traveler's trips. Returns true when the server confirmed the answer.
  Future<bool> answerInvitation(int tripId, {required bool accept}) async {
    if (!isSignedIn || !apiCatalog.isConfigured) return false;
    final ok = await apiCatalog.answerTripInvitation(
      _authSession!.accessToken,
      tripId,
      accept: accept,
    );
    if (!ok) return false;
    _invitations.removeWhere((i) => i.tripId == tripId);
    notifyListeners();
    if (accept) await syncTripsFromBackend();
    await refreshNotifications();
    return true;
  }

  Timer? _notificationTimer;

  /// Checks for new notifications and invitations every minute while the app
  /// is open, so an invitation shows up without restarting the app.
  void startNotificationPolling({
    Duration interval = const Duration(seconds: 60),
  }) {
    _notificationTimer?.cancel();
    _notificationTimer = Timer.periodic(interval, (_) {
      if (isSignedIn) refreshNotifications();
    });
  }

  void stopNotificationPolling() {
    _notificationTimer?.cancel();
    _notificationTimer = null;
  }

  Future<void> markNotificationRead(int notificationId) async {
    if (!isSignedIn || !apiCatalog.isConfigured) return;
    final ok = await apiCatalog.markNotificationRead(
      _authSession!.accessToken,
      notificationId,
    );
    if (!ok) return;
    for (int i = 0; i < _notifications.length; i++) {
      if (_notifications[i].notificationId == notificationId &&
          !_notifications[i].isRead) {
        _notifications[i] = _notifications[i].copyWith(isRead: true);
        if (_unreadNotificationCount > 0) _unreadNotificationCount--;
        break;
      }
    }
    notifyListeners();
  }

  Future<void> markAllNotificationsRead() async {
    if (!isSignedIn || !apiCatalog.isConfigured) return;
    final ok = await apiCatalog.markAllNotificationsRead(
      _authSession!.accessToken,
    );
    if (!ok) return;
    for (int i = 0; i < _notifications.length; i++) {
      _notifications[i] = _notifications[i].copyWith(isRead: true);
    }
    _unreadNotificationCount = 0;
    notifyListeners();
  }

  // ── Friends (Facebook-style social graph) ─────────────────────────────────

  Future<void> refreshFriends({String? query}) async {
    if (!isSignedIn || !apiCatalog.isConfigured) return;
    _loadingFriends = true;
    final token = _authSession!.accessToken;
    try {
      final results = await Future.wait([
        apiCatalog.fetchFriends(token, query: query),
        apiCatalog.fetchFriendRequests(token, direction: 'incoming'),
        apiCatalog.fetchFriendRequests(token, direction: 'outgoing'),
      ]);
      if (query == null || query.trim().isEmpty) {
        _friends
          ..clear()
          ..addAll(results[0] as List<FriendListItem>);
      }
      _incomingFriendRequests
        ..clear()
        ..addAll(results[1] as List<FriendRequestItem>);
      _outgoingFriendRequests
        ..clear()
        ..addAll(results[2] as List<FriendRequestItem>);
    } finally {
      _loadingFriends = false;
      notifyListeners();
    }
  }

  Future<({FriendRequestItem? request, FriendListItem? friend})>
      sendFriendRequest({int? targetUserId, String? username}) async {
    if (!isSignedIn || !apiCatalog.isConfigured) {
      return (request: null, friend: null);
    }
    final result = await apiCatalog.sendFriendRequest(
      _authSession!.accessToken,
      targetUserId: targetUserId,
      username: username,
    );
    if (result.friend != null) {
      _incomingFriendRequests.removeWhere(
        (r) => r.otherUser.userId == result.friend!.userId,
      );
      if (!_friends.any((f) => f.userId == result.friend!.userId)) {
        _friends.insert(0, result.friend!);
      }
      notifyListeners();
    } else if (result.request != null) {
      _outgoingFriendRequests.removeWhere(
        (r) => r.friendshipId == result.request!.friendshipId,
      );
      _outgoingFriendRequests.insert(0, result.request!);
      notifyListeners();
    }
    return result;
  }

  Future<FriendListItem?> acceptFriendRequest(int friendshipId) async {
    if (!isSignedIn || !apiCatalog.isConfigured) return null;
    final friend = await apiCatalog.acceptFriendRequest(
      _authSession!.accessToken,
      friendshipId,
    );
    if (friend == null) return null;
    _incomingFriendRequests.removeWhere((r) => r.friendshipId == friendshipId);
    if (!_friends.any((f) => f.userId == friend.userId)) {
      _friends.insert(0, friend);
    }
    notifyListeners();
    unawaited(refreshNotifications());
    return friend;
  }

  Future<bool> declineFriendRequest(int friendshipId) async {
    if (!isSignedIn || !apiCatalog.isConfigured) return false;
    final ok = await apiCatalog.declineFriendRequest(
      _authSession!.accessToken,
      friendshipId,
    );
    if (!ok) return false;
    _incomingFriendRequests.removeWhere((r) => r.friendshipId == friendshipId);
    notifyListeners();
    unawaited(refreshNotifications());
    return true;
  }

  Future<bool> cancelFriendRequest(int friendshipId) async {
    if (!isSignedIn || !apiCatalog.isConfigured) return false;
    final ok = await apiCatalog.cancelFriendRequest(
      _authSession!.accessToken,
      friendshipId,
    );
    if (!ok) return false;
    _outgoingFriendRequests.removeWhere((r) => r.friendshipId == friendshipId);
    notifyListeners();
    return true;
  }

  Future<bool> unfriendTraveler(int friendUserId) async {
    if (!isSignedIn || !apiCatalog.isConfigured) return false;
    final ok = await apiCatalog.unfriendTraveler(
      _authSession!.accessToken,
      friendUserId,
    );
    if (!ok) return false;
    _friends.removeWhere((f) => f.userId == friendUserId);
    notifyListeners();
    return true;
  }

  bool isIncomingFriendRequestPending(int? friendshipId) =>
      friendshipId != null &&
      _incomingFriendRequests.any((r) => r.friendshipId == friendshipId);

  // ── Background AI Completion Notifications & Run Recovery ─────────────────

  void _markPendingAiRequest() {
    if (!isSignedIn) return;
    _pendingAiSinceEpochMs = DateTime.now().millisecondsSinceEpoch;
    _scheduleSaveState();
  }

  void _clearPendingAiRequest({int? completedRunId}) {
    if (completedRunId != null && completedRunId > 0) {
      _hydratedAiRunIds.add(completedRunId);
    }
    _pendingAiSinceEpochMs = null;
    _scheduleSaveState();
  }

  void _notifyAiCompletedIfAway({
    required bool isItinerary,
    required String title,
    required String body,
    int? runId,
  }) {
    if (_isAppInForeground && _activeNavIndex == 2) return;
    unawaited(
      pushService.showLocalNotification(
        id: runId ?? (DateTime.now().millisecondsSinceEpoch & 0x7fffffff),
        title: title,
        body: body,
        data: {
          'event_type': isItinerary ? 'ai_itinerary_ready' : 'ai_chat_ready',
          if (runId != null) 'entity_type': 'ai_run',
          if (runId != null) 'entity_id': '$runId',
        },
      ),
    );
  }

  Future<bool> hydrateAiRunById(int runId) async {
    if (runId <= 0 ||
        _hydratedAiRunIds.contains(runId) ||
        !isSignedIn ||
        !apiCatalog.isConfigured) {
      return false;
    }
    final run = await apiCatalog.fetchAiRunStatus(
      _authSession!.accessToken,
      runId,
    );
    if (run == null || run.status != 'succeeded' || run.resultPayload == null) {
      return false;
    }
    return _applyRecoveredAiRun(run);
  }

  Future<int> recoverCompletedAiRuns() async {
    if (!isSignedIn || !apiCatalog.isConfigured) return 0;
    if (_notifications.isEmpty && _pendingAiSinceEpochMs == null) {
      await refreshNotifications();
    }
    final runs = await apiCatalog.fetchRecentReadyAiRuns(
      _authSession!.accessToken,
    );
    if (runs.isEmpty) return 0;
    final unreadAiRunIds = {
      for (final n in _notifications)
        if (!n.isRead && n.resolvedAiRunId != null) n.resolvedAiRunId!,
    };
    final sinceMs = _pendingAiSinceEpochMs;
    final candidates = runs.where((run) {
      if (run.status != 'succeeded' || run.resultPayload == null) return false;
      if (_hydratedAiRunIds.contains(run.aiGenerationRunId)) return false;
      if (unreadAiRunIds.contains(run.aiGenerationRunId)) return true;
      if (sinceMs != null) {
        final createdMs = run.createdAt.millisecondsSinceEpoch;
        return createdMs >= sinceMs - 3000;
      }
      return false;
    }).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    var applied = 0;
    for (final run in candidates) {
      if (_applyRecoveredAiRun(run)) applied++;
    }
    if (applied > 0) {
      _pendingAiSinceEpochMs = null;
      _aiTypingStatus = null;
      _isAiTyping = false;
      _scheduleSaveState();
      notifyListeners();
    }
    return applied;
  }

  bool _applyRecoveredAiRun(AiRunStatusItem run) {
    final payload = run.resultPayload;
    if (payload == null || _hydratedAiRunIds.contains(run.aiGenerationRunId)) {
      return false;
    }
    _hydratedAiRunIds.add(run.aiGenerationRunId);
    final now = DateTime.now();

    if (run.requestPurpose == 'travel_chat' ||
        run.requestPurpose == 'ai_chat' ||
        run.requestPurpose == 'chat' ||
        payload.containsKey('chat_response')) {
      final reply = (payload['chat_response'] ?? '').toString().trim();
      if (reply.isEmpty) return false;
      final planning = payload['planning'] is Map<String, dynamic>
          ? payload['planning'] as Map<String, dynamic>
          : null;
      if (planning != null) {
        final preview = planning['preview'];
        if (preview is Map<String, dynamic> &&
            preview['state'] is Map<String, dynamic>) {
          _planningState = {
            ...?_planningState,
            ...(preview['state'] as Map<String, dynamic>),
          };
          final ids = (_planningState?['destination_ids'] as List<dynamic>? ??
                  const [])
              .whereType<num>()
              .map((n) => n.toInt())
              .toList();
          _syncChatPicksFromPlanningIds(
            ids,
            previewDestinations:
                (preview['destinations'] as List<dynamic>?) ?? const [],
          );
        }
      }
      final recommendedPlaces = (planning?['recommendations'] as List<dynamic>? ??
              const [])
          .whereType<Map<String, dynamic>>()
          .map(TopPlaceRecommendation.fromJson)
          .toList();
      final modelReplies =
          (planning?['suggested_replies'] as List<dynamic>? ?? const [])
              .map((e) => e.toString())
              .where((e) => e.trim().isNotEmpty)
              .toList();
      _chatMessages.add(
        ChatMessage(
          id: 'ai_run_${run.aiGenerationRunId}',
          isUser: false,
          text: _normalizeAiTypography(reply),
          timestamp: now,
          recommendedPlaces: recommendedPlaces,
          suggestedReplies:
              _firstMissingDetail(planning) != null ? const [] : modelReplies,
          askNext: _firstMissingDetail(planning),
        ),
      );
      _aiTypingStatus = null;
      _isAiTyping = false;
      _syncActiveSession(titleHint: reply, hasTrip: false);
      _scheduleSaveState();
      notifyListeners();
      return true;
    }

    final rawOptions = (payload['options'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    if (rawOptions.isEmpty) return false;
    final aiOptions = [
      for (final rawOpt in rawOptions)
        _parseBackendAiOption(
          rawOpt,
          generationRunId:
              (payload['selected_generation_run_id'] as num?)?.toInt() ??
                  run.aiGenerationRunId,
        ),
    ];
    final attachedTrip = aiOptions.first.trip;
    final msgId = 'ai_run_${run.aiGenerationRunId}';
    _chatMessages.add(
      ChatMessage(
        id: msgId,
        isUser: false,
        text: aiOptions.length > 1
            ? 'Here are ${aiOptions.length} itinerary options built for you.'
            : 'Here is your Lakbay itinerary ready to review.',
        timestamp: now,
        attachedTrip: aiOptions.length <= 1 ? attachedTrip : null,
        aiOptions: aiOptions,
      ),
    );
    _aiTypingStatus = null;
    _isAiTyping = false;
    _syncActiveSession(titleHint: attachedTrip.title, hasTrip: true);
    _scheduleSaveState();
    notifyListeners();
    unawaited(
      _enrichChatMessageTripsInBackground(
        msgId,
        attachedTrip,
        options: aiOptions,
      ),
    );
    return true;
  }

  // ── Memories Album ─────────────────────────────────────────────────────────

  List<TripMemoryItem> memoriesForTrip(ItineraryTrip trip) {
    final bid = trip.backendTripId;
    return _memories.where((m) {
      if (bid != null && m.tripId == bid) return true;
      if (m.destinationName != null &&
          m.destinationName!.trim().toLowerCase() ==
              trip.title.trim().toLowerCase()) {
        return true;
      }
      return false;
    }).toList();
  }

  List<ItineraryTrip> get postTripMemoryPrompts => _savedTrips
      .where(
        (t) =>
            !t.isArchived &&
            t.hasEnded &&
            t.backendTripId != null &&
            memoriesForTrip(t).isEmpty,
      )
      .toList();

  Future<void> refreshMemoriesForSavedTrips() async {
    if (!isSignedIn || !apiCatalog.isConfigured) return;
    final merged = <TripMemoryItem>[];
    final seenIds = <int>{};
    for (final trip in _savedTrips) {
      final tid = trip.backendTripId;
      if (tid == null) continue;
      final list = await apiCatalog.listTripMemories(
        _authSession!.accessToken,
        tid,
      );
      for (final item in list) {
        if (seenIds.add(item.tripMemoryId)) {
          merged.add(item);
        }
      }
    }
    final outboxItems = _memories.where((m) => m.isOutbox).toList();
    merged.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    _memories
      ..clear()
      ..addAll(outboxItems)
      ..addAll(merged);
    _scheduleSaveState();
    notifyListeners();
  }

  Future<List<TripMemoryItem>> loadMemoriesForTrip(int backendTripId) async {
    if (!isSignedIn || !apiCatalog.isConfigured) {
      return _memories.where((m) => m.tripId == backendTripId).toList();
    }
    final items = await apiCatalog.listTripMemories(
      _authSession!.accessToken,
      backendTripId,
    );
    _memories.removeWhere((m) => !m.isOutbox && m.tripId == backendTripId);
    _memories.addAll(items);
    _memories.sort((a, b) {
      if (a.isOutbox != b.isOutbox) return a.isOutbox ? -1 : 1;
      return b.createdAt.compareTo(a.createdAt);
    });
    _scheduleSaveState();
    notifyListeners();
    return _memories.where((m) => m.tripId == backendTripId).toList();
  }

  Future<TripMemoryItem?> uploadAndAddMemory({
    required ItineraryTrip trip,
    String? localFilePath,
    Uint8List? imageBytes,
    String? fileName,
    String? caption,
    String? locationTag,
    bool isPublic = false,
    void Function(String status)? onProgress,
    Duration? uploadTimeoutOverride,
  }) async {
    if (!isSignedIn || !apiCatalog.isConfigured) {
      throw const LakbayApiException(
        'Sign in to upload and share trip memories.',
        code: 'auth_required',
      );
    }
    if (trip.isArchived) {
      throw const LakbayApiException(
        'Archived trips are read-only for new memories.',
        statusCode: 400,
        code: 'trip_archived_read_only',
      );
    }

    var tripId = trip.backendTripId;
    if (tripId == null) {
      final destIds = trip.effectiveBackendDestinationIds;
      if (destIds.isNotEmpty) {
        onProgress?.call('Syncing trip…');
        final phpRate = _currencyRates['PHP'] ?? 57.0;
        tripId = await apiCatalog.createTrip(
          _authSession!.accessToken,
          title: trip.title,
          totalBudgetPhp:
              (trip.totalEstimatedCostPhp(phpRate) ?? 0).clamp(500, 9999999),
          estimatedTotalCostPhp:
              (trip.totalEstimatedCostPhp(phpRate) ?? 0).clamp(0, 9999999),
          destinationIds: destIds,
        );
        if (tripId != null) {
          updateTripDetails(trip.copyWith(backendTripId: tripId));
        }
      }
    }
    if (tripId == null) {
      throw const LakbayApiException(
        'Save this trip with catalog destinations first before adding memories.',
        code: 'trip_not_synced',
      );
    }

    final safeDestId =
        trip.backendDestinationId != null &&
                trip.effectiveBackendDestinationIds.contains(
                  trip.backendDestinationId,
                )
            ? trip.backendDestinationId
            : null;
    final cleanCaption =
        (caption != null && caption.trim().isNotEmpty) ? caption.trim() : null;
    final cleanTag = (locationTag != null && locationTag.trim().isNotEmpty)
        ? locationTag.trim()
        : trip.destination;

    try {
      final uploaded = await apiCatalog.uploadTripMemoryPhoto(
        _authSession!.accessToken,
        tripId,
        fileBytes: imageBytes,
        filename: fileName,
        filePath: localFilePath,
        onProgress: onProgress,
        timeoutOverride: uploadTimeoutOverride,
      );
      if (uploaded == null || uploaded.imageUrl.isEmpty) {
        throw const LakbayApiException(
          'Photo upload did not return an image URL.',
          code: 'network_error',
        );
      }
      onProgress?.call('Saving memory…');
      final created = await apiCatalog.createTripMemory(
        _authSession!.accessToken,
        tripId,
        imageUrl: uploaded.imageUrl,
        cloudinaryPublicId: uploaded.publicId,
        destinationId: safeDestId,
        caption: cleanCaption,
        locationTag: cleanTag,
        isPublic: isPublic,
      );
      if (created == null) {
        throw const LakbayApiException(
          'Could not save memory on the server.',
          code: 'network_error',
        );
      }
      _memories.insert(0, created);
      _scheduleSaveState();
      notifyListeners();
      return created;
    } on LakbayApiException catch (e) {
      if (e.statusCode == 403 || e.statusCode == 404) {
        throw const LakbayApiException(
          'Only accepted trip members can add memories here. Accept your trip invitation first.',
          statusCode: 403,
          code: 'membership_required',
        );
      }
      if (e.statusCode != null && e.statusCode! >= 400 && e.statusCode! < 500) {
        rethrow;
      }
      return _queueMemoryOutbox(
        tripId: tripId,
        tripTitle: trip.title,
        destinationId: safeDestId,
        localFilePath: localFilePath,
        imageBytes: imageBytes,
        caption: cleanCaption,
        locationTag: cleanTag,
        errorMessage: e.message,
      );
    } catch (e) {
      return _queueMemoryOutbox(
        tripId: tripId,
        tripTitle: trip.title,
        destinationId: safeDestId,
        localFilePath: localFilePath,
        imageBytes: imageBytes,
        caption: cleanCaption,
        locationTag: cleanTag,
        errorMessage: userFacingError(
          e,
          fallback: 'Could not upload yet. It will retry when you are back online.',
        ),
      );
    }
  }

  Future<bool> toggleMemoryVisibility(TripMemoryItem memory) async {
    if (!isSignedIn || memory.isOutbox) return false;
    final nextPublic = !memory.isPublic;
    final idx = _memories.indexWhere(
      (m) => m.tripMemoryId == memory.tripMemoryId && m.tripId == memory.tripId,
    );
    if (idx < 0) return false;
    _memories[idx] = _memories[idx].copyWith(isPublic: nextPublic);
    notifyListeners();
    final updated = await apiCatalog.updateTripMemoryVisibility(
      _authSession!.accessToken,
      memory.tripId,
      memory.tripMemoryId,
      isPublic: nextPublic,
    );
    final currentIdx = _memories.indexWhere(
      (m) => m.tripMemoryId == memory.tripMemoryId && m.tripId == memory.tripId,
    );
    if (currentIdx < 0) return updated != null;
    if (updated == null) {
      _memories[currentIdx] = _memories[currentIdx].copyWith(
        isPublic: memory.isPublic,
      );
      notifyListeners();
      return false;
    }
    _memories[currentIdx] = updated;
    _scheduleSaveState();
    notifyListeners();
    return true;
  }

  TripMemoryItem _queueMemoryOutbox({
    required int tripId,
    required String tripTitle,
    int? destinationId,
    String? localFilePath,
    Uint8List? imageBytes,
    String? caption,
    String? locationTag,
    required String errorMessage,
  }) {
    final encodedBytes =
        (imageBytes != null && imageBytes.length <= 2 * 1024 * 1024)
            ? base64Encode(imageBytes)
            : null;
    final outboxItem = TripMemoryItem(
      tripMemoryId: -DateTime.now().millisecondsSinceEpoch,
      tripId: tripId,
      uploadedByFullName: _profile.fullName,
      destinationId: destinationId,
      destinationName: tripTitle,
      imageUrl: '',
      localFilePath: localFilePath,
      caption: caption,
      locationTag: locationTag,
      createdAt: DateTime.now(),
      uploadStatus: 'failed',
      uploadError: errorMessage,
      localBytesBase64: encodedBytes,
    );
    _memories.insert(0, outboxItem);
    _scheduleSaveState();
    notifyListeners();
    return outboxItem;
  }

  Future<TripMemoryItem?> retryOutboxMemory(
    TripMemoryItem item, {
    void Function(String status)? onProgress,
    Duration? uploadTimeoutOverride,
  }) async {
    if (!item.isOutbox) return item;
    if (!isSignedIn || !apiCatalog.isConfigured || item.tripId <= 0) {
      throw const LakbayApiException('Sign in to retry this upload.');
    }

    final idx = _memories.indexWhere((m) => m.tripMemoryId == item.tripMemoryId);
    if (idx < 0) return null;

    _memories[idx] = item.copyWith(uploadStatus: 'pending');
    notifyListeners();

    final Uint8List? bytes = item.localBytesBase64 != null
        ? base64Decode(item.localBytesBase64!)
        : null;

    try {
      final uploaded = await apiCatalog.uploadTripMemoryPhoto(
        _authSession!.accessToken,
        item.tripId,
        fileBytes: bytes,
        filePath: item.localFilePath,
        onProgress: onProgress,
        timeoutOverride: uploadTimeoutOverride,
      );
      if (uploaded == null || uploaded.imageUrl.isEmpty) {
        throw const LakbayApiException(
          'Photo upload did not return an image URL.',
          code: 'network_error',
        );
      }
      onProgress?.call('Saving memory…');
      final created = await apiCatalog.createTripMemory(
        _authSession!.accessToken,
        item.tripId,
        imageUrl: uploaded.imageUrl,
        cloudinaryPublicId: uploaded.publicId,
        destinationId: item.destinationId,
        caption: item.caption,
        locationTag: item.locationTag,
      );
      if (created == null) {
        throw const LakbayApiException(
          'Could not save memory on the server.',
          code: 'network_error',
        );
      }
      // Remove outbox item ONLY once the server confirms creation.
      final curIdx =
          _memories.indexWhere((m) => m.tripMemoryId == item.tripMemoryId);
      if (curIdx >= 0) {
        _memories[curIdx] = created;
      } else {
        _memories.insert(0, created);
      }
      _scheduleSaveState();
      notifyListeners();
      return created;
    } on LakbayApiException catch (e) {
      final curIdx =
          _memories.indexWhere((m) => m.tripMemoryId == item.tripMemoryId);
      if (curIdx >= 0) {
        _memories[curIdx] = item.copyWith(
          uploadStatus: 'failed',
          uploadError: e.message,
        );
        _scheduleSaveState();
        notifyListeners();
      }
      rethrow;
    } catch (e) {
      final curIdx =
          _memories.indexWhere((m) => m.tripMemoryId == item.tripMemoryId);
      if (curIdx >= 0) {
        _memories[curIdx] = item.copyWith(
          uploadStatus: 'failed',
          uploadError: userFacingError(
            e,
            fallback: 'Retry did not go through. Check your connection and try again.',
          ),
        );
        _scheduleSaveState();
        notifyListeners();
      }
      return null;
    }
  }

  Future<bool> likeMemory(TripMemoryItem memory) async {
    if (memory.isOutbox ||
        !isSignedIn ||
        !apiCatalog.isConfigured ||
        memory.tripMemoryId <= 0 ||
        memory.tripId <= 0) {
      return false;
    }
    final idx = _memories.indexWhere(
      (m) => m.tripMemoryId == memory.tripMemoryId,
    );
    if (idx < 0) return false;
    final original = _memories[idx];
    _memories[idx] = original.copyWith(likeCount: original.likeCount + 1);
    notifyListeners();

    final res = await apiCatalog.likeTripMemory(
      _authSession!.accessToken,
      memory.tripId,
      memory.tripMemoryId,
    );
    final curIdx = _memories.indexWhere(
      (m) => m.tripMemoryId == memory.tripMemoryId,
    );
    if (res.confirmed) {
      if (curIdx >= 0 && res.likeCount != null) {
        _memories[curIdx] = _memories[curIdx].copyWith(
          likeCount: res.likeCount!,
        );
      }
      _scheduleSaveState();
      notifyListeners();
      return true;
    }
    // Roll back optimistic increment when server does not confirm.
    if (curIdx >= 0) {
      _memories[curIdx] = original;
    }
    notifyListeners();
    return false;
  }

  Future<void> deleteMemory(TripMemoryItem memory) async {
    _memories.removeWhere((m) => m.tripMemoryId == memory.tripMemoryId);
    _scheduleSaveState();
    notifyListeners();
    if (!memory.isOutbox &&
        isSignedIn &&
        memory.tripMemoryId > 0 &&
        memory.tripId > 0) {
      await apiCatalog.deleteTripMemory(
        _authSession!.accessToken,
        memory.tripId,
        memory.tripMemoryId,
      );
    }
  }

  /// How many pesos one US dollar buys, for converting catalog prices.
  double get phpPerUsd => _currencyRates['PHP'] ?? 57.0;

  String formatPrice(num usdAmount) {
    final converted = (usdAmount * phpPerUsd).round();
    final formatted = converted.toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]},',
        );
    return '₱$formatted';
  }

  /// Formats a PHP peso amount directly with thousand separators (no USD round-trip drift).
  String formatPhpAmount(num phpAmount) {
    final rounded = phpAmount.round();
    final formatted = rounded.toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]},',
        );
    return '₱$formatted';
  }

  /// Formats a PHP peso amount with the peso sign.
  String formatCurrencyAmount(num phpAmount, {int decimals = 0}) {
    const symbol = '₱';
    final converted = phpAmount.toDouble();
    if (decimals > 0) {
      final fixed = converted.toStringAsFixed(decimals);
      final parts = fixed.split('.');
      final intFormatted = parts[0].replaceAllMapped(
        RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
        (Match m) => '${m[1]},',
      );
      return '$symbol$intFormatted.${parts[1]}';
    }
    final rounded = converted.round();
    final formatted = rounded.toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]},',
        );
    return '$symbol$formatted';
  }

  /// Formats [trip]'s estimated total using the active currency setting.
  String formatTripTotal(ItineraryTrip trip) {
    return formatCurrencyAmount(trip.totalEstimatedCostPhp(phpPerUsd) ?? 0);
  }

  void setLocale(String newLocale) {
    if (_locale == newLocale) return;
    _locale = newLocale;
    _rebuildLocaleSections();
    _scheduleSaveState();
    notifyListeners();
  }

  String get languageDisplayName => switch (_locale) {
        'en' => 'English',
        'fil' => 'Filipino',
        'ceb' => 'Cebuano / Bisaya',
        'es' => 'Español',
        'fr' => 'Français',
        _ => 'English',
      };

  void setAiLanguage(String language) {
    if (!supportedAiLanguages.contains(language) || _aiLanguage == language) {
      return;
    }
    _aiLanguage = language;
    _scheduleSaveState();
    notifyListeners();
  }

  String get aiLanguageDisplayName => switch (_aiLanguage) {
        'auto' => 'Auto',
        'english' => 'English',
        'filipino' => 'Filipino',
        'bisaya' => 'Bisaya / Cebuano',
        _ => 'Auto',
      };

  int get preferencesCompletionPercent {
    var score = 0;
    if (selectedVibes.isNotEmpty) score += 40;
    if (travelCompanion.isNotEmpty) score += 30;
    if (_profile.location.isNotEmpty) score += 30;
    return score;
  }

  void setTemperatureUnit(String unit) {
    if (unit != 'C' && unit != 'F') return;
    temperatureUnit = unit;
    _scheduleSaveState();
    notifyListeners();
  }

  void setNotificationsEnabled(bool enabled) {
    priceDropAlertsEnabled = enabled;
    _scheduleSaveState();
    notifyListeners();
  }

  Future<bool?> checkDeviceNotificationPermission() =>
      pushService.areNotificationsEnabled();

  Future<bool> requestDeviceNotificationPermission() async {
    final granted = await pushService.requestPermission();
    if (granted) {
      priceDropAlertsEnabled = true;
      _scheduleSaveState();
      notifyListeners();
      unawaited(_syncPushNotifications());
    }
    return granted;
  }

  Future<bool> openNotificationAppSettings() =>
      pushService.openNotificationSettings();

  void setLocationSharingEnabled(bool enabled) {
    locationSharingEnabled = enabled;
    if (!enabled) {
      _userLat = null;
      _userLng = null;
      _liveSubscription?.cancel();
      _liveSubscription = null;
      _liveTrackingClients = 0;
      _livePosition = null;
    }
    _scheduleSaveState();
    notifyListeners();
  }

  Future<LocationResult> requestAndSaveCurrentLocation() async {
    final result = await locationService.captureCurrentLocation();
    _lastLocationOutcome = result.effectiveOutcome;
    if (result.granted && result.lat != null && result.lng != null) {
      _userLat = result.lat;
      _userLng = result.lng;
      _manualOriginLat = null;
      _manualOriginLng = null;
      _manualOriginLabel = null;
      locationSharingEnabled = true;
      final label = result.resolvedLabel?.trim() ?? '';
      if (label.isNotEmpty) {
        _profile = _profile.copyWith(location: label);
      }
      if (_planningState != null) {
        _planningState!['origin'] = {
          if (label.isNotEmpty) 'label': label,
          'lat': _userLat,
          'lng': _userLng,
        };
      }
    } else {
      locationSharingEnabled = false;
    }
    _scheduleSaveState();
    notifyListeners();
    return result;
  }

  Future<LocationPermissionOutcome> refreshLocationPermissionOutcome() async {
    final outcome = await locationService.checkPermissionOutcome();
    _lastLocationOutcome = outcome;
    notifyListeners();
    return outcome;
  }

  Future<bool> openLocationAppSettings({bool openLocationMenu = false}) {
    if (openLocationMenu) {
      return locationService.openLocationSettings();
    }
    return locationService.openAppSettings();
  }

  /// Stores a manually searched or map-pinned starting place without assuming Davao.
  void setManualOrigin({
    required String label,
    required double lat,
    required double lng,
  }) {
    final cleanLabel = label.trim().isNotEmpty
        ? label.trim()
        : '${lat.toStringAsFixed(3)}°, ${lng.toStringAsFixed(3)}°';
    _manualOriginLat = lat;
    _manualOriginLng = lng;
    _manualOriginLabel = cleanLabel;
    _profile = _profile.copyWith(location: cleanLabel);
    if (_planningState != null) {
      _planningState!['origin'] = {
        'label': cleanLabel,
        'lat': lat,
        'lng': lng,
      };
    }
    _scheduleSaveState();
    notifyListeners();
  }

  void clearManualOrigin() {
    _manualOriginLat = null;
    _manualOriginLng = null;
    _manualOriginLabel = null;
    _scheduleSaveState();
    notifyListeners();
  }

  Future<List<PlaceSuggestion>> searchStartingPlaces(String query) =>
      locationService.searchPlaces(query);

  Future<String> reverseGeocodePoint(double lat, double lng) =>
      locationService.reverseGeocode(lat, lng);

  /// Preference groups from the server (cached for offline use). Empty until
  /// they have loaded once.
  List<PreferenceGroup> _preferenceGroups = const [];
  List<PreferenceGroup> get preferenceGroups => _preferenceGroups;

  List<CategoryFacet> _categoryFacets = const [];
  List<CategoryFacet> get categoryFacets => List.unmodifiable(_categoryFacets);

  Future<void> refreshPreferenceGroups() async {
    final facets = await apiCatalog.fetchDestinationFacets();
    if (facets.groups.isEmpty && facets.categories.isEmpty) return;
    if (facets.groups.isNotEmpty) {
      _preferenceGroups = facets.groups;
      // Forget preferences the catalog no longer offers.
      final known = {
        for (final g in facets.groups)
          ...[g.key, for (final s in g.subtypes) s.key],
      };
      selectedVibes.removeWhere((key) => !known.contains(key));
    }
    if (facets.categories.isNotEmpty) {
      _categoryFacets = facets.categories;
    }
    _scheduleSaveState();
    notifyListeners();
  }

  /// Browses up to 5 ranked catalog places in [category] without calling AI.
  Future<void> browseCategoryInChat(CategoryFacet category) async {
    _chatMessages.add(
      ChatMessage(
        id: 'user_${DateTime.now().millisecondsSinceEpoch}',
        isUser: true,
        text: 'Browse ${category.label}',
        timestamp: DateTime.now(),
      ),
    );
    _isAiTyping = true;
    _aiTypingStatus = 'Loading ${category.label} spots...';
    notifyListeners();

    var results = await apiCatalog.browsePlacesByCategory(
      category: category.key,
      userLat: originLat,
      userLng: originLng,
      limit: 5,
    );

    // Offline fallback from cached/bundled catalog without inventing places.
    if (results.isEmpty && !apiCatalog.isConfigured) {
      final needle = category.key.toLowerCase();
      var rank = 1;
      results = [
        for (final p in _allTrips)
          if (p.apiDestinationId != null &&
              (p.tag ?? '').toLowerCase().contains(needle))
            TopPlaceRecommendation(
              rank: rank++,
              destinationId: p.apiDestinationId!,
              name: p.title,
              district: p.district ?? p.regionName,
              category: p.tag,
              imageUrl: p.hasRemoteThumbnail ? p.thumbnailUrl : null,
              score: 50.0,
              reasons: ['Matches ${category.label}'],
              routeVerified: false,
              travelMode: 'driving',
              lat: p.lat,
              lng: p.lng,
            ),
      ].take(5).toList();
    }

    _chatMessages.add(
      ChatMessage(
        id: 'cat_${DateTime.now().millisecondsSinceEpoch}',
        isUser: false,
        text: results.isEmpty
            ? 'Lakbay has no active ${category.label} places listed yet.'
            : 'Top ${category.label} places. Tap + Add to start a trip with them.',
        timestamp: DateTime.now(),
        recommendedPlaces: results,
      ),
    );
    _aiTypingStatus = null;
    _isAiTyping = false;
    _syncActiveSession(titleHint: category.label);
    _scheduleSaveState();
    notifyListeners();
  }

  /// Chooses or clears a preference group or sub-type. The AI planner is told
  /// right away, so recommendations follow what the traveler picked.
  void toggleVibe(String vibe) {
    if (selectedVibes.contains(vibe)) {
      selectedVibes.remove(vibe);
      // Clearing a group also clears its sub-types.
      for (final group in _preferenceGroups) {
        if (group.key == vibe) {
          selectedVibes.removeAll(group.subtypes.map((s) => s.key));
        }
      }
    } else {
      selectedVibes.add(vibe);
    }
    _planningState?['interests'] = selectedVibes.toList();
    _scheduleSaveState();
    notifyListeners();
  }

  void setTravelCompanion(String companion) {
    travelCompanion = companion;
    _scheduleSaveState();
    notifyListeners();
  }

  /// Soft-deletes the signed-in account on the server (when signed in) and
  /// clears local device state. Returns an error message if the server request
  /// fails so local state is not cleared before the account is deactivated.
  Future<String?> deleteAccount() async {
    final token = _authSession?.accessToken ?? '';
    if (token.isNotEmpty) {
      try {
        await apiCatalog.deleteMyAccount(token);
      } on LakbayApiException catch (e) {
        return e.message;
      } catch (_) {
        return "Couldn't delete your account right now. Check your connection and try again.";
      }
    }
    resetAccountData();
    return null;
  }

  void resetAccountData() {
    _authSession = null;
    _isGuestBrowsing = false;
    _clearUserSessionData();
    googleAuthService.signOut();
    _hasCompletedOnboarding = false;
    _hasCompletedPostAuthSetup = false;
    _needsPostAuthSetup = false;
    locationSharingEnabled = false;
    selectedVibes.clear();
    _activeNavIndex = 2;
    _prefs?.remove(_storageKey);
    notifyListeners();
  }

  void completePostAuthSetup() {
    _needsPostAuthSetup = false;
    _hasCompletedPostAuthSetup = true;
    _hasCompletedOnboarding = true;
    _scheduleSaveState();
    notifyListeners();
  }

  void nextBackdrop() {
    if (_backdrops.isEmpty) return;
    _activeBackdropIndex = (_activeBackdropIndex + 1) % _backdrops.length;
    notifyListeners();
  }

  void selectBackdrop(int index) {
    if (index < 0 || index >= _backdrops.length) return;
    _activeBackdropIndex = index;
    notifyListeners();
  }

  void completeOnboarding() {
    if (!_hasCompletedOnboarding) analytics.onboardingDone();
    _hasCompletedOnboarding = true;
    _scheduleSaveState();
    notifyListeners();
  }

  /// "Continue as guest": finishes onboarding and lets the traveler into the app
  /// without an account.
  void continueAsGuest() {
    _isGuestBrowsing = true;
    completeOnboarding();
  }

  void restartOnboarding() {
    _hasCompletedOnboarding = false;
    _isGuestBrowsing = false;
    _scheduleSaveState();
    notifyListeners();
  }

  bool isTripInBucketList(String tripId) => _bucketListTripIds.contains(tripId);

  void toggleBucketListTrip(String tripId) {
    if (_bucketListTripIds.contains(tripId)) {
      _bucketListTripIds.remove(tripId);
    } else {
      _bucketListTripIds.add(tripId);
    }
    _scheduleSaveState();
    notifyListeners();
  }

  bool isCityInBucketList(String city) => _bucketListCities.contains(city);

  void toggleBucketListCity(String city) {
    if (_bucketListCities.contains(city)) {
      _bucketListCities.remove(city);
    } else {
      _bucketListCities.add(city);
    }
    _scheduleSaveState();
    notifyListeners();
  }

  /// Local trip ids whose cloud copy is being created right now, so a second
  /// save (double tap, or a stale copy of the trip) cannot create it twice.
  final Set<String> _tripCreatesInFlight = {};

  /// Makes sure [trip] is saved in the traveler's account and returns the saved copy;
  /// its [ItineraryTrip.backendTripId] is null when the account could not be reached.
  /// A save that timed out may already be on the server, so the cloud list is linked
  /// first and a second copy is only created when it really is missing.
  Future<ItineraryTrip> ensureTripInAccount(ItineraryTrip trip) async {
    ItineraryTrip current() =>
        _savedTrips.where((t) => t.id == trip.id).firstOrNull ?? trip;
    if (!isSignedIn || current().backendTripId != null) return current();
    if (_savedTrips.any((t) => t.id == trip.id)) {
      await syncTripsFromBackend();
      if (current().backendTripId != null) return current();
    }
    saveTripToMyTrips(current());
    // The cloud copy is created in the background; wait for it (the request gives up
    // after 12 seconds).
    for (var i = 0; i < 40 && _tripCreatesInFlight.contains(trip.id); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
    return current();
  }

  void saveTripToMyTrips(ItineraryTrip trip) {
    final existingIdx = _savedTrips.indexWhere((t) => t.id == trip.id);
    if (existingIdx >= 0) {
      // A caller may hold a copy made before the cloud link arrived; keep it.
      final linked = _savedTrips[existingIdx].backendTripId;
      if (trip.backendTripId == null && linked != null) {
        trip = trip.copyWith(backendTripId: linked);
      }
      _savedTrips[existingIdx] = trip;
    } else {
      _savedTrips.insert(0, trip);
      analytics.tripSaved(days: trip.daysCount);
    }
    _scheduleSaveState();
    notifyListeners();

    if (apiCatalog.isConfigured &&
        (trip.avgTemp.trim().isEmpty || trip.routeDurationMinutes == null)) {
      unawaited(_enrichSavedTripInBackground(trip));
    }

    if (isSignedIn &&
        trip.backendTripId == null &&
        _tripCreatesInFlight.add(trip.id)) {
      final localId = trip.id;
      if (trip.aiGenerationRunId != null && trip.aiOptionNumber != null) {
        apiCatalog
            .createTripFromAiOption(
              _authSession!.accessToken,
              generationRunId: trip.aiGenerationRunId!,
              optionNumber: trip.aiOptionNumber!,
              startDate: trip.startDate,
              endDate: trip.endDate,
              notes: trip.overviewText,
            )
            .then((cloudId) {
          if (cloudId == null) return;
          final idx = _savedTrips.indexWhere((t) => t.id == trip.id);
          if (idx >= 0) {
            _savedTrips[idx] = _savedTrips[idx].copyWith(backendTripId: cloudId);
            _scheduleSaveState();
            notifyListeners();
          }
          _saveLinkedTimeline(trip.id, cloudId);
        }).whenComplete(() => _tripCreatesInFlight.remove(localId));
      } else if (trip.effectiveBackendDestinationIds.isNotEmpty) {
        final phpRate = _currencyRates['PHP'] ?? 57.0;
        final totalPhp =
            (trip.totalEstimatedCostPhp(phpRate) ?? 0)
                .clamp(100, 9999999)
                .toDouble();
        apiCatalog
            .createTrip(
              _authSession!.accessToken,
              title: trip.title,
              description: trip.destination,
              startDate: trip.startDate,
              endDate: trip.endDate,
              travelerCount: trip.travelerCount ?? 1,
              totalBudgetPhp: trip.backendBudgetPhp ?? totalPhp,
              estimatedTotalCostPhp: totalPhp,
              destinationIds: trip.effectiveBackendDestinationIds,
              notes: trip.overviewText,
              itineraryDays: _serializeItineraryDays(trip.days, phpRate),
            )
            .then((cloudId) {
          if (cloudId == null) return;
          final idx = _savedTrips.indexWhere((t) => t.id == trip.id);
          if (idx >= 0) {
            _savedTrips[idx] = _savedTrips[idx].copyWith(backendTripId: cloudId);
            _scheduleSaveState();
            notifyListeners();
          }
          _saveLinkedTimeline(trip.id, cloudId);
        }).whenComplete(() => _tripCreatesInFlight.remove(localId));
      } else {
        _tripCreatesInFlight.remove(localId);
      }
    }
  }

  Future<bool> updateTripDetails(ItineraryTrip updated) async {
    final idx = _savedTrips.indexWhere((t) => t.id == updated.id);
    if (idx >= 0) {
      _savedTrips[idx] = updated;
      _scheduleSaveState();
      notifyListeners();
    }
    if (isSignedIn && updated.backendTripId != null) {
      final phpRate = _currencyRates['PHP'] ?? 57.0;
      return apiCatalog.updateTrip(
        _authSession!.accessToken,
        updated.backendTripId!,
        title: updated.title,
        startDate: updated.startDate,
        endDate: updated.endDate,
        travelerCount: updated.travelerCount ?? 1,
        totalBudgetPhp:
            updated.backendBudgetPhp ??
            (updated.totalEstimatedCostPhp(phpRate) ?? 0),
        estimatedTotalCostPhp: updated.totalEstimatedCostPhp(phpRate) ?? 0,
        status: updated.backendStatus,
        notes: updated.overviewText,
        checklist: updated.checklist.map((c) => c.toJson()).toList(),
      );
    }
    return true;
  }

  /// Persists day-by-day stop edits (add/edit/delete/reorder/move/pin) locally
  /// (including guest sessions via SharedPreferences) and atomically to
  /// `PUT /api/v1/trips/{id}/itinerary` when signed in with a cloud trip.
  Future<({bool synced, String? error})> persistTripItinerary(
    ItineraryTrip updated,
  ) async {
    final idx = _savedTrips.indexWhere((t) => t.id == updated.id);
    if (idx >= 0) {
      _savedTrips[idx] = updated;
    } else {
      _savedTrips.insert(0, updated);
    }
    _scheduleSaveState();
    notifyListeners();

    if (!isSignedIn || updated.backendTripId == null || !apiCatalog.isConfigured) {
      return (synced: false, error: null);
    }
    final phpRate = _currencyRates['PHP'] ?? 57.0;
    final daysPayload = TripItineraryController.buildBackendItineraryDaysPayload(
      updated,
      phpPerUsd: phpRate,
    );
    final destIds = updated.effectiveBackendDestinationIds;
    final res = await apiCatalog.replaceTripItinerary(
      _authSession!.accessToken,
      updated.backendTripId!,
      itineraryDays: daysPayload,
      destinationIds: destIds.isNotEmpty ? destIds : null,
    );
    if (res == null) {
      return (
        synced: false,
        error: apiCatalog.lastTripErrorMessage ??
            'Saved on this device; cloud sync will retry later.',
      );
    }
    return (synced: true, error: null);
  }

  /// Persists checklist / packing items locally and to `PATCH /api/v1/trips/{id}`.
  Future<bool> persistTripChecklist(ItineraryTrip updated) async {
    final idx = _savedTrips.indexWhere((t) => t.id == updated.id);
    if (idx >= 0) {
      _savedTrips[idx] = updated;
      _scheduleSaveState();
      notifyListeners();
    }
    if (!isSignedIn || updated.backendTripId == null || !apiCatalog.isConfigured) {
      return true;
    }
    return apiCatalog.updateTrip(
      _authSession!.accessToken,
      updated.backendTripId!,
      checklist: updated.checklist.map((c) => c.toJson()).toList(),
    );
  }

  /// Updates trip lifecycle status (`planned` | `ongoing` | `completed`).
  /// Keeps saved state unchanged if the backend request fails.
  Future<({bool ok, ItineraryTrip trip, String? error})> setTripStatus(
    ItineraryTrip trip,
    String nextStatus,
  ) async {
    if (trip.isArchived) {
      return (
        ok: false,
        trip: trip,
        error: 'Archived trips cannot change status.',
      );
    }
    if (isSignedIn && trip.backendTripId != null && apiCatalog.isConfigured) {
      final ok = await apiCatalog.updateTrip(
        _authSession!.accessToken,
        trip.backendTripId!,
        status: nextStatus,
      );
      if (!ok) {
        return (
          ok: false,
          trip: trip,
          error: apiCatalog.lastTripErrorMessage ??
              'Could not update trip status. Please try again.',
        );
      }
    }
    final nextCompletedAt =
        nextStatus == 'completed' ? DateTime.now().toUtc() : null;
    final updatedTrip = trip.copyWith(
      backendStatus: nextStatus,
      completedAt: nextCompletedAt,
      clearCompletedAt: nextStatus != 'completed',
    );
    final idx = _savedTrips.indexWhere(
      (t) =>
          t.id == trip.id ||
          (trip.backendTripId != null &&
              t.backendTripId == trip.backendTripId),
    );
    if (idx >= 0) {
      _savedTrips[idx] = updatedTrip;
    } else {
      _savedTrips.insert(0, updatedTrip);
    }
    _scheduleSaveState();
    notifyListeners();
    return (ok: true, trip: updatedTrip, error: null);
  }

  /// How long a removed trip can be brought back.
  static const Duration undoWindow = Duration(seconds: 6);
  final Map<String, _PendingTripRemoval> _pendingRemovals = {};

  /// Takes the trip off the list now but keeps the chance to bring it back.
  /// The cloud copy is deleted only after [undoWindow], so Undo restores it
  /// completely; if the app is closed inside that window the trip can come back
  /// on the next sync.
  void removeSavedTripWithUndo(String tripId) {
    final index = _savedTrips.indexWhere((t) => t.id == tripId);
    if (index < 0) return;
    final trip = _savedTrips.removeAt(index);
    _scheduleSaveState();
    notifyListeners();
    _pendingRemovals[tripId] = _PendingTripRemoval(
      trip,
      index,
      Timer(undoWindow, () => _finishRemoval(tripId)),
    );
  }

  /// Puts a just-removed trip back where it was. False when the time is up.
  bool undoRemoveSavedTrip(String tripId) {
    final pending = _pendingRemovals.remove(tripId);
    if (pending == null) return false;
    pending.timer.cancel();
    _savedTrips.insert(
      pending.index.clamp(0, _savedTrips.length),
      pending.trip,
    );
    _scheduleSaveState();
    notifyListeners();
    return true;
  }

  Future<void> _finishRemoval(String tripId) async {
    final pending = _pendingRemovals.remove(tripId);
    if (pending == null) return;
    pending.timer.cancel();
    final cloudId = pending.trip.backendTripId;
    if (isSignedIn && cloudId != null) {
      final ok = await apiCatalog.deleteTrip(_authSession!.accessToken, cloudId);
      if (!ok) {
        final insertAt = pending.index.clamp(0, _savedTrips.length);
        _savedTrips.insert(insertAt, pending.trip);
        _scheduleSaveState();
        notifyListeners();
      }
    }
  }

  /// Removes a saved trip and syncs deletion to the backend when signed in.
  /// Restores the trip locally if the backend delete call fails.
  Future<bool> deleteSavedTrip(String tripId) async {
    final idx = _savedTrips.indexWhere((t) => t.id == tripId);
    if (idx < 0) return true;
    final removed = _savedTrips.removeAt(idx);
    final cloudId = removed.backendTripId;
    _scheduleSaveState();
    notifyListeners();
    if (isSignedIn && cloudId != null) {
      final ok = await apiCatalog.deleteTrip(_authSession!.accessToken, cloudId);
      if (!ok) {
        final insertAt = idx.clamp(0, _savedTrips.length);
        _savedTrips.insert(insertAt, removed);
        _scheduleSaveState();
        notifyListeners();
        return false;
      }
    }
    return true;
  }

  void removeSavedTrip(String tripId) {
    unawaited(deleteSavedTrip(tripId));
  }

  Future<ItineraryTrip> optimizeStopsForTrip(
    ItineraryTrip trip, {
    String? travelMode,
  }) async {
    return replanTripWithSettings(
      trip,
      daysCount: trip.daysCount,
      pace: trip.pace,
      travelMode: travelMode,
    );
  }

  /// Re-plans an existing multi-day trip (used when adding a day after an
  /// overload warning or tapping "Optimize Order" in TripDetailScreen).
  Future<ItineraryTrip> replanTripWithSettings(
    ItineraryTrip trip, {
    int? daysCount,
    String? pace,
    String? travelMode,
  }) async {
    final extracted = _extractRouteStopsFromTrip(trip);
    final effectivePace = TripPace.fromKey(pace ?? trip.pace);
    final targetDays = (daysCount ?? trip.daysCount).clamp(1, 14);
    if (extracted.stops.isEmpty) {
      return trip;
    }

    final originPt = _routeOriginFromUserLocation();
    final originCoord = originPt == null
        ? null
        : GeoCoord(
            lat: originPt.lat,
            lng: originPt.lng,
            islandGroup:
                _inferIslandGroupFromCoords(originPt.lat, originPt.lng),
            label: originPt.label ?? 'Starting Point',
          );
    final effectiveMode = travelMode ?? preferredTravelMode;
    final localPlan = _routeOptimizer.planRoute(
      stops: extracted.inputs,
      days: targetDays,
      pace: effectivePace,
      origin: originCoord,
      roundtrip: trip.roundtrip && originCoord != null,
      lockedFirstId: trip.lockedFirstDestinationId,
      driving: effectiveMode == 'driving',
    );

    var rebuilt = _tripFromRoutePlan(
      plan: localPlan,
      placeById: extracted.byInputId,
      daysCount: targetDays,
      travelers: trip.travelerCount?.clamp(1, 30),
      existingTrip: trip,
    );

    final backendIds = <int>[
      for (final s in extracted.inputs)
        if (extracted.byInputId[s.id]?.apiDestinationId != null)
          extracted.byInputId[s.id]!.apiDestinationId!,
    ];
    if (backendIds.length == extracted.inputs.length &&
        backendIds.isNotEmpty &&
        apiCatalog.isConfigured) {
      final lockedApiId = trip.lockedFirstDestinationId != null
          ? extracted.byInputId[trip.lockedFirstDestinationId!]?.apiDestinationId
          : null;
      final backendPlan = await apiCatalog.planRoute(
        isSignedIn ? _authSession!.accessToken : null,
        destinationIds: backendIds,
        days: targetDays,
        pace: effectivePace.key,
        travelMode: effectiveMode,
        origin: originPt,
        returnToOrigin: trip.roundtrip && originPt != null,
        preserveFirstDestination: lockedApiId != null && originPt == null,
        lockedFirstDestinationId: lockedApiId,
        useLiveTraffic:
            _showLiveTraffic && canToggleLiveTraffic && effectiveMode == 'driving',
      );
      if (backendPlan != null) {
        rebuilt = _applyBackendRoutePlanToTrip(
          rebuilt,
          backendPlan,
          placeByApiId: {
            for (final e in extracted.byInputId.values)
              if (e.apiDestinationId != null) e.apiDestinationId!: e,
          },
          roundtrip: trip.roundtrip && originPt != null,
          lockedFirstDestinationId: trip.lockedFirstDestinationId,
        );
      }
    }

    updateTripDetails(rebuilt);
    return rebuilt;
  }

  /// Requests a non-destructive scoped AI refinement preview from
  /// `POST /api/v1/ai/itineraries/refine` without mutating the active trip.
  Future<({
    bool ok,
    String changeSummary,
    ItineraryTrip? previewTrip,
    double beforeCostPhp,
    double afterCostPhp,
    double costDeltaPhp,
    List<String> preservedPinnedTitles,
    String? error,
  })> previewTripRefinement(
    ItineraryTrip trip, {
    required String scope,
    required String instruction,
    int? targetDayNumber,
    int? targetActivityIndex,
    String? pace,
    double? totalBudgetPhp,
  }) async {
    final phpRate = _currencyRates['PHP'] ?? 57.0;
    if (!isSignedIn || !apiCatalog.isConfigured) {
      return (
        ok: false,
        changeSummary: '',
        previewTrip: null,
        beforeCostPhp: 0.0,
        afterCostPhp: 0.0,
        costDeltaPhp: 0.0,
        preservedPinnedTitles: const <String>[],
        error: 'Sign in to preview scoped AI itinerary refinements.',
      );
    }

    final daysPayload = [
      for (final d in trip.days)
        {
          'day': d.dayNumber,
          'title': d.cityTitle,
          'summary': d.summary.isNotEmpty ? d.summary : 'Day ${d.dayNumber}',
          'activities': [
            for (final s in d.stops)
              {
                'time': s.time,
                'title': s.title,
                'description':
                    s.description.isNotEmpty ? s.description : s.title,
                'destination_id': s.destinationId,
                'estimated_cost': (s.costEstimateUsd * phpRate)
                    .clamp(0.0, 9999999.0)
                    .toStringAsFixed(2),
                'notes': s.notes,
                'duration_minutes': s.durationMinutes,
                'category': const {
                  'sightseeing',
                  'food',
                  'transit',
                  'stay',
                  'rest',
                }.contains(s.category.toLowerCase())
                    ? s.category.toLowerCase()
                    : 'sightseeing',
                'why_this_fits': s.whyThisFits,
                'local_tip': s.localTip,
                'is_pinned': s.isPinned,
              },
          ],
        },
    ];

    final res = await apiCatalog.refineItineraryPreview(
      _authSession!.accessToken,
      scope: scope,
      instruction: instruction,
      days: daysPayload,
      destinationIds: trip.effectiveBackendDestinationIds,
      targetDayNumber: targetDayNumber,
      targetActivityIndex: targetActivityIndex,
      pace: pace,
      totalBudgetPhp: totalBudgetPhp ?? trip.backendBudgetPhp,
      travelerCount: trip.travelerCount ?? 1,
    );

    if (!res.ok || res.data == null) {
      return (
        ok: false,
        changeSummary: '',
        previewTrip: null,
        beforeCostPhp: 0.0,
        afterCostPhp: 0.0,
        costDeltaPhp: 0.0,
        preservedPinnedTitles: const <String>[],
        error: res.error ?? 'Could not preview AI refinement right now.',
      );
    }

    final data = res.data!;
    final afterDaysRaw = data['after_days'] as List<dynamic>? ?? const [];
    final parsedAfter = _parseBackendAiOption(
      {
        'option_number': 1,
        'title': trip.title,
        'summary': trip.overviewText,
        'estimated_total_cost': data['after_total_cost']?.toString() ?? '0.00',
        'is_over_budget': false,
        'days': afterDaysRaw,
      },
      fallbackTrip: trip,
      fallbackDestinationIds: trip.effectiveBackendDestinationIds,
    );

    final afterCostPhp =
        double.tryParse((data['after_total_cost'] ?? '0').toString()) ?? 0.0;
    final beforeCostPhp =
        double.tryParse((data['before_total_cost'] ?? '0').toString()) ?? 0.0;
    final costDeltaPhp =
        double.tryParse((data['cost_delta'] ?? '0').toString()) ??
            (afterCostPhp - beforeCostPhp);
    final preservedPins = (data['preserved_pinned_titles'] as List<dynamic>? ??
            const [])
        .map((e) => e.toString())
        .toList();

    final previewTrip = trip.copyWith(
      days: parsedAfter.trip.days.isNotEmpty ? parsedAfter.trip.days : trip.days,
      daysCount: parsedAfter.trip.days.isNotEmpty
          ? parsedAfter.trip.days.length
          : trip.daysCount,
      backendEstimatedCostPhp:
          afterCostPhp > 0 ? afterCostPhp : trip.backendEstimatedCostPhp,
      pace: pace ?? trip.pace,
    );

    return (
      ok: true,
      changeSummary:
          (data['change_summary'] ?? 'Updated itinerary preview.').toString(),
      previewTrip: previewTrip,
      beforeCostPhp: beforeCostPhp,
      afterCostPhp: afterCostPhp,
      costDeltaPhp: costDeltaPhp,
      preservedPinnedTitles: preservedPins,
      error: null,
    );
  }

  /// Applies a user-approved refinement preview and persists it to the server.
  Future<({bool synced, String? error})> applyTripRefinement(
    ItineraryTrip refinedTrip,
  ) {
    return persistTripItinerary(refinedTrip);
  }

  Future<ItineraryTrip?> refineTripWithAi(
    ItineraryTrip trip,
    String instruction,
  ) async {
    final destIds = trip.effectiveBackendDestinationIds;
    final phpRate = _currencyRates['PHP'] ?? 57.0;
    if (isSignedIn && destIds.isNotEmpty && apiCatalog.isConfigured) {
      final generated = await apiCatalog.generateAiItineraries(
        _authSession!.accessToken,
        totalBudgetPhp:
            trip.backendBudgetPhp ??
            (trip.totalEstimatedCostPhp(phpRate) ?? 0).clamp(1500, 500000),
        travelerCount: (trip.travelerCount ?? 1).clamp(1, 100),
        dayCount: trip.daysCount.clamp(1, 30),
        destinationIds: destIds,
        specialRequirements: instruction,
        travelStyle: instruction,
        language: _aiLanguage,
      );
      if (generated is AiItinerarySuccess && generated.options.isNotEmpty) {
        final opt = _parseBackendAiOption(
          generated.options.first,
          generationRunId: generated.generationRunId,
          fallbackTrip: trip,
        );
        updateTripDetails(opt.trip);
        return opt.trip;
      }
    }
    if (aiService.isConfigured) {
      try {
        final aiRes = await aiService.chatOrPlan(
          userPrompt:
              'Refine my ${trip.daysCount}-day ${trip.destination} trip: $instruction',
          availableDestinations: _allTrips.map((e) => e.title).toList(),
          currentLocation: resolvedOriginLabel,
          userLat: originLat,
          userLng: originLng,
          preferredVibes: selectedVibes,
          strictBudget: strictBudgetFilter,
          language: _aiLanguage,
        );
        if (aiRes.hasStructuredItinerary) {
          final refined = _buildItineraryFromAi(aiRes).copyWith(
            backendTripId: trip.backendTripId,
            backendDestinationIds: trip.backendDestinationIds,
          );
          updateTripDetails(refined);
          return refined;
        }
      } catch (_) {}
    }
    return null;
  }

  Future<ItineraryTrip> buildMultiStopExploreTrip({
    int? daysCount,
    double? budgetPhp,
    int? travelers,
    TripPace? pace,
    String? startMode,
    GeoPoint? hotelOrigin,
    bool? roundtrip,
    bool pruneOptionalToFit = false,
    bool refineWithBackend = true,
  }) async {
    final stops = List<ExploreTrip>.from(_tripBuilderStops);
    if (stops.isEmpty) {
      return generateCustomTrip(
        destination: 'Davao Region Highlights',
        daysCount: daysCount ?? 3,
        vibe: 'Curated Multi-Stop',
        includeFlights: false,
      );
    }

    final effectivePace = pace ?? _builderPace;
    final effectiveMode = startMode ?? _builderStartMode;
    final effectiveOriginPt = resolveBuilderOriginPoint(
      startMode: effectiveMode,
      hotelOrigin: hotelOrigin,
    );
    final effectiveRoundtrip =
        (roundtrip ?? _builderRoundtrip) && effectiveOriginPt != null;

    final suggested = suggestedTripBuilderDays(pace: effectivePace);
    final count = (daysCount ?? suggested).clamp(1, 14);
    final placeById = <String, ExploreTrip>{
      for (final s in stops) s.id: s,
    };

    // Instant on-device plan (Haversine + Region XI sea network + Linear-Partition DP).
    final localPlan = previewTripBuilderPlan(
      days: count,
      pace: effectivePace,
      startMode: effectiveMode,
      hotelOrigin: hotelOrigin,
      roundtrip: effectiveRoundtrip,
      pruneOptionalToFit: pruneOptionalToFit,
    );

    var builtTrip = _tripFromRoutePlan(
      plan: localPlan,
      placeById: placeById,
      daysCount: count,
      travelers: travelers,
      budgetPhp: budgetPhp,
      lockedFirstDestinationId: _builderLockedFirstStopId,
    );

    // Online refinement with real OSRM / Mapbox road matrix & geometries.
    final activeInputs = localPlan.orderedStops;
    final destIds = <int>[
      for (final s in stops)
        if (s.apiDestinationId != null) s.apiDestinationId!,
    ];
    if (refineWithBackend &&
        destIds.length == stops.length &&
        destIds.isNotEmpty &&
        apiCatalog.isConfigured &&
        activeInputs.isNotEmpty) {
      final lockedApiId = _builderLockedFirstStopId != null
          ? placeById[_builderLockedFirstStopId!]?.apiDestinationId
          : null;
      final mustVisitIds = <int>[
        for (final s in stops)
          if (s.apiDestinationId != null && isStopMustVisit(s.id))
            s.apiDestinationId!,
      ];
      final backendPlan = await apiCatalog.planRoute(
        isSignedIn ? _authSession!.accessToken : null,
        destinationIds: destIds,
        days: count,
        pace: effectivePace.key,
        travelMode: preferredTravelMode,
        origin: effectiveOriginPt,
        returnToOrigin: effectiveRoundtrip,
        preserveFirstDestination:
            lockedApiId != null && effectiveOriginPt == null,
        lockedFirstDestinationId: lockedApiId,
        mustVisitDestinationIds:
            mustVisitIds.length == destIds.length ? null : mustVisitIds,
        pruneOptionalToFit: pruneOptionalToFit,
        useLiveTraffic: _showLiveTraffic &&
            canToggleLiveTraffic &&
            preferredTravelMode == 'driving',
      );
      if (backendPlan != null) {
        builtTrip = _applyBackendRoutePlanToTrip(
          builtTrip,
          backendPlan,
          placeByApiId: {
            for (final s in stops)
              if (s.apiDestinationId != null) s.apiDestinationId!: s,
          },
          roundtrip: effectiveRoundtrip,
          lockedFirstDestinationId: _builderLockedFirstStopId,
        );
      }
    }

    clearTripBuilder();
    return builtTrip;
  }

  String? _inferIslandGroupFromCoords(double lat, double lng) {
    // Samal / Talikud polygon bounds in Davao Gulf.
    if (lat >= 6.87 && lat <= 7.22 && lng >= 125.63 && lng <= 125.81) {
      return lat < 6.96 ? 'talikud' : 'samal';
    }
    if (lat <= 5.65 && lng >= 125.30 && lng <= 125.60) {
      return 'sarangani_islands';
    }
    return 'mainland';
  }

  static String _formatClockMinutes(int totalMinutes) {
    final clamped = totalMinutes.clamp(360, 1320);
    final h24 = clamped ~/ 60;
    final m = clamped % 60;
    final period = h24 >= 12 ? 'PM' : 'AM';
    final h12 = h24 % 12 == 0 ? 12 : h24 % 12;
    return '${h12.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')} $period';
  }

  static String _formatDurationMinutes(int minutes) {
    if (minutes <= 0) return '0 min';
    if (minutes < 60) return '$minutes min';
    final h = minutes ~/ 60;
    final rem = minutes % 60;
    if (rem == 0) return '${h}h';
    return '${h}h ${rem}m';
  }

  ItineraryTrip _tripFromRoutePlan({
    required RoutePlanResult plan,
    required Map<String, ExploreTrip> placeById,
    required int daysCount,
    required int? travelers,
    double? budgetPhp,
    String? lockedFirstDestinationId,
    ItineraryTrip? existingTrip,
  }) {
    final phpRate = _currencyRates['PHP'] ?? 57.0;
    final orderedPlaces = <ExploreTrip>[
      for (final stop in plan.orderedStops) ?placeById[stop.id],
    ];
    final primary = orderedPlaces.isNotEmpty
        ? orderedPlaces.first
        : ExploreTrip(
            locale: _locale,
            id: 'fallback',
            title: existingTrip?.title ?? 'Davao Region',
            days: 1,
            lat: existingTrip?.centerLat ?? 7.0731,
            lng: existingTrip?.centerLng ?? 125.6128,
            thumbnailUrl: existingTrip?.heroAsset ??
                'assets/home_backdrops/01-samal-island.jpg',
          );

    final builtDays = <ItineraryDay>[];
    for (final pDay in plan.days) {
      if (pDay.isContinuationDay) {
        final cont = pDay.continuationOfStop;
        final contPlace = cont != null ? placeById[cont.id] : null;
        final contTitle = cont?.name ??
            contPlace?.title.split('—').first.trim() ??
            'Destination';
        builtDays.add(
          ItineraryDay(
            dayNumber: pDay.dayNumber,
            cityTitle: 'Stay & Explore — $contTitle',
            summary:
                'Continuation / relaxed day at $contTitle (no inter-stop road travel scheduled).',
            lat: cont?.lat ?? primary.lat,
            lng: cont?.lng ?? primary.lng,
            visitHours: pDay.visitHours,
            transitHours: 0,
            totalHours: pDay.totalHours,
            isContinuationDay: true,
            continuationOfTitle: contTitle,
            apiDestinationId: contPlace?.apiDestinationId,
            stops: [
              ItineraryStop(
                time: '09:00 AM',
                title: 'Free / Leisure Time — $contTitle',
                description:
                    'Unscheduled continuation day to enjoy resort, trails, or local food nearby.',
                category: 'stay',
                costEstimateUsd: 0,
                lat: cont?.lat ?? primary.lat,
                lng: cont?.lng ?? primary.lng,
                destinationId: contPlace?.apiDestinationId,
                stayDurationType: cont?.stayDurationType ?? 'half_day',
                islandGroup: cont?.islandGroup,
              ),
            ],
          ),
        );
        continue;
      }

      final dayStops = <ItineraryStop>[];
      var cursorMinutes = 8 * 60; // 08:00 AM start
      for (var idx = 0; idx < pDay.stops.length; idx++) {
        final stop = pDay.stops[idx];
        final place = placeById[stop.id];
        final matchingLeg = idx == 0
            ? (pDay.dayNumber == 1
                ? (pDay.legs.isNotEmpty && pDay.legs.first.toLabel == stop.name
                    ? pDay.legs.first
                    : null)
                : (pDay.legs.isNotEmpty ? pDay.legs.first : null))
            : (pDay.legs.length > idx
                ? pDay.legs[idx]
                : (pDay.legs.length == pDay.stops.length - 1
                    ? pDay.legs[idx - 1]
                    : null));

        final legMinutes = matchingLeg?.transitMinutes.round();
        final legKm = matchingLeg?.distanceKm;
        final isSea = matchingLeg != null && matchingLeg.seaHops.isNotEmpty;
        final legMode = isSea ? TransportMode.ferry : TransportMode.car;

        if (idx > 0 && legMinutes != null && legMinutes > 0) {
          cursorMinutes += legMinutes;
        } else if (idx == 0 && legMinutes != null && legMinutes > 0) {
          cursorMinutes += legMinutes.clamp(15, 90);
        }

        final cleanTitle = stop.name;
        dayStops.add(
          ItineraryStop(
            time: _formatClockMinutes(cursorMinutes),
            title: cleanTitle,
            description: place?.description ??
                place?.activities ??
                'Explore $cleanTitle in ${place?.regionName ?? 'Davao Region'}.',
            category: place?.tag ?? 'Scenic',
            costEstimateUsd: (place?.estimatedCostPhp ?? 600) / phpRate,
            lat: stop.lat,
            lng: stop.lng,
            destinationId: place?.apiDestinationId,
            stayDurationType: stop.stayDurationType,
            islandGroup: stop.islandGroup ?? place?.islandGroup,
            travelFromPrevMinutes: legMinutes,
            travelFromPrevKm: legKm,
            travelFromPrevMode: matchingLeg != null ? legMode : null,
            isSeaCrossingFromPrev: isSea,
          ),
        );
        cursorMinutes += (stop.visitHours * 60).round();
      }

      final firstStop = pDay.stops.isNotEmpty ? pDay.stops.first : null;
      final firstPlace = firstStop != null ? placeById[firstStop.id] : null;
      final incomingLeg = pDay.dayNumber > 1 && pDay.legs.isNotEmpty
          ? pDay.legs.first
          : (pDay.dayNumber == 1 &&
                  pDay.legs.isNotEmpty &&
                  pDay.legs.first.toLabel == firstStop?.name
              ? pDay.legs.first
              : null);
      final dayTransitMins = (pDay.transitHours * 60).round();
      final dayTitle = pDay.stops.map((s) => s.name).join(' • ');
      final hasSeaOnDay = pDay.legs.any((l) => l.seaHops.isNotEmpty);

      builtDays.add(
        ItineraryDay(
          dayNumber: pDay.dayNumber,
          cityTitle: dayTitle.isEmpty ? 'Day ${pDay.dayNumber}' : dayTitle,
          summary:
              '${pDay.stops.length} ${pDay.stops.length == 1 ? 'place' : 'places'} · ~${pDay.visitHours.toStringAsFixed(1)} h exploring${dayTransitMins > 0 ? ' · ${_formatDurationMinutes(dayTransitMins)} transit' : ''}',
          lat: firstStop?.lat ?? primary.lat,
          lng: firstStop?.lng ?? primary.lng,
          transportFromPrevious: incomingLeg != null
              ? (hasSeaOnDay || incomingLeg.seaHops.isNotEmpty
                  ? TransportMode.ferry
                  : TransportMode.car)
              : null,
          transportDuration: incomingLeg != null
              ? '${_formatDurationMinutes(incomingLeg.transitMinutes.round())} · ${incomingLeg.distanceKm.toStringAsFixed(1)} km'
              : null,
          stops: dayStops,
          apiDestinationId: firstPlace?.apiDestinationId,
          visitHours: pDay.visitHours,
          transitHours: pDay.transitHours,
          totalHours: pDay.totalHours,
          overloadWarning: pDay.overloadWarning,
        ),
      );
    }

    final destIds = orderedPlaces
        .map((s) => s.apiDestinationId)
        .whereType<int>()
        .toList();
    final shortNames = orderedPlaces
        .map((s) => s.title.split('—').first.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final tripTitle = existingTrip != null
        ? '$daysCount-Day ${existingTrip.title.replaceFirst(RegExp(r'^\d+-Day\s+'), '')}'
        : '$daysCount-Day ${shortNames.take(3).join(' + ')}';

    final summary = RoutePlanOptimizationSummary(
      orderMethod: plan.orderMethod,
      costSource: plan.costSource,
      baselineDistanceKm: plan.savingsVsInput.baselineDistanceKm,
      optimizedDistanceKm: plan.savingsVsInput.optimizedDistanceKm,
      distanceSavedKm: plan.savingsVsInput.distanceSavedKm,
      distanceSavedPercent: plan.savingsVsInput.distanceSavedPercent,
      baselineTransitMinutes: plan.savingsVsInput.baselineTransitMinutes,
      optimizedTransitMinutes: plan.savingsVsInput.optimizedTransitMinutes,
      minutesSaved: plan.savingsVsInput.minutesSaved,
      pace: plan.pace.key,
      suggestedDays: plan.suggestedDays,
      roundtrip: plan.roundtrip,
    );

    if (existingTrip != null) {
      return existingTrip.copyWith(
        title: tripTitle,
        daysCount: daysCount,
        days: builtDays,
        backendDestinationIds:
            destIds.isNotEmpty ? destIds : existingTrip.backendDestinationIds,
        optimizationSummary: summary,
        routeWarnings: plan.warnings,
        pace: plan.pace.key,
        roundtrip: plan.roundtrip,
        lockedFirstDestinationId:
            lockedFirstDestinationId ?? existingTrip.lockedFirstDestinationId,
      );
    }

    return ItineraryTrip(
      id: 'multi_${DateTime.now().millisecondsSinceEpoch}',
      title: tripTitle,
      destination: orderedPlaces
          .map((s) => s.regionName)
          .where((r) => r.isNotEmpty)
          .toSet()
          .join(' • '),
      daysCount: daysCount,
      adults: travelers,
      centerLat: primary.lat,
      centerLng: primary.lng,
      heroAsset: primary.localAssetPath,
      remoteImageUrl: primary.hasRemoteThumbnail ? primary.thumbnailUrl : null,
      vibeTag: 'Custom route',
      overviewText:
          'Custom $daysCount-day route connecting ${shortNames.join(', ')}.',
      // No invented climate: weather comes from the forecast service.
      bestMonths: '',
      avgTemp: '',
      expertName: 'Lakbay+ Route Builder',
      expertTip: orderedPlaces
          .map((s) => s.travelNotes)
          .whereType<String>()
          .where((n) => n.isNotEmpty)
          .take(2)
          .join(' '),
      days: builtDays,
      flights: const [],
      hotels: const <HotelOffer>[],
      backendDestinationId: primary.apiDestinationId,
      backendDestinationIds: destIds,
      whatToBring: orderedPlaces
          .map((s) => s.whatToBring)
          .whereType<String>()
          .where((w) => w.isNotEmpty)
          .join(', '),
      isLocalOnly: true,
      backendBudgetPhp: budgetPhp,
      optimizationSummary: summary,
      routeWarnings: plan.warnings,
      pace: plan.pace.key,
      roundtrip: plan.roundtrip,
      lockedFirstDestinationId: lockedFirstDestinationId,
    );
  }

  ItineraryTrip _applyBackendRoutePlanToTrip(
    ItineraryTrip baseTrip,
    BackendRoutePlanResult backendPlan, {
    required Map<int, ExploreTrip> placeByApiId,
    required bool roundtrip,
    String? lockedFirstDestinationId,
  }) {
    if (backendPlan.days.isEmpty) return baseTrip;
    final phpRate = _currencyRates['PHP'] ?? 57.0;
    final existingStopByTitle = <String, ItineraryStop>{};
    for (final d in baseTrip.days) {
      for (final s in d.stops) {
        existingStopByTitle[s.title.trim().toLowerCase()] = s;
      }
    }

    final refinedDays = <ItineraryDay>[];
    for (final bDay in backendPlan.days) {
      if (bDay.isContinuationDay) {
        final contName = bDay.continuationOfName ?? 'Destination';
        final prev = refinedDays.isNotEmpty ? refinedDays.last : null;
        refinedDays.add(
          ItineraryDay(
            dayNumber: bDay.dayNumber,
            cityTitle: 'Stay & Explore — $contName',
            summary:
                'Continuation / relaxed day at $contName (no inter-stop road travel scheduled).',
            lat: prev?.lat ?? baseTrip.centerLat,
            lng: prev?.lng ?? baseTrip.centerLng,
            visitHours: bDay.visitHours,
            transitHours: 0,
            totalHours: bDay.totalHours,
            isContinuationDay: true,
            continuationOfTitle: contName,
            apiDestinationId: prev?.apiDestinationId,
            stops: [
              ItineraryStop(
                time: '09:00 AM',
                title: 'Free / Leisure Time — $contName',
                description:
                    'Unscheduled continuation day to enjoy local sights and rest.',
                category: 'stay',
                costEstimateUsd: 0,
                lat: prev?.lat ?? baseTrip.centerLat,
                lng: prev?.lng ?? baseTrip.centerLng,
              ),
            ],
          ),
        );
        continue;
      }

      final stops = <ItineraryStop>[];
      var cursorMinutes = 8 * 60;
      for (var i = 0; i < bDay.stops.length; i++) {
        final bs = bDay.stops[i];
        final place =
            bs.destinationId != null ? placeByApiId[bs.destinationId!] : null;
        final existingStop =
            existingStopByTitle[bs.name.trim().toLowerCase()];
        stops.add(
          ItineraryStop(
            time: _formatClockMinutes(cursorMinutes),
            title: bs.name,
            description: existingStop?.description ??
                place?.description ??
                place?.activities ??
                'Explore ${bs.name}.',
            category: existingStop?.category ?? place?.tag ?? 'Scenic',
            costEstimateUsd: existingStop?.costEstimateUsd ??
                ((place?.estimatedCostPhp ?? 600) / phpRate),
            lat: bs.lat,
            lng: bs.lng,
            destinationId: bs.destinationId ?? existingStop?.destinationId,
            stayDurationType: bs.stayDurationType,
            islandGroup: bs.islandGroup ?? existingStop?.islandGroup,
            travelFromPrevMinutes: existingStop?.travelFromPrevMinutes,
            travelFromPrevKm: existingStop?.travelFromPrevKm,
            travelFromPrevMode: existingStop?.travelFromPrevMode,
            isSeaCrossingFromPrev: existingStop?.isSeaCrossingFromPrev ?? false,
          ),
        );
        cursorMinutes += (bs.visitHours * 60).round() + 35;
      }

      final first = bDay.stops.isNotEmpty ? bDay.stops.first : null;
      final transitMins = (bDay.transitHours * 60).round();
      final matchingBaseDay = bDay.dayNumber - 1 < baseTrip.days.length
          ? baseTrip.days[bDay.dayNumber - 1]
          : null;
      refinedDays.add(
        ItineraryDay(
          dayNumber: bDay.dayNumber,
          cityTitle: bDay.stops.isNotEmpty
              ? bDay.stops.map((s) => s.name).join(' • ')
              : 'Day ${bDay.dayNumber}',
          summary:
              '${bDay.stops.length} ${bDay.stops.length == 1 ? 'place' : 'places'} · ~${bDay.visitHours.toStringAsFixed(1)} h exploring${transitMins > 0 ? ' · ${_formatDurationMinutes(transitMins)} transit' : ''}',
          lat: first?.lat ?? baseTrip.centerLat,
          lng: first?.lng ?? baseTrip.centerLng,
          transportFromPrevious: matchingBaseDay?.transportFromPrevious ??
              (bDay.dayNumber > 1 ? TransportMode.car : null),
          transportDuration: transitMins > 0
              ? _formatDurationMinutes(transitMins)
              : matchingBaseDay?.transportDuration,
          stops: stops,
          apiDestinationId: first?.destinationId,
          visitHours: bDay.visitHours,
          transitHours: bDay.transitHours,
          totalHours: bDay.totalHours,
          overloadWarning: bDay.overloadWarning,
        ),
      );
    }

    return baseTrip.copyWith(
      days: refinedDays,
      daysCount: refinedDays.length,
      backendDestinationIds: backendPlan.route.orderedDestinationIds.isNotEmpty
          ? backendPlan.route.orderedDestinationIds
          : baseTrip.backendDestinationIds,
      optimizationSummary: backendPlan.summary,
      routeWarnings: backendPlan.warnings,
      pace: backendPlan.summary.pace,
      roundtrip: roundtrip,
      lockedFirstDestinationId:
          lockedFirstDestinationId ?? baseTrip.lockedFirstDestinationId,
      routeSegments: backendPlan.route.segments,
      seaCrossings: backendPlan.route.seaCrossings,
    );
  }

  ({
    List<ExploreTrip> stops,
    List<RouteStopInput> inputs,
    Map<String, ExploreTrip> byInputId,
  }) _extractRouteStopsFromTrip(ItineraryTrip trip) {
    final extracted = <ExploreTrip>[];
    final byId = <String, ExploreTrip>{};
    final seenKeys = <String>{};

    for (final day in trip.days) {
      if (day.isContinuationDay) continue;
      final candidateStops = day.stops.where((s) => s.category != 'stay').toList();
      if (candidateStops.isEmpty) {
        final key = day.apiDestinationId != null
            ? 'api_${day.apiDestinationId}'
            : '${day.cityTitle.trim().toLowerCase()}_${day.lat.toStringAsFixed(3)}';
        if (seenKeys.add(key)) {
          final catalogMatch =
              day.apiDestinationId != null ? _tripsById['api_${day.apiDestinationId}'] : null;
          final item = catalogMatch ??
              ExploreTrip(
                locale: _locale,
                id: key,
                title: day.cityTitle,
                days: 1,
                lat: day.lat,
                lng: day.lng,
                thumbnailUrl: trip.heroAsset,
                apiDestinationId: day.apiDestinationId,
                islandGroup: _inferIslandGroupFromCoords(day.lat, day.lng),
              );
          extracted.add(item);
          byId[item.id] = item;
        }
        continue;
      }

      for (final stop in candidateStops) {
        final apiId = stop.destinationId ??
            (candidateStops.length == 1 ? day.apiDestinationId : null);
        final key = apiId != null
            ? 'api_$apiId'
            : '${stop.title.trim().toLowerCase()}_${stop.lat.toStringAsFixed(3)}_${stop.lng.toStringAsFixed(3)}';
        if (!seenKeys.add(key)) continue;
        final catalogMatch = apiId != null ? _tripsById['api_$apiId'] : null;
        final item = catalogMatch ??
            ExploreTrip(
              locale: _locale,
              id: key,
              title: stop.title,
              days: 1,
              lat: stop.lat,
              lng: stop.lng,
              thumbnailUrl: trip.heroAsset,
              tag: stop.category,
              apiDestinationId: apiId,
              description: stop.description,
              estimatedCostPhp: stop.costEstimateUsd * (_currencyRates['PHP'] ?? 57.0),
              islandGroup: stop.islandGroup ??
                  _inferIslandGroupFromCoords(stop.lat, stop.lng),
              stayDurationType: stop.stayDurationType,
            );
        extracted.add(item);
        byId[item.id] = item;
      }
    }

    final inputs = [
      for (final s in extracted) _exploreTripToRouteStop(s),
    ];
    return (stops: extracted, inputs: inputs, byInputId: byId);
  }

  List<Map<String, dynamic>> _serializeItineraryDays(
    List<ItineraryDay> days,
    double phpRate,
  ) {
    return [
      for (final d in days)
        {
          'day_number': d.dayNumber,
          'title': d.cityTitle,
          'summary': d.summary,
          'activities': [
            for (int i = 0; i < d.stops.length; i++)
              {
                'activity_order': i + 1,
                'time': d.stops[i].time,
                'title': d.stops[i].title,
                'description': d.stops[i].description,
                if ((d.stops[i].destinationId ?? d.apiDestinationId) != null)
                  'destination_id': d.stops[i].destinationId ?? d.apiDestinationId,
                'estimated_cost':
                    (d.stops[i].costEstimateUsd * phpRate).toStringAsFixed(2),
              },
          ],
        },
    ];
  }

  List<ItineraryDay> _parseCloudItineraryDays(dynamic raw, double phpRate) {
    if (raw is! List) return const [];
    final days = <ItineraryDay>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final dayNum = (item['day_number'] as num?)?.toInt() ?? (days.length + 1);
      final title = (item['title'] ?? 'Day $dayNum').toString();
      final summary = (item['summary'] ?? '').toString();
      final rawActs = item['activities'] as List<dynamic>? ?? const [];
      final stops = <ItineraryStop>[];
      int? dayDestId;
      double? dayLat;
      double? dayLng;
      for (final act in rawActs) {
        if (act is! Map) continue;
        final dId = (act['destination_id'] as num?)?.toInt();
        dayDestId ??= dId;
        ExploreTrip? match;
        if (dId != null) {
          match = _tripsById['api_$dId'];
          if (match == null) {
            for (final exp in _allTrips) {
              if (exp.apiDestinationId == dId) {
                match = exp;
                break;
              }
            }
          }
        }
        final actLat = (act['lat'] as num?)?.toDouble();
        final actLng = (act['lng'] as num?)?.toDouble();
        final stopLat = actLat ?? match?.lat ?? MapboxService.davaoCenterLat;
        final stopLng = actLng ?? match?.lng ?? MapboxService.davaoCenterLng;
        dayLat ??= actLat ?? match?.lat;
        dayLng ??= actLng ?? match?.lng;
        final costPhp =
            double.tryParse((act['estimated_cost'] ?? '0').toString()) ?? 0.0;
        final actCategory = act['category']?.toString().trim();
        final rawActTime = act['time']?.toString().trim();
        stops.add(
          ItineraryStop(
            time: (rawActTime != null && rawActTime.isNotEmpty)
                ? rawActTime
                : 'Time unconfirmed',
            title: (act['title'] ?? 'Activity').toString(),
            description: (act['description'] ?? '').toString(),
            category: (actCategory != null && actCategory.isNotEmpty)
                ? actCategory
                : (match?.tag ?? 'sightseeing'),
            costEstimateUsd: costPhp / phpRate,
            lat: stopLat,
            lng: stopLng,
            destinationId: dId,
            islandGroup: match?.islandGroup,
            stayDurationType: match?.stayDurationType,
            durationMinutes: (act['duration_minutes'] as num?)?.toInt(),
            notes: act['notes']?.toString(),
            whyThisFits: act['why_this_fits']?.toString(),
            localTip: act['local_tip']?.toString(),
            isPinned: act['is_pinned'] == true,
          ),
        );
      }
      days.add(
        ItineraryDay(
          dayNumber: dayNum,
          cityTitle: title,
          summary: summary,
          lat: dayLat ?? MapboxService.davaoCenterLat,
          lng: dayLng ?? MapboxService.davaoCenterLng,
          transportFromPrevious: dayNum > 1 ? TransportMode.car : null,
          transportDuration: dayNum > 1 ? 'Scenic transfer' : null,
          apiDestinationId: dayDestId,
          stops: stops,
        ),
      );
    }
    return days;
  }

  ExploreTrip? getTripById(String id) => _tripsById[id];

  List<ExploreTrip> tripsForSection(DiscoverySection section) {
    final result = <ExploreTrip>[];
    for (final item in section.items) {
      final trip = _tripsById[item.tripId];
      if (trip != null) {
        final hasTag = trip.tag != null && trip.tag!.trim().isNotEmpty;
        result.add(hasTag ? trip : trip.copyWith(tag: item.tag));
      }
    }
    return result;
  }

  Future<void> _loadBackdrops() async {
    try {
      final raw =
          await rootBundle.loadString('assets/home_backdrops/manifest.json');
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final items = data['items'] as List<dynamic>? ?? const [];
      _backdrops = items
          .whereType<Map<String, dynamic>>()
          .map(BackdropItem.fromJson)
          .toList();
    } catch (e) {
      debugPrint('Failed to load backdrops: $e');
    }
  }

  Future<void> _loadOnboarding() async {
    // Onboarding flow is driven natively by Lakbay UI & live Davao catalog.
    _onboardingSteps = const [];
  }

  Map<String, dynamic>? _rawDiscoveryData;

  /// One-time migration moving legacy bundled combo IDs in favorites onto
  /// their lead single-place ID (or dropping dead IDs) while keeping saved trips.
  void _migrateLegacyFavoriteComboIds() {
    if (_legacyFavoritesMigrated || _bucketListTripIds.isEmpty) {
      if (!_legacyFavoritesMigrated) {
        _legacyFavoritesMigrated = true;
      }
      return;
    }

    final routeById = {for (final r in _suggestedRoutes) r.id: r};
    final migrated = <String>{};
    var changed = false;
    for (final id in _bucketListTripIds) {
      if (_tripsById.containsKey(id)) {
        migrated.add(id);
        continue;
      }
      changed = true;
      final legacyRoute = routeById[id];
      if (legacyRoute != null) {
        final lead = legacyRoute.destinationIds
            .where((destId) => _tripsById.containsKey(destId))
            .firstOrNull;
        if (lead != null) {
          migrated.add(lead);
        }
      }
    }
    _bucketListTripIds
      ..clear()
      ..addAll(migrated);
    _legacyFavoritesMigrated = true;
    if (changed || _prefs != null) {
      _scheduleSaveState();
    }
  }

  Future<void> _loadExploreTripsAndSections() async {
    try {
      final csvRaw = await rootBundle.loadString('assets/data/places.csv');
      final lines = const LineSplitter().convert(csvRaw);
      final parsed = <ExploreTrip>[];
      _tripsById.clear();
      for (int i = 1; i < lines.length; i++) {
        final row = _parseCsvRow(lines[i]);
        if (row.length >= 9) {
          final id = row[0].trim();
          final name = row[1].trim();
          final district = row[2].trim();
          final category = row[3].trim();
          final lat = double.tryParse(row[4].trim());
          final lng = double.tryParse(row[5].trim());
          final islandGroup = row[6].trim().toLowerCase();
          final stayDuration = row[7].trim();
          final thumbnail = row[8].trim();
          if (id.isEmpty || name.isEmpty || lat == null || lng == null) {
            continue;
          }
          final destId = id.startsWith('api_')
              ? int.tryParse(id.replaceFirst('api_', ''))
              : int.tryParse(id);
          final place = ExploreTrip(
            locale: 'en',
            id: id,
            title: name,
            days: 1,
            lat: lat,
            lng: lng,
            thumbnailUrl: thumbnail,
            tag: category.isNotEmpty ? category : 'Place',
            apiDestinationId: destId,
            district: district.isNotEmpty ? district : null,
            islandGroup: islandGroup.isNotEmpty ? islandGroup : null,
            stayDurationType: normalizeStayDurationType(
              stayDuration,
              category: category,
            ),
          );
          parsed.add(place);
          _tripsById[place.id] = place;
        }
      }
      _allTrips = parsed;

      final routesRaw =
          await rootBundle.loadString('assets/data/suggested_routes.json');
      final routesList = jsonDecode(routesRaw) as List<dynamic>? ?? const [];
      _suggestedRoutes = routesList
          .whereType<Map<String, dynamic>>()
          .map(SuggestedRoute.fromJson)
          .toList();

      final discRaw =
          await rootBundle.loadString('assets/data/discovery_sections.json');
      _rawDiscoveryData = jsonDecode(discRaw) as Map<String, dynamic>;
      _rebuildLocaleSections();
    } catch (e) {
      debugPrint('Failed to load explore places: $e');
    }
  }

  void _rebuildLocaleSections() {
    if (_rawDiscoveryData == null) return;
    final localesMap =
        _rawDiscoveryData!['locales'] as Map<String, dynamic>? ?? const {};
    final activeLocaleKey = localesMap.containsKey(_locale) ? _locale : 'en';
    final localeObj =
        localesMap[activeLocaleKey] as Map<String, dynamic>? ?? const {};

    final heroObj = localeObj['hero'] as Map<String, dynamic>?;
    if (heroObj != null) {
      final heroId = heroObj['tripId'] as String? ?? '';
      final heroTag = heroObj['tag'] as String? ?? 'DAVAO SIGNATURE';
      final found = _tripsById[heroId];
      if (found != null) {
        _heroTrip = found.copyWith(tag: heroTag);
      }
    }
    if (_heroTrip == null && _allTrips.isNotEmpty) {
      _heroTrip = _allTrips.first.copyWith(tag: 'DAVAO SIGNATURE');
    }

    final rawSections = localeObj['sections'] as List<dynamic>? ?? const [];
    _discoverySections = rawSections
        .whereType<Map<String, dynamic>>()
        .map(DiscoverySection.fromJson)
        .toList();
  }

  Future<void> _loadDavaoEncyclopedia() async {
    try {
      final shortRaw =
          await rootBundle.loadString('assets/data/short_descriptions.json');
      final longRaw =
          await rootBundle.loadString('assets/data/descriptions.json');

      final shortList = (jsonDecode(shortRaw) as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .map(CityDescription.fromJson)
          .toList();

      final longMap = <String, String>{};
      for (final item in (jsonDecode(longRaw) as List<dynamic>)
          .whereType<Map<String, dynamic>>()) {
        final city = item['city'] as String? ?? '';
        final desc = item['description'] as String? ?? '';
        if (city.isNotEmpty) {
          longMap[city.toLowerCase()] = desc;
        }
      }

      _cityDescriptions = [
        for (int i = 0; i < shortList.length; i++)
          shortList[i].copyWith(
            longDescription:
                longMap[shortList[i].city.toLowerCase()] ?? shortList[i].description,
          ),
      ];
    } catch (e) {
      debugPrint('Failed to load Davao encyclopedia: $e');
    }
  }

  List<String> _parseCsvRow(String line) {
    final result = <String>[];
    final buffer = StringBuffer();
    bool inQuotes = false;
    for (int i = 0; i < line.length; i++) {
      final char = line[i];
      if (char == '"') {
        inQuotes = !inQuotes;
      } else if (char == ',' && !inQuotes) {
        result.add(buffer.toString());
        buffer.clear();
      } else {
        buffer.write(char);
      }
    }
    result.add(buffer.toString());
    return result;
  }

  void _seedInitialTripsAndChat() {
    // A new traveler starts with an empty chat: no sample trips, no sample
    // conversations and no canned welcome. Older installs may still hold the
    // sample chats this method used to create; drop them.
    const legacySampleChatIds = {
      'chat_today_samal',
      'chat_yest_davao',
      'chat_yest_mati',
    };
    final hadSamples =
        _chatSessions.any((chat) => legacySampleChatIds.contains(chat.id));
    _chatSessions.removeWhere((chat) => legacySampleChatIds.contains(chat.id));
    if (_chatSessions.isEmpty) {
      _chatSessions.add(
        ChatSession(
          id: 'chat_new',
          title: 'New Trip',
          groupLabel: 'Today',
          isTrip: false,
          createdAt: DateTime.now(),
          messages: const [],
        ),
      );
      _activeChatId = 'chat_new';
    } else if (hadSamples ||
        !_chatSessions.any((chat) => chat.id == _activeChatId)) {
      _activeChatId = _chatSessions.first.id;
      _chatMessages
        ..clear()
        ..addAll(_chatSessions.first.messages);
    }
  }

  void _syncActiveSession({String? titleHint, bool hasTrip = false}) {
    final idx = _chatSessions.indexWhere((s) => s.id == _activeChatId);
    if (idx < 0) return;
    final current = _chatSessions[idx];
    final nextTitle = (current.title == 'New Trip' && titleHint != null && titleHint.trim().isNotEmpty)
        ? titleHint.trim()
        : current.title;
    _chatSessions[idx] = ChatSession(
      id: current.id,
      title: nextTitle,
      groupLabel: current.groupLabel,
      isTrip: current.isTrip || hasTrip,
      createdAt: current.createdAt,
      messages: List<ChatMessage>.from(_chatMessages),
    );
  }

  /// Turns of history sent to the server chat (its limit is 12).
  static const int _serverChatHistoryTurns = 12;

  /// History text without UI footers, within the server's 2000-char limit.
  static String _chatHistoryText(String text) {
    final cleaned = text
        .replaceAll(RegExp(r'\n*_Powered by Lakbay\+[^_]*_\s*$'), '')
        .trim();
    return cleaned.length > 2000 ? cleaned.substring(0, 2000) : cleaned;
  }

  /// The planning state sent with every chat message: only what the traveler
  /// gave or picked. Nothing is assumed (no party size, days or budget).
  Map<String, dynamic> _ensurePlanningState() {
    return _planningState ??= {
      if (hasOrigin)
        'origin': {
          if (resolvedOriginLabel != null) 'label': resolvedOriginLabel,
          if (originLat != null && originLng != null) 'lat': originLat,
          if (originLat != null && originLng != null) 'lng': originLng,
        },
      'destination_ids': <int>[],
      // The traveler's chosen preference groups (from the catalog), if any.
      if (selectedVibes.isNotEmpty) 'interests': selectedVibes.toList(),
    };
  }

  /// A card's "+ Add" in the chat: toggles the place in the trip tray and
  /// tells the AI planner about it, so the itinerary is built from the
  /// traveler's own picks.
  /// Returns false when the pick limit is reached and nothing was added.
  bool toggleChatPick(ExploreTrip place) {
    if (!isInTripBuilder(place.id) && chatPickCount >= maxChatPicks) {
      return false;
    }
    toggleTripBuilderStop(place);
    final state = _ensurePlanningState();
    state['destination_ids'] = [
      for (final stop in _tripBuilderStops)
        if (stop.apiDestinationId != null) stop.apiDestinationId!,
    ];
    _planningRevision++;
    return true;
  }

  /// The planner accepts at most this many places in one plan.
  static const int maxChatPicks = 10;

  /// Places the traveler has picked in the chat (the ones the plan uses).
  int get chatPickCount =>
      _tripBuilderStops.where((s) => s.apiDestinationId != null).length;

  /// Answers one of the AI's detail questions with a button tap. The answer
  /// is saved in the planning state and also sent as a normal message so the
  /// conversation reads naturally.
  Future<void> answerChatDetail(
    String field,
    Object? value,
    String label, {
    bool isOnboarding = false,
  }) async {
    final state = _ensurePlanningState();
    if (value == null) {
      state.remove(field);
    } else {
      state[field] = value;
    }
    _planningRevision++;
    await sendChatMessage(label, isOnboarding: isOnboarding);
  }

  /// Saves the "what matters most" order (up to 3, most important first), or
  /// records that the traveler skipped the question.
  Future<void> answerChatPriorities(
    List<String> order,
    String label, {
    bool isOnboarding = false,
  }) async {
    if (order.isEmpty) {
      _prioritySkipped = true;
      notifyListeners();
      return;
    }
    await answerChatDetail(
      'priority_order',
      order.take(3).toList(),
      label,
      isOnboarding: isOnboarding,
    );
  }

  bool _prioritySkipped = false;
  bool _pendingItineraryIntent = false;
  bool _preflightCostConfirmed = false;
  bool get preflightCostConfirmed => _preflightCostConfirmed;

  int? _locationPromptDismissedUntilMs;
  int? _notificationPromptDismissedUntilMs;

  bool get canPromptLocationPermission {
    final until = _locationPromptDismissedUntilMs;
    if (until == null) return true;
    return DateTime.now().millisecondsSinceEpoch >= until;
  }

  bool get canPromptNotificationPermission {
    final until = _notificationPromptDismissedUntilMs;
    if (until == null) return true;
    return DateTime.now().millisecondsSinceEpoch >= until;
  }

  void dismissLocationPermissionPrompt({
    Duration cooldown = const Duration(days: 3),
  }) {
    _locationPromptDismissedUntilMs =
        DateTime.now().add(cooldown).millisecondsSinceEpoch;
    _scheduleSaveState();
    notifyListeners();
  }

  void dismissNotificationPermissionPrompt({
    Duration cooldown = const Duration(days: 3),
  }) {
    _notificationPromptDismissedUntilMs =
        DateTime.now().add(cooldown).millisecondsSinceEpoch;
    _scheduleSaveState();
    notifyListeners();
  }

  void resetPermissionPromptCooldowns() {
    _locationPromptDismissedUntilMs = null;
    _notificationPromptDismissedUntilMs = null;
    _scheduleSaveState();
    notifyListeners();
  }

  /// True once picks, day count, traveler count, and whole-trip budget exist.
  bool get hasCorePlanningSlots {
    final state = _planningState;
    if (chatPickCount <= 0 || state == null) return false;
    final daysCount = ((state['day_count'] ?? state['duration_days']) as num?)?.toInt();
    final travelerCount = (state['traveler_count'] as num?)?.toInt();
    final budgetPhp = computeWholeTripBudgetPhp(state);
    return daysCount != null &&
        travelerCount != null &&
        budgetPhp != null &&
        budgetPhp > 0;
  }

  /// True when unconfirmed logistics (round-trip, road mode, budget scope)
  /// should be resolved on `TripPreflightSheet` before generating.
  bool get needsTripPreflight {
    if (!hasCorePlanningSlots) return false;
    final state = _planningState!;
    return state['return_to_origin'] == null ||
        state['route_preferences'] == null ||
        !_preflightCostConfirmed;
  }

  /// Applies verified preflight logistics and cost-scope choices prior to
  /// calling `/planning/timeline` or AI generation.
  void applyPreflightChoices({
    required bool returnToOrigin,
    required String travelMode,
    required bool optimizeOrder,
    required String departureTime,
    required String pace,
    DateTime? startDate,
    required bool attractionsOnlyBudget,
    double foodAllowancePhp = 0,
    double transportAllowancePhp = 0,
  }) {
    final state = _ensurePlanningState();
    final daysCount =
        ((state['day_count'] ?? state['duration_days']) as num?)?.toInt() ?? 1;
    state['destination_ids'] = [
      for (final stop in _tripBuilderStops)
        if (stop.apiDestinationId != null) stop.apiDestinationId!,
    ];
    state['return_to_origin'] = returnToOrigin;
    state['night_count'] = daysCount > 1 ? daysCount - 1 : 0;
    state['departure_time'] = departureTime;
    state['pace'] = pace;
    state['route_preferences'] = {
      'optimize_order': optimizeOrder,
      'road_access_confirmed': true,
      'travel_mode': travelMode,
    };
    state['selected_transport_option_ids'] = travelMode == 'driving'
        ? <String>['mode:personal_vehicle']
        : <String>[];
    state['cost_allowances'] = <Map<String, dynamic>>[
      {
        'category': 'food',
        'amount': attractionsOnlyBudget
            ? '0.00'
            : foodAllowancePhp.clamp(0, 999999).toStringAsFixed(2),
      },
      {
        'category': 'transportation',
        'amount': attractionsOnlyBudget
            ? '0.00'
            : transportAllowancePhp.clamp(0, 999999).toStringAsFixed(2),
      },
    ];
    if (startDate != null) {
      final utc = DateTime.utc(startDate.year, startDate.month, startDate.day);
      final iso =
          '${utc.year.toString().padLeft(4, '0')}-${utc.month.toString().padLeft(2, '0')}-${utc.day.toString().padLeft(2, '0')}';
      state['travel_start_date'] = iso;
    }
    setPreferredTravelMode(travelMode);
    setBuilderPace(TripPace.fromKey(pace));
    _preflightCostConfirmed = true;
    _planningRevision++;
    _scheduleSaveState();
    notifyListeners();
  }

  static String _normalizeAiTypography(String text) =>
      text.replaceAll('\u2011', '-').replaceAll('\u202f', ' ');

  /// Exposes current stateless planning state (read-only view for UI previews).
  Map<String, dynamic> get planningStateView =>
      Map<String, dynamic>.unmodifiable(_planningState ?? const {});

  /// Refreshes origin coordinates inside [_planningState] (e.g. after onboarding location step).
  void syncOriginIntoPlanningState() {
    final state = _ensurePlanningState();
    if (hasOrigin) {
      state['origin'] = {
        if (resolvedOriginLabel != null) 'label': resolvedOriginLabel,
        if (originLat != null && originLng != null) 'lat': originLat,
        if (originLat != null && originLng != null) 'lng': originLng,
      };
    } else {
      state.remove('origin');
    }
    notifyListeners();
  }

  /// Current whole-trip budget from planning state, if set.
  double? get planningWholeTripBudgetPhp =>
      computeWholeTripBudgetPhp(_planningState);

  /// Converts `total_budget` + `budget_scope` in [state] to whole-trip PHP
  /// so `/ai/itineraries/generate` never sees a per-person amount as total.
  static double? computeWholeTripBudgetPhp(Map<String, dynamic>? state) {
    final raw = double.tryParse((state?['total_budget'] ?? '').toString());
    if (raw == null || raw <= 0) return null;
    if (state?['budget_scope']?.toString() == 'per_person') {
      final travelers = (state?['traveler_count'] as num?)?.toInt();
      if (travelers == null || travelers <= 0) return null;
      return ((raw * travelers) * 100).roundToDouble() / 100;
    }
    return (raw * 100).roundToDouble() / 100;
  }

  /// Raises the planning state budget and immediately retries itinerary planning.
  Future<void> raisePlanningBudgetAndRetry(double newWholeTripBudgetPhp) async {
    final state = _ensurePlanningState();
    state['total_budget'] = newWholeTripBudgetPhp.toStringAsFixed(2);
    state['budget_scope'] = 'whole_trip';
    _planningRevision++;
    _scheduleSaveState();
    notifyListeners();
    await planWithPicks();
  }

  /// Removes a picked stop and retries itinerary planning with remaining picks.
  Future<void> removePickAndRetry(ExploreTrip place) async {
    if (isInTripBuilder(place.id)) {
      toggleChatPick(place);
    }
    notifyListeners();
    if (chatPickCount > 0) {
      await planWithPicks();
    }
  }

  Future<List<AiItineraryOptionDraft>> _buildCatalogDraftOptionsForPicks({
    required List<int> destinationIds,
    required int dayCount,
    required int travelerCount,
    double? budgetPhp,
    String? city,
    String? query,
  }) async {
    if (apiCatalog.isConfigured) {
      final draftRes = await apiCatalog.buildPlanningDraft(
        isSignedIn ? _authSession!.accessToken : null,
        planningState: {
          ...?_planningState,
          if (destinationIds.isNotEmpty) 'destination_ids': destinationIds,
          'day_count': dayCount,
          'traveler_count': travelerCount,
          if (budgetPhp != null && budgetPhp > 0)
            'total_budget': budgetPhp.toStringAsFixed(2),
        },
        inputRevision: _planningRevision,
        city: city,
        query: query,
      );
      if (draftRes != null && draftRes.options.isNotEmpty) {
        return [
          for (final rawOpt in draftRes.options)
            _parseBackendAiOption(
              rawOpt,
              fallbackDestinationIds: destinationIds,
              isCatalogFallback: true,
            ),
        ];
      }
    }

    // Offline / server-down catalog builder from cached or bundled catalog.
    final matched = <ExploreTrip>[];
    final seenMatchedIds = <String>{};
    final idSet = destinationIds.toSet();
    for (final place in [..._allTrips, ..._tripBuilderStops]) {
      if (place.apiDestinationId != null &&
          idSet.contains(place.apiDestinationId) &&
          seenMatchedIds.add(place.id)) {
        matched.add(place);
      }
    }
    if (matched.isEmpty && destinationIds.isEmpty) {
      matched.addAll(_tripBuilderStops);
    }
    if (matched.isEmpty && (city != null || query != null)) {
      final needle = (city ?? query ?? '').trim().toLowerCase();
      if (needle.isNotEmpty) {
        for (final place in _allTrips) {
          final hay =
              '${place.regionName} ${place.title} ${place.tag}'.toLowerCase();
          if (hay.contains(needle)) {
            matched.add(place);
          }
          if (matched.length >= 5) break;
        }
      }
    }
    if (matched.isEmpty) return const [];

    final savedStops = List<ExploreTrip>.from(_tripBuilderStops);
    final savedOptional = Set<String>.from(_builderOptionalStopIds);
    final savedLocked = _builderLockedFirstStopId;
    try {
      _tripBuilderStops
        ..clear()
        ..addAll(matched);
      _builderOptionalStopIds.clear();
      _builderLockedFirstStopId = null;
      final offlineTrip = (await buildMultiStopExploreTrip(
        daysCount: dayCount,
        travelers: travelerCount,
        refineWithBackend: false,
      ))
          .copyWith(
        isCatalogFallback: true,
        expertName: 'Lakbay Catalog Planner (No AI)',
      );
      return [
        AiItineraryOptionDraft(
          optionNumber: 1,
          title: offlineTrip.title,
          summary:
              "Built from Lakbay's catalog, without AI (${matched.length} ${matched.length == 1 ? 'place' : 'places'}).",
          estimatedTotalCostPhp:
              offlineTrip.backendEstimatedCostPhp ?? 0.0,
          isOverBudget: budgetPhp != null &&
              budgetPhp > 0 &&
              (offlineTrip.backendEstimatedCostPhp ?? 0.0) > budgetPhp,
          isCatalogFallback: true,
          sourceLabel: "Built from Lakbay's catalog, without AI",
          trip: offlineTrip,
        ),
      ];
    } finally {
      _tripBuilderStops
        ..clear()
        ..addAll(savedStops);
      _builderOptionalStopIds
        ..clear()
        ..addAll(savedOptional);
      _builderLockedFirstStopId = savedLocked;
    }
  }

  /// Maps calculated backend [RoadRouteResult] totals and per-leg timings onto
  /// [trip]'s stops and day transfer headers so Chat, Timeline, and Trip Detail
  /// agree on one source of truth.
  ItineraryTrip applyRouteToTrip(
    ItineraryTrip trip,
    BackendRouteResult route, {
    String? travelMode,
  }) {
    final legs = route is RoadRouteResult ? route.legs : const <RoadRouteLeg>[];
    final usedLegIdx = <int>{};

    RoadRouteLeg? matchLegForStop(ItineraryStop stop, int? prevDestId) {
      if (legs.isEmpty) return null;
      final destId = stop.destinationId;
      if (destId != null) {
        if (prevDestId != null) {
          for (var i = 0; i < legs.length; i++) {
            if (usedLegIdx.contains(i)) continue;
            if (legs[i].fromDestinationId == prevDestId &&
                legs[i].toDestinationId == destId) {
              usedLegIdx.add(i);
              return legs[i];
            }
          }
        }
        for (var i = 0; i < legs.length; i++) {
          if (usedLegIdx.contains(i)) continue;
          if (legs[i].toDestinationId == destId) {
            usedLegIdx.add(i);
            return legs[i];
          }
        }
      }
      final stopNorm = stop.title.trim().toLowerCase();
      for (var i = 0; i < legs.length; i++) {
        if (usedLegIdx.contains(i)) continue;
        final toNorm = legs[i].toName.trim().toLowerCase();
        if (toNorm.isNotEmpty &&
            (stopNorm.contains(toNorm) || toNorm.contains(stopNorm))) {
          usedLegIdx.add(i);
          return legs[i];
        }
      }
      return null;
    }

    int? prevDestId;
    var updatedDays = trip.days;
    if (legs.isNotEmpty) {
      updatedDays = <ItineraryDay>[];
      for (final day in trip.days) {
        if (day.isContinuationDay) {
          updatedDays.add(day);
          continue;
        }
        final updatedStops = <ItineraryStop>[];
        RoadRouteLeg? dayIncomingLeg;
        for (final stop in day.stops) {
          if (stop.category == 'stay') {
            updatedStops.add(stop);
            continue;
          }
          final leg = matchLegForStop(stop, prevDestId);
          if (stop.destinationId != null) {
            prevDestId = stop.destinationId;
          }
          if (leg != null) {
            dayIncomingLeg ??= leg;
            final isSea = stop.isSeaCrossingFromPrev;
            updatedStops.add(
              stop.copyWith(
                travelFromPrevMinutes: leg.durationMinutes > 0
                    ? leg.durationMinutes
                    : stop.travelFromPrevMinutes,
                travelFromPrevKm: leg.distanceKm > 0
                    ? leg.distanceKm
                    : stop.travelFromPrevKm,
                travelFromPrevMode: isSea
                    ? TransportMode.ferry
                    : (travelMode == 'public_transport'
                        ? TransportMode.bus
                        : TransportMode.car),
              ),
            );
          } else {
            updatedStops.add(stop);
          }
        }
        String? nextTransportDuration = day.transportDuration;
        if (day.dayNumber > 1 &&
            dayIncomingLeg != null &&
            dayIncomingLeg.durationMinutes > 0) {
          final dur = _formatDurationMinutes(dayIncomingLeg.durationMinutes);
          nextTransportDuration = dayIncomingLeg.distanceKm > 0
              ? '$dur · ${dayIncomingLeg.distanceKm.toStringAsFixed(1)} km'
              : dur;
        }
        updatedDays.add(
          day.copyWith(
            stops: updatedStops,
            transportDuration: nextTransportDuration,
          ),
        );
      }
    }

    return trip.copyWith(
      days: updatedDays,
      preferredTravelMode: travelMode ?? trip.preferredTravelMode,
      routeDurationMinutes: route.totalDurationMinutes > 0
          ? route.totalDurationMinutes
          : trip.routeDurationMinutes,
      routeDistanceKm: route.totalDistanceKm > 0
          ? route.totalDistanceKm
          : trip.routeDistanceKm,
      routeSegments: route.segments.isNotEmpty
          ? route.segments
          : trip.routeSegments,
      seaCrossings: route.seaCrossings.isNotEmpty
          ? route.seaCrossings
          : trip.seaCrossings,
      routeWarnings: route.warnings.isNotEmpty
          ? route.warnings
          : trip.routeWarnings,
    );
  }

  Future<ItineraryTrip> _enrichTripWeatherAndRoute(ItineraryTrip trip) async {
    final mode = trip.preferredTravelMode ?? activePlanningTravelMode ?? preferredTravelMode;
    final liveFuture = loadLiveDetailsForTrip(trip);
    final routeFuture = trip.effectiveBackendDestinationIds.isNotEmpty
        ? fetchRoadRouteForTrip(trip, travelMode: mode)
        : Future<RoadRouteResult?>.value(null);
    var enriched = await liveFuture;
    final route = await routeFuture;
    if (route != null) {
      enriched = applyRouteToTrip(enriched, route, travelMode: mode);
    }
    return enriched;
  }

  Future<void> _enrichSavedTripInBackground(ItineraryTrip trip) async {
    try {
      final enriched = await _enrichTripWeatherAndRoute(trip);
      final idx = _savedTrips.indexWhere((t) => t.id == trip.id);
      if (idx >= 0) {
        _savedTrips[idx] = enriched;
        _scheduleSaveState();
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _enrichChatMessageTripsInBackground(
    String messageId,
    ItineraryTrip primaryTrip, {
    List<AiItineraryOptionDraft> options = const [],
  }) async {
    if (!apiCatalog.isConfigured) return;
    try {
      final enrichedPrimary = await _enrichTripWeatherAndRoute(primaryTrip);
      List<AiItineraryOptionDraft>? nextOptions;
      if (options.isNotEmpty) {
        nextOptions = [
          for (var i = 0; i < options.length; i++)
            i == 0
                ? options[i].copyWith(trip: enrichedPrimary)
                : options[i].copyWith(
                    trip: await _enrichTripWeatherAndRoute(options[i].trip),
                  ),
        ];
      }
      final msgIdx = _chatMessages.indexWhere((m) => m.id == messageId);
      if (msgIdx < 0) return;
      final existing = _chatMessages[msgIdx];
      _chatMessages[msgIdx] = existing.copyWith(
        attachedTrip: existing.attachedTrip != null ? enrichedPrimary : null,
        aiOptions: nextOptions,
      );
      final savedIdx = _savedTrips.indexWhere((t) => t.id == primaryTrip.id);
      if (savedIdx >= 0) {
        _savedTrips[savedIdx] = enrichedPrimary;
      }
      _scheduleSaveState();
      notifyListeners();
    } catch (_) {}
  }

  /// Asks Lakbay AI to refine or replace a catalog-built trip with richer guidance.
  Future<ItineraryTrip?> improveCatalogTripWithAi(ItineraryTrip trip) async {
    final destIds = trip.effectiveBackendDestinationIds;
    if (isSignedIn && apiCatalog.isConfigured && destIds.isNotEmpty) {
      final refined = await refineTripWithAi(
        trip,
        'Keep these catalog destinations and improve daily flow, timing, and local tips.',
      );
      if (refined != null) {
        return refined.copyWith(isCatalogFallback: false);
      }
    }
    final stopNames = trip.days
        .expand((d) => d.stops)
        .map((s) => s.title)
        .toSet()
        .take(5)
        .join(', ');
    await planInChat(
      'Improve my ${trip.daysCount}-day ${trip.title} itinerary including $stopNames.',
    );
    return null;
  }

  /// The sentence under a timeline: what the checks found, in counts, never "verified".
  @visibleForTesting
  static String timelineSummary(
    TimelineData t,
    List<int> unavailable, {
    int? requestedDays,
  }) {
    final failed = t.count('failed');
    final cannot = t.count('cannot_verify');
    final planned = t.days.length;
    final parts = <String>[
      // Never change the length of the trip silently: say what was asked for.
      if (requestedDays != null && planned > 0 && planned < requestedDays)
        'You asked for $requestedDays days, but these places fill $planned. '
            'Add more places if you want the extra '
            '${requestedDays - planned == 1 ? 'day' : 'days'} planned.',
      if (unavailable.isNotEmpty)
        '${unavailable.length} of your places ${unavailable.length == 1 ? 'is' : 'are'} no longer available.',
      if (t.conflicts.isNotEmpty)
        'Some places do not fit yet: see the problems below and choose what to change.'
      else if (failed > 0)
        '$failed ${failed == 1 ? 'check needs' : 'checks need'} attention.'
      else
        'No conflicts found in the details we have.',
      if (cannot > 0)
        '$cannot ${cannot == 1 ? 'detail' : 'details'} could not be confirmed, so those times are provisional.',
    ];
    return 'Here is your itinerary. ${parts.join(' ')}';
  }

  /// The timeline in the shape the trip builder already reads, so opening and saving a
  /// trip from the chat keep working. Only costs the server knows are included.
  Map<String, dynamic> _timelineAsOption(TimelineData t, int travelerCount) {
    double itemCost(TimelineItem item) {
      var total = 0.0;
      for (final c in item.costs) {
        if (c.amount == null || c.includedIn != null) continue;
        total += c.scope == 'per_person' ? c.amount! * travelerCount : c.amount!;
      }
      return total;
    }

    String dayAreaLabel(TimelineDay day) {
      for (final item in day.items) {
        if (item.kind != 'visit' || item.destinationId == null) continue;
        for (final exp in _allTrips) {
          if (exp.apiDestinationId == item.destinationId) {
            final area = exp.municipalityLabel.trim();
            if (area.isNotEmpty) return area;
          }
        }
      }
      return '';
    }

    var totalRouteMins = 0;
    final serializedDays = <Map<String, dynamic>>[];
    for (final day in t.days) {
      var pendingTransitMin = 0;
      String? pendingLegBasis;
      var dayTransitTotal = 0;
      final acts = <Map<String, dynamic>>[];
      for (final item in day.items) {
        if (item.kind == 'travel') {
          final mins = item.travel?.minutes ?? item.durationMinutes ?? 0;
          if (mins > 0) {
            pendingTransitMin += mins;
            dayTransitTotal += mins;
            totalRouteMins += mins;
          }
          if (item.travel?.basis != null && item.travel!.basis.isNotEmpty) {
            pendingLegBasis = item.travel!.basis;
          }
          continue;
        }
        if (item.kind == 'depart' &&
            item.travel?.minutes != null &&
            item.travel!.minutes! > 0) {
          pendingTransitMin += item.travel!.minutes!;
          dayTransitTotal += item.travel!.minutes!;
          totalRouteMins += item.travel!.minutes!;
          pendingLegBasis ??= item.travel!.basis;
          continue;
        }
        if (item.kind != 'visit') continue;
        final cleanStart = (item.startsAt ?? '').trim();
        acts.add({
          if (cleanStart.isNotEmpty)
            'time': cleanStart.length >= 5
                ? cleanStart.substring(0, 5)
                : cleanStart,
          'time_basis': item.timeBasis,
          'duration_basis': item.durationBasis,
          'leg_basis': ?pendingLegBasis,
          'title': item.label,
          'description': item.notes.join(' '),
          if (item.destinationId != null) 'destination_id': item.destinationId,
          if (item.durationMinutes != null) 'duration_minutes': item.durationMinutes,
          if (pendingTransitMin > 0) 'transit_buffer_minutes': pendingTransitMin,
          'estimated_cost': itemCost(item).toStringAsFixed(2),
        });
        pendingTransitMin = 0;
        pendingLegBasis = null;
      }
      serializedDays.add({
        'day': day.day,
        'title': dayAreaLabel(day),
        'summary': '',
        if (dayTransitTotal > 0) 'transit_minutes': dayTransitTotal,
        'activities': acts,
      });
    }

    final startDateIso = t.days.firstOrNull?.date ??
        activePlanningStartDate?.toIso8601String().split('T').first;
    final activeMode = activePlanningTravelMode ?? preferredTravelMode;
    final stopNames = <String>[];
    for (final day in t.days) {
      for (final item in day.items) {
        if (item.kind != 'visit') continue;
        final name = item.label.trim();
        if (name.isNotEmpty && !stopNames.contains(name)) {
          stopNames.add(name);
        }
      }
    }
    final firstArea =
        serializedDays.isNotEmpty ? (serializedDays.first['title']?.toString().trim() ?? '') : '';
    final tripTitle = switch (stopNames.length) {
      0 => t.days.length <= 1 ? 'Your Davao Itinerary' : '${t.days.length}-Day Davao Plan',
      1 => t.days.length <= 1
          ? '${stopNames.first} Day Trip'
          : '${t.days.length}-Day ${stopNames.first}',
      2 when t.days.length <= 1 => '${stopNames[0]} & ${stopNames[1]}',
      _ => '${t.days.length}-Day ${firstArea.isNotEmpty ? firstArea : stopNames.first} Plan',
    };

    return {
      'option_number': 1,
      'title': tripTitle,
      'traveler_count': travelerCount,
      if (startDateIso != null && startDateIso.isNotEmpty)
        'start_date': startDateIso,
      'travel_mode': activeMode,
      if (totalRouteMins > 0) 'route_duration_minutes': totalRouteMins,
      'summary': t.feasible
          ? 'Built from your picks in Lakbay\'s records.'
          : 'Some places do not fit yet.',
      'estimated_total_cost': t.budget.subtotal.toStringAsFixed(2),
      'is_over_budget': t.budget.fit == 'over_budget',
      'cost_source': 'timeline_deterministic',
      if (t.unverified.isNotEmpty) 'unverified': t.unverified,
      'days': serializedDays,
    };
  }

  void _addTimelineMessage(
    TimelineResult result, {
    required List<int> destinationIds,
    required int travelerCount,
    String? lead,
  }) {
    final timeline = result.timeline;
    final hasActivities =
        timeline.days.any((d) => d.items.any((i) => i.kind == 'visit'));
    ItineraryTrip? trip;
    if (hasActivities) {
      trip = _parseBackendAiOption(
        _timelineAsOption(timeline, travelerCount),
        fallbackDestinationIds: destinationIds,
      ).trip;
      // The budget the traveler stated belongs to the trip; without it the saved trip
      // says "Budget: Not set" and the account stores the estimate as its budget.
      final stated = timeline.budget.totalBudget ??
          computeWholeTripBudgetPhp(_planningState);
      if (stated != null && stated > 0) {
        trip = trip.copyWith(backendBudgetPhp: stated);
      }
    }
    final summary = timelineSummary(
      timeline,
      result.unavailableDestinationIds,
      requestedDays: (_planningState?['day_count'] as num?)?.toInt(),
    );
    _lastTimeline = timeline;
    if (trip != null && _planningState != null) {
      _timelineStateByTripId[trip.id] = Map<String, dynamic>.from(_planningState!);
    }
    final cleanLead = lead == null ? null : _normalizeAiTypography(lead);
    _pendingItineraryIntent = false;
    final messageId = 'ai_${DateTime.now().millisecondsSinceEpoch}';
    _chatMessages.add(
      ChatMessage(
        id: messageId,
        isUser: false,
        text: cleanLead == null ? summary : '$cleanLead $summary',
        timestamp: DateTime.now(),
        attachedTrip: trip,
        timeline: timeline,
      ),
    );
    _aiTypingStatus = null;
    _isAiTyping = false;
    _clearPendingAiRequest();
    _syncActiveSession(titleHint: trip?.title ?? 'Your itinerary', hasTrip: true);
    _scheduleSaveState();
    notifyListeners();
    _notifyAiCompletedIfAway(
      isItinerary: true,
      title: 'Your Lakbay itinerary is ready',
      body: trip?.title ?? 'Open Lakbay+ chat to view your timeline.',
    );
    if (trip != null) {
      unawaited(_enrichChatMessageTripsInBackground(messageId, trip));
    }
  }

  /// The latest timeline in this chat, for revising.
  TimelineData? _lastTimeline;
  TimelineData? get lastTimeline => _lastTimeline;

  /// The planning state each chat itinerary was built from, so saving the trip can also
  /// save its timeline (the server rebuilds it from this state).
  final Map<String, Map<String, dynamic>> _timelineStateByTripId = {};

  /// The saved trip the chat's latest timeline belongs to, once the traveler saved it.
  int? _timelineBackendTripId;
  int? get timelineBackendTripId => _timelineBackendTripId;

  Future<void> _saveLinkedTimeline(String localTripId, int cloudTripId) async {
    final state = _timelineStateByTripId[localTripId];
    final token = _authSession?.accessToken;
    if (state == null || token == null) return;
    _timelineBackendTripId = cloudTripId;
    await apiCatalog.saveTripTimeline(
      token,
      cloudTripId,
      planningState: state,
      pins: [for (final p in _lastTimeline?.pins ?? const <TimelinePin>[]) p.toJson()],
    );
    notifyListeners();
  }

  /// What to run again for an error message about a failed itinerary update (Revise or
  /// Restore), by message id. Kept in memory only: after a restart the message stays but
  /// has no button, and the traveler uses Revise again.
  final Map<String, Future<void> Function()> _failedUpdateRetries = {};

  bool canRetryUpdate(String messageId) =>
      _failedUpdateRetries.containsKey(messageId);

  /// Runs the failed update again. The button goes away first so a double tap cannot
  /// send it twice; a new failure adds its own message and button.
  Future<void> retryUpdate(String messageId) async {
    final action = _failedUpdateRetries.remove(messageId);
    if (action == null) return;
    notifyListeners();
    await action();
  }

  /// Restores an older saved revision: the server saves it again as the newest one, and
  /// the plan and the picks go back to what that revision was built from, so the next
  /// Revise starts from it. Nothing is lost: the log keeps every revision.
  Future<bool> restoreTimelineRevision(int revision) async {
    final tripId = _timelineBackendTripId;
    final token = _authSession?.accessToken;
    if (tripId == null || token == null) return false;
    final result = await apiCatalog.restoreTripTimelineRevision(token, tripId, revision);
    if (!result.ok) {
      final denied = result.errorCode == 'trip_permission_denied';
      final id = 'ai_${DateTime.now().millisecondsSinceEpoch}';
      // Not allowed is not worth retrying; anything else may work a moment later.
      if (!denied) _failedUpdateRetries[id] = () => restoreTimelineRevision(revision);
      _chatMessages.add(
        ChatMessage(
          id: id,
          isUser: false,
          text: denied
              ? 'Only the trip owner or an organizer can restore an earlier version. Your itinerary is unchanged.'
              : "I couldn't restore that version just now, so your itinerary is unchanged.",
          timestamp: DateTime.now(),
          isError: true,
        ),
      );
      notifyListeners();
      return false;
    }
    // Back to the state that revision was built from (empty values dropped, as the
    // planner treats a missing value as "not said").
    final state = <String, dynamic>{
      for (final e in result.state!.entries)
        if (e.value != null &&
            !(e.value is List && (e.value as List).isEmpty) &&
            !(e.value is Map && (e.value as Map).isEmpty))
          e.key: e.value,
    };
    _planningState = state;
    _planningRevision++;
    final ids = [
      for (final id in (state['destination_ids'] as List<dynamic>? ?? const []))
        if (id is num) id.toInt(),
    ];
    final missing = _syncChatPicksFromPlanningIds(ids);
    _addTimelineMessage(
      TimelineResult(timeline: result.timeline!, changes: result.changes),
      destinationIds: ids,
      travelerCount: (state['traveler_count'] as num?)?.toInt() ?? 1,
      lead: 'Restored revision $revision.'
          '${missing > 0 ? ' $missing of its places could not be put back in your picks, but the itinerary still lists them.' : ''}',
    );
    return true;
  }

  /// The saved revisions of the trip this chat's timeline belongs to, newest first.
  Future<List<TimelineRevisionSummary>?> loadTimelineHistory() async {
    final id = _timelineBackendTripId;
    final token = _authSession?.accessToken;
    if (id == null || token == null) return null;
    return apiCatalog.fetchTripTimelineHistory(token, id);
  }

  /// Applies the traveler's changes from the Revise sheet to the plan and rebuilds the
  /// timeline, listing what moved. Removing a place is the traveler's own choice here;
  /// nothing is dropped silently.
  Future<void> reviseTimeline(TimelineRevision revision) async {
    final previous = _lastTimeline;
    final state = _ensurePlanningState();
    if (revision.departureTime != null) {
      state['departure_time'] = revision.departureTime;
    }
    if (revision.returnDeadline != null) {
      state['return_deadline'] = revision.returnDeadline;
    }
    if (revision.pace != null) state['pace'] = revision.pace;
    if (revision.dayCount != null) {
      state['day_count'] = revision.dayCount;
      final nights = (state['night_count'] as num?)?.toInt();
      if (nights != null && nights > revision.dayCount!) {
        state['night_count'] = revision.dayCount! - 1;
      }
    }
    if (revision.destinationIds != null) {
      final wanted = revision.destinationIds!;
      final keep = wanted.toSet();
      // A swap brings in a place that is not among the picks yet: it must be in the
      // catalog, or nothing is changed at all.
      final incoming = <ExploreTrip>[];
      for (final id in revision.bringIn ?? const <int>[]) {
        if (_tripBuilderStops.any((s) => s.apiDestinationId == id)) continue;
        final place = _allTrips.where((t) => t.apiDestinationId == id).firstOrNull;
        if (place == null) {
          _chatMessages.add(
            ChatMessage(
              id: 'ai_${DateTime.now().millisecondsSinceEpoch}',
              isUser: false,
              text: "I couldn't find that place in your catalog just now, so your itinerary "
                  'is unchanged.',
              timestamp: DateTime.now(),
              isError: true,
            ),
          );
          notifyListeners();
          return;
        }
        incoming.add(place);
      }
      _tripBuilderStops.removeWhere(
        (s) => s.apiDestinationId != null && !keep.contains(s.apiDestinationId),
      );
      if (incoming.isNotEmpty) {
        // The new place takes the position the list gives it; other stops keep theirs.
        _tripBuilderStops.addAll(incoming);
        final byId = {
          for (final s in _tripBuilderStops)
            if (s.apiDestinationId != null) s.apiDestinationId!: s,
        };
        final others = _tripBuilderStops.where((s) => s.apiDestinationId == null).toList();
        _tripBuilderStops
          ..clear()
          ..addAll([for (final id in wanted) if (byId[id] != null) byId[id]!])
          ..addAll(others);
      }
      state['destination_ids'] = [
        for (final stop in _tripBuilderStops)
          if (stop.apiDestinationId != null) stop.apiDestinationId!,
      ];
    }
    _planningRevision++;
    // The pins after this change: the ones in effect, or the new set. A pin on a place the
    // traveler just removed goes with it; the server also ignores a pin on a non-pick.
    final kept = revision.destinationIds?.toSet();
    final pins = [
      for (final p in revision.pins ?? previous?.pins ?? const <TimelinePin>[])
        if (kept == null || kept.contains(p.destinationId)) p.toJson(),
    ];
    _isAiTyping = true;
    _aiTypingStatus = 'Updating your itinerary...';
    notifyListeners();
    final result = await apiCatalog.fetchTimeline(
      _authSession?.accessToken,
      planningState: Map<String, dynamic>.from(state),
      inputRevision: _planningRevision,
      previous: previous?.toJson(),
      pins: pins,
    );
    if (result == null) {
      _aiTypingStatus = null;
      _isAiTyping = false;
      final id = 'ai_${DateTime.now().millisecondsSinceEpoch}';
      // The same revision again: it only sets values, so repeating it is safe.
      _failedUpdateRetries[id] = () => reviseTimeline(revision);
      _chatMessages.add(
        ChatMessage(
          id: id,
          isUser: false,
          text:
              "I couldn't update the itinerary just now, so it is unchanged. Your changes are kept.",
          timestamp: DateTime.now(),
          isError: true,
        ),
      );
      notifyListeners();
      return;
    }
    final ids = [
      for (final stop in _tripBuilderStops)
        if (stop.apiDestinationId != null) stop.apiDestinationId!,
    ];
    final savedTripId = _timelineBackendTripId;
    final token = _authSession?.accessToken;
    if (savedTripId != null && token != null) {
      // The trip is saved: the revision is stored too, so the history stays complete.
      await apiCatalog.saveTripTimeline(
        token,
        savedTripId,
        planningState: Map<String, dynamic>.from(state),
        pins: pins,
      );
    }
    _addTimelineMessage(
      result,
      destinationIds: ids,
      travelerCount: (state['traveler_count'] as num?)?.toInt() ?? 1,
      lead: result.changes.isEmpty
          ? 'Nothing moved.'
          : 'Updated: ${result.changes.join(' ')}',
    );
  }

  /// Adds catalog places so a trip of [days] days is not left with empty days: the
  /// traveler's interests and budget decide, and places near their first pick come
  /// first. Does nothing when they already picked at least one place a day. The planner
  /// fits about three places in a day, so it aims for three a day (at most
  /// [maxChatPicks]); two a day filled only two of three days in a browser check.
  /// Returns the places added so the reply can say so.
  List<ExploreTrip> _fillPicksForDays(
    int days,
    int travelers,
    double budgetPhp,
  ) {
    if (days <= chatPickCount) return const [];
    return _addPicks(math.min(days * 3, maxChatPicks) - chatPickCount, travelers, budgetPhp);
  }

  /// Puts up to [want] more catalog places into the picks: the traveler's interests and
  /// budget decide, near their first pick first. Returns the places added.
  List<ExploreTrip> _addPicks(int want, int travelers, double budgetPhp) {
    if (want <= 0) return const [];
    final anchor = _tripBuilderStops
        .where((s) => s.apiDestinationId != null)
        .firstOrNull;
    final rawInterests = _planningState?['interests'];
    final interests = rawInterests is List
        ? {for (final i in rawInterests) i.toString()}
        : <String>{};
    final candidates = localTop5ExploreTrips(
      interests: interests.isEmpty ? null : interests,
      budgetPhp: budgetPhp / math.max(1, travelers),
      limit: 40,
    ).where((p) => p.apiDestinationId != null && !isInTripBuilder(p.id));
    bool near(ExploreTrip p) =>
        anchor == null ||
        MapboxService.haversineKm(anchor.lat, anchor.lng, p.lat, p.lng) <= 60;
    // Places that match the traveler's interests come first (nearest first
    // among them); others only when there are not enough matches. Nearness
    // alone used to win, so a Beaches trip got the museums in town.
    final tokens = _interestTokens(interests);
    bool matches(ExploreTrip p) =>
        tokens.isEmpty || _matchedInterests(p, tokens).isNotEmpty;
    final ordered = [
      ...candidates.where((p) => matches(p) && near(p)),
      ...candidates.where((p) => matches(p) && !near(p)),
      ...candidates.where((p) => !matches(p) && near(p)),
      ...candidates.where((p) => !matches(p) && !near(p)),
    ];
    final added = <ExploreTrip>[];
    for (final place in ordered) {
      if (added.length >= want) break;
      if (toggleChatPick(place)) added.add(place);
    }
    return added;
  }

  /// Builds the timeline, and while it covers fewer days than the traveler asked for adds
  /// more catalog places (three at a time, up to [maxChatPicks]) and builds it again. The
  /// server never pads a trip with empty days, so a short trip is fixed by giving it more
  /// to do, never by inventing days. [destinationIds] is only set when places were added.
  Future<({TimelineResult? result, List<int>? destinationIds, List<ExploreTrip> added})>
      _timelineCoveringDays({
    required int days,
    required int travelers,
    required double budgetPhp,
    List<ExploreTrip> alreadyAdded = const [],
  }) async {
    final added = [...alreadyAdded];
    Future<TimelineResult?> build() => apiCatalog.fetchTimeline(
          _authSession?.accessToken,
          planningState: Map<String, dynamic>.from(_planningState!),
          inputRevision: _planningRevision,
        );
    var result = await build();
    var rounds = 0;
    while (result != null && result.timeline.days.length < days && rounds++ < 3) {
      final more = _addPicks(math.min(3, maxChatPicks - chatPickCount), travelers, budgetPhp);
      if (more.isEmpty) break;
      added.addAll(more);
      _planningState = {..._ensurePlanningState(), 'destination_ids': _pickedDestinationIds()};
      result = await build();
    }
    return (
      result: result,
      destinationIds: added.length > alreadyAdded.length ? _pickedDestinationIds() : null,
      added: added,
    );
  }

  List<int> _pickedDestinationIds() => [
        for (final stop in _tripBuilderStops)
          if (stop.apiDestinationId != null) stop.apiDestinationId!,
      ];

  /// "To cover your 3 days I added A, B and 4 more." Null when nothing was added. A plan
  /// that still falls short says so itself (see [_addTimelineMessage]).
  String? _coverDaysNote(int days, List<ExploreTrip> added) {
    if (added.isEmpty) return null;
    final names = [for (final p in added) p.title];
    final list = names.length == 1
        ? names.first
        : names.length <= 3
            ? '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}'
            : '${names.take(2).join(', ')} and ${names.length - 2} more';
    return 'To cover your $days days I added $list. You can change them in Revise.';
  }

  /// Asks the AI to plan from the traveler's picked places.
  ///
  /// When days, party size, and budget are already set, this skips the extra
  /// chat LLM turn and generates itineraries directly to avoid rate limits.
  Future<void> planWithPicks({bool isOnboarding = false}) async {
    final pickLabel = chatPickCount == 1
        ? 'Plan a trip with my pick.'
        : 'Plan a trip with my $chatPickCount picks.';
    final state = _planningState;
    var targetDestIds = [
      for (final stop in _tripBuilderStops)
        if (stop.apiDestinationId != null) stop.apiDestinationId!,
    ];
    final daysCount = (state?['day_count'] as num?)?.toInt();
    final travelerCount = (state?['traveler_count'] as num?)?.toInt();
    final budgetPhp = computeWholeTripBudgetPhp(state);

    if (!apiCatalog.isConfigured ||
        targetDestIds.isEmpty ||
        daysCount == null ||
        travelerCount == null ||
        budgetPhp == null ||
        budgetPhp <= 0) {
      await sendChatMessage(pickLabel, isOnboarding: isOnboarding);
      return;
    }

    // Fewer places than days would leave days empty, so add the best matches and say so.
    final added = _fillPicksForDays(daysCount, travelerCount, budgetPhp);
    if (added.isNotEmpty) targetDestIds = _pickedDestinationIds();

    _planningState = {
      ..._ensurePlanningState(),
      'destination_ids': targetDestIds,
    };
    _chatMessages.add(
      ChatMessage(
        id: 'user_${DateTime.now().millisecondsSinceEpoch}',
        isUser: true,
        text: pickLabel,
        timestamp: DateTime.now(),
      ),
    );
    _isAiTyping = true;
    _markPendingAiRequest();
    _aiTypingStatus =
        'Building your itinerary from $chatPickCount ${chatPickCount == 1 ? 'pick' : 'picks'}...';
    notifyListeners();

    // One timeline built in code from the picks (docs/ITINERARY_TIMELINE_DESIGN.md).
    // If the server cannot build it, fall back to the previous flow below.
    final built = await _timelineCoveringDays(
      days: daysCount,
      travelers: travelerCount,
      budgetPhp: budgetPhp,
      alreadyAdded: added,
    );
    if (built.destinationIds != null) targetDestIds = built.destinationIds!;
    final timelineResult = built.result;
    if (timelineResult != null) {
      _timelineBackendTripId = null;
      _addTimelineMessage(
        timelineResult,
        destinationIds: targetDestIds,
        travelerCount: travelerCount,
        lead: _coverDaysNote(daysCount, built.added),
      );
      return;
    }

    try {
      final result = await apiCatalog.generateAiItineraries(
        _authSession?.accessToken,
        totalBudgetPhp: budgetPhp,
        travelerCount: travelerCount,
        dayCount: daysCount.clamp(1, 30),
        destinationIds: targetDestIds,
        planningState: _planningState,
        inputRevision: _planningRevision,
        strictBudgetFilter: strictBudgetFilter,
        language: _aiLanguage,
        onRateLimitRetry: (waitSeconds) {
          _aiTypingStatus =
              'The AI is busy. Trying again in ${waitSeconds}s...';
          notifyListeners();
        },
      );
      if (result is AiItinerarySuccess) {
        final aiOptions = [
          for (final rawOpt in result.options)
            _parseBackendAiOption(
              rawOpt,
              generationRunId: result.generationRunId,
              fallbackDestinationIds: targetDestIds,
            ),
        ];
        final attachedTrip = aiOptions.first.trip;
        final msgId = 'ai_${DateTime.now().millisecondsSinceEpoch}';
        _chatMessages.add(
          ChatMessage(
            id: msgId,
            isUser: false,
            text: aiOptions.length > 1
                ? 'Here are ${aiOptions.length} itinerary options built from your picks.'
                : 'Here is an itinerary built from your picks.',
            timestamp: DateTime.now(),
            attachedTrip: aiOptions.length <= 1 ? attachedTrip : null,
            aiOptions: aiOptions,
          ),
        );
        _aiTypingStatus = null;
        _isAiTyping = false;
        _clearPendingAiRequest(completedRunId: result.generationRunId);
        _syncActiveSession(
          titleHint: attachedTrip.title,
          hasTrip: true,
        );
        _scheduleSaveState();
        notifyListeners();
        _notifyAiCompletedIfAway(
          isItinerary: true,
          runId: result.generationRunId,
          title: 'Your Lakbay itinerary is ready',
          body: '${attachedTrip.title} is ready to view.',
        );
        unawaited(
          _enrichChatMessageTripsInBackground(
            msgId,
            attachedTrip,
            options: aiOptions,
          ),
        );
        return;
      }
      final failure = result as AiItineraryFailure;
      const blockingUserCodes = {
        'planning_over_budget',
        'planning_selection_invalid',
        'planning_input_mismatch',
      };
      if (!blockingUserCodes.contains(failure.code)) {
        final fallbackOptions = await _buildCatalogDraftOptionsForPicks(
          destinationIds: targetDestIds,
          dayCount: daysCount.clamp(1, 30),
          travelerCount: travelerCount,
          budgetPhp: budgetPhp,
        );
        if (fallbackOptions.isNotEmpty) {
          final attached = fallbackOptions.first.trip;
          final msgId = 'ai_${DateTime.now().millisecondsSinceEpoch}';
          _chatMessages.add(
            ChatMessage(
              id: msgId,
              isUser: false,
              text:
                  "The AI is busy, so here's a plan built from Lakbay's catalog, without AI.",
              timestamp: DateTime.now(),
              attachedTrip: fallbackOptions.length <= 1 ? attached : null,
              aiOptions: fallbackOptions,
            ),
          );
          _aiTypingStatus = null;
          _isAiTyping = false;
          _syncActiveSession(titleHint: attached.title, hasTrip: true);
          _scheduleSaveState();
          notifyListeners();
          unawaited(
            _enrichChatMessageTripsInBackground(
              msgId,
              attached,
              options: fallbackOptions,
            ),
          );
          return;
        }
      }
      _addChatError(
        pickLabel,
        failure.userFacingMessage(),
        errorCode: failure.code,
      );
    } catch (_) {
      _addChatError(
        pickLabel,
        'Something went wrong while building your itinerary. Please try again.',
        errorCode: 'network_error',
      );
    }
  }

  /// Explicitly builds a route from the traveler's picked catalog stops when
  /// requested by the traveler (for example from an error bubble during 429).
  Future<void> buildCatalogRouteFromCurrentPicks() async {
    if (_isAiTyping || _tripBuilderStops.isEmpty) return;
    final targetDestIds = [
      for (final stop in _tripBuilderStops)
        if (stop.apiDestinationId != null) stop.apiDestinationId!,
    ];
    final state = _planningState;
    final daysCount = ((state?['day_count'] as num?)?.toInt() ??
            suggestedTripBuilderDays(pace: _builderPace))
        .clamp(1, 30);
    final travelerCount =
        ((state?['traveler_count'] as num?)?.toInt() ?? 1).clamp(1, 50);
    final budgetPhp = computeWholeTripBudgetPhp(state);

    _isAiTyping = true;
    _aiTypingStatus = 'Building route from your picks...';
    notifyListeners();
    try {
      final fallbackOptions = await _buildCatalogDraftOptionsForPicks(
        destinationIds: targetDestIds,
        dayCount: daysCount,
        travelerCount: travelerCount,
        budgetPhp: budgetPhp,
      );
      if (fallbackOptions.isNotEmpty) {
        final attached = fallbackOptions.first.trip;
        final msgId = 'ai_${DateTime.now().millisecondsSinceEpoch}';
        _chatMessages.add(
          ChatMessage(
            id: msgId,
            isUser: false,
            text:
                "Built from Lakbay's catalog routes (without AI) — you can regenerate with AI anytime.",
            timestamp: DateTime.now(),
            attachedTrip: fallbackOptions.length <= 1 ? attached : null,
            aiOptions: fallbackOptions,
          ),
        );
        _syncActiveSession(titleHint: attached.title, hasTrip: true);
        _scheduleSaveState();
        unawaited(
          _enrichChatMessageTripsInBackground(
            msgId,
            attached,
            options: fallbackOptions,
          ),
        );
      }
    } finally {
      _aiTypingStatus = null;
      _isAiTyping = false;
      notifyListeners();
    }
  }

  static Map<String, dynamic>? _conversation(Map<String, dynamic>? planning) {
    final value = planning?['conversation'];
    return value is Map<String, dynamic> ? value : null;
  }

  /// The one detail the server wants next, only for the questions the app
  /// can answer with buttons.
  static String? _firstMissingDetail(Map<String, dynamic>? planning) {
    final missing = _conversation(planning)?['missing_details'];
    if (missing is! List || missing.isEmpty) return null;
    const buttonQuestions = {
      'activity_level',
      'travel_start_date',
      'prefers_quiet',
    };
    final first = missing.first.toString();
    return buttonQuestions.contains(first) ? first : null;
  }

  static List<String> _optionalDetails(Map<String, dynamic>? planning) {
    final value = _conversation(planning)?['optional_details'];
    return value is List ? value.map((e) => e.toString()).toList() : const [];
  }

  void _addChatError(
    String retryText,
    String message, {
    String? errorCode,
    int? retryAfterSeconds,
  }) {
    _aiTypingStatus = null;
    _chatMessages.add(
      ChatMessage(
        id: 'err_${DateTime.now().millisecondsSinceEpoch}',
        isUser: false,
        text: message,
        timestamp: DateTime.now(),
        isError: true,
        retryText: retryText,
        errorCode: errorCode,
        retryAfterSeconds: retryAfterSeconds,
      ),
    );
    _isAiTyping = false;
    _syncActiveSession();
    _scheduleSaveState();
    notifyListeners();
  }

  /// Sends a message to Lakbay AI.
  ///
  /// Signed in or not, chat goes through the backend (guests use the
  /// rate-limited guest endpoint), so the app ships no AI provider key. When
  /// the AI cannot be reached the traveler sees an error and can retry; the
  /// app never substitutes an invented itinerary.
  Future<void> sendChatMessage(String text, {bool isOnboarding = false}) async {
    if (text.trim().isEmpty) return;
    await _deliverChatMessage(text, isOnboarding: isOnboarding);
    _recordChatReply();
  }

  static final RegExp _explicitMorePlacesPattern = RegExp(
    r'\b(more\s+places|other\s+places|another\s+place|add\s+(?:more|another)|show\s+(?:me\s+)?(?:more|other|beaches|waterfalls|resorts|cafes|parks|museums|mountains)|find\s+(?:me\s+)?(?:more|other)|recommend\s+(?:more|other)|browse)\b',
    caseSensitive: false,
  );

  int _syncChatPicksFromPlanningIds(
    List<int> ids, {
    List<dynamic> previewDestinations = const [],
  }) {
    final keep = ids.toSet();
    _tripBuilderStops.removeWhere(
      (s) => s.apiDestinationId != null && !keep.contains(s.apiDestinationId),
    );
    final previewById = <int, Map<String, dynamic>>{};
    for (final raw in previewDestinations) {
      if (raw is Map<String, dynamic>) {
        final did = (raw['destination_id'] as num?)?.toInt();
        if (did != null) previewById[did] = raw;
      }
    }
    var missing = 0;
    for (final id in ids) {
      if (_tripBuilderStops.any((s) => s.apiDestinationId == id)) continue;
      final place = _allTrips.where((t) => t.apiDestinationId == id).firstOrNull;
      if (place != null) {
        _tripBuilderStops.add(place);
        continue;
      }
      final rawPreview = previewById[id];
      if (rawPreview != null) {
        final name = (rawPreview['name'] ?? '').toString().trim();
        if (name.isNotEmpty) {
          final districtRaw = (rawPreview['district'] ?? '').toString().trim();
          final locationRaw = (rawPreview['location'] ?? '').toString().trim();
          final cost = double.tryParse(
            (rawPreview['catalog_estimated_cost'] ?? '').toString(),
          );
          final feeDesc =
              (rawPreview['entrance_fee_description'] ?? '').toString().trim();
          _tripBuilderStops.add(
            ExploreTrip(
              locale: _locale,
              id: 'api_$id',
              apiDestinationId: id,
              title: name,
              lat: hasOrigin ? originLat! : MapboxService.davaoCenterLat,
              lng: hasOrigin ? originLng! : MapboxService.davaoCenterLng,
              thumbnailUrl: '',
              district: districtRaw.isNotEmpty
                  ? districtRaw
                  : (locationRaw.isNotEmpty ? locationRaw : null),
              estimatedCostPhp: cost,
              entranceFee: feeDesc.isNotEmpty ? feeDesc : null,
            ),
          );
          continue;
        }
      }
      missing++;
    }
    return missing;
  }

  /// Counts the answer for the anonymous usage numbers: only how many cards or
  /// itinerary options it carried, never its text.
  void _recordChatReply() {
    if (_chatMessages.isEmpty || _chatMessages.last.isUser) return;
    final reply = _chatMessages.last;
    if (reply.isError) return;
    analytics.chatReply(
      cards: reply.recommendedPlaces.length + reply.aiOptions.length,
    );
  }

  Future<void> _deliverChatMessage(
    String text, {
    bool isOnboarding = false,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    // Retrying a failed question replaces the error bubble; the question that
    // is already in the thread stays, so retries do not stack copies of it.
    final last = _chatMessages.isEmpty ? null : _chatMessages.last;
    final asked = _chatMessages.length < 2
        ? null
        : _chatMessages[_chatMessages.length - 2];
    final isRetry = last != null &&
        last.isError &&
        last.retryText == trimmed &&
        asked != null &&
        asked.isUser &&
        asked.text == trimmed;
    if (isRetry) {
      _chatMessages.removeLast();
    } else {
      _chatMessages.add(
        ChatMessage(
          id: 'user_${DateTime.now().millisecondsSinceEpoch}',
          isUser: true,
          text: trimmed,
          timestamp: DateTime.now(),
        ),
      );
    }

    if (!apiCatalog.isConfigured) {
      _addChatError(
        trimmed,
        "Lakbay AI isn't connected to the server, so I can't answer right now.",
      );
      return;
    }

    _aiTypingStatus = null;
    _isAiTyping = true;
    _markPendingAiRequest();
    notifyListeners();
    try {
      // The most recent turns (not the first ones) before this message.
      final earlier = _chatMessages.take(
          _chatMessages.length > 1 ? _chatMessages.length - 1 : 0);
      final history = earlier
          .where((m) => !m.isError)
          .skip(math.max(0, earlier.length - _serverChatHistoryTurns))
          .map((m) => {
                'role': m.isUser ? 'user' : 'assistant',
                'content': _chatHistoryText(m.text),
              })
          .where((m) => m['content']!.isNotEmpty)
          .toList();
      final chatResult = await apiCatalog.aiChat(
        _authSession?.accessToken,
        message: trimmed,
        history: history,
        planningState: _ensurePlanningState(),
        inputRevision: _planningRevision,
        language: _aiLanguage,
        isOnboarding: isOnboarding,
        onRateLimitRetry: (waitSeconds) {
          _aiTypingStatus =
              'Lakbay AI is catching up. Trying again in ${waitSeconds}s...';
          notifyListeners();
        },
      );
      if (chatResult is! AiChatSuccess) {
        final failure = chatResult is AiChatFailure ? chatResult : null;
        final errorMsg = failure != null
            ? failure.userFacingMessage()
            : "I couldn't reach Lakbay AI just now. Check your connection and try again.";
        _addChatError(
          trimmed,
          errorMsg,
          errorCode: failure?.code,
          retryAfterSeconds: failure?.retryAfterSeconds,
        );
        return;
      }
      final serverAi = chatResult;

      final planning = serverAi.planning;
      List<dynamic> previewDestinations = const [];
      var hasPreviewState = false;
      if (planning != null) {
        _planningRevision =
            (planning['input_revision'] as num?)?.toInt() ??
            (_planningRevision + 1);
        final preview = planning['preview'];
        if (preview is Map<String, dynamic> &&
            preview['state'] is Map<String, dynamic>) {
          hasPreviewState = true;
          final incoming = preview['state'] as Map<String, dynamic>;
          previewDestinations =
              (preview['destinations'] as List<dynamic>?) ?? const [];
          _planningState = {
            ...?_planningState,
            ...incoming,
          };
        }
      }

      // Only places the traveler picked (or named) are planned: never the
      // first few search results.
      var targetDestIds =
          (_planningState?['destination_ids'] as List<dynamic>? ?? const [])
              .whereType<num>()
              .map((n) => n.toInt())
              .toList();
      if (hasPreviewState) {
        _syncChatPicksFromPlanningIds(
          targetDestIds,
          previewDestinations: previewDestinations,
        );
      }

      // The model judges intent; keywords are only a fallback for replies
      // without one (older backends or unparseable output).
      final intent = planning?['intent']?.toString();
      // Cards come from the server's ranking for any planning reply before
      // a place is chosen. Once a place is chosen, unsolicited recommendation
      // cards are suppressed unless the traveler explicitly asks for more.
      const textOnlyIntents = {'question', 'logistics', 'smalltalk'};
      final hasPickedStop = targetDestIds.isNotEmpty || chatPickCount > 0;
      final suppressCards = textOnlyIntents.contains(intent) ||
          (hasPickedStop && !_explicitMorePlacesPattern.hasMatch(trimmed));
      final recommendedPlaces = suppressCards
          ? const <TopPlaceRecommendation>[]
          : (planning?['recommendations'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(TopPlaceRecommendation.fromJson)
              .toList();
      final wantsItinerary = intent != null
          ? intent == 'plan_trip' || intent == 'modify_trip'
          : RegExp(
              r'\b(plan|itinerary|trip|route|days?|generate|options?|weekend)\b',
              caseSensitive: false,
            ).hasMatch(trimmed);
      if (wantsItinerary && !textOnlyIntents.contains(intent)) {
        _pendingItineraryIntent = true;
      } else if (textOnlyIntents.contains(intent) &&
          targetDestIds.isEmpty &&
          _firstMissingDetail(planning) == null) {
        _pendingItineraryIntent = false;
      }
      final effectiveWantsItinerary = wantsItinerary || _pendingItineraryIntent;
      final modelReplies =
          (planning?['suggested_replies'] as List<dynamic>? ?? const [])
              .map((e) => e.toString())
              .where((e) => e.trim().isNotEmpty)
              .toList();

      var aiOptions = <AiItineraryOptionDraft>[];
      ItineraryTrip? attachedTrip;

      // Everything below comes from the traveler. A missing detail is not
      // guessed: the AI asks for it in its reply instead.
      final daysCount = (_planningState?['day_count'] as num?)?.toInt() ??
          RegExp(r'(\d+)\s*-?\s*day', caseSensitive: false)
              .firstMatch(trimmed)
              ?.group(1)
              .letOrNull(int.tryParse);
      final travelerCount =
          (_planningState?['traveler_count'] as num?)?.toInt();
      final budgetPhp = computeWholeTripBudgetPhp(_planningState);
      final canGenerateValidatedItinerary = targetDestIds.isNotEmpty &&
          daysCount != null &&
          travelerCount != null &&
          budgetPhp != null &&
          budgetPhp > 0;

      var generatedRunId = serverAi.aiGenerationRunId;
      if (effectiveWantsItinerary &&
          canGenerateValidatedItinerary &&
          _firstMissingDetail(planning) == null) {
        _pendingItineraryIntent = false;
        // The same builder as "Plan a trip with my picks": one timeline made in code
        // from the picks, so asking in chat and tapping the button give the same
        // itinerary. Only when the server cannot build it does the AI generator
        // below run.
        final built = await _timelineCoveringDays(
          days: daysCount,
          travelers: travelerCount,
          budgetPhp: budgetPhp,
        );
        if (built.destinationIds != null) targetDestIds = built.destinationIds!;
        final timelineResult = built.result;
        if (timelineResult != null) {
          _timelineBackendTripId = null;
          final note = _coverDaysNote(daysCount, built.added);
          final lead = [
            if (serverAi.replyText.trim().isNotEmpty) serverAi.replyText.trim(),
            ?note,
          ].join('\n\n');
          _addTimelineMessage(
            timelineResult,
            destinationIds: targetDestIds,
            travelerCount: travelerCount,
            lead: lead.isEmpty ? null : lead,
          );
          return;
        }
        const blockingTimelineCodes = {
          'planning_over_budget',
          'planning_selection_invalid',
          'planning_input_mismatch',
        };
        if (blockingTimelineCodes.contains(apiCatalog.lastTimelineErrorCode)) {
          _clearPendingAiRequest(completedRunId: serverAi.aiGenerationRunId);
          _addChatError(
            trimmed,
            apiCatalog.lastTimelineErrorMessage ??
                'Your budget or stop selection needs a quick tweak before generating the plan.',
            errorCode: apiCatalog.lastTimelineErrorCode,
          );
          return;
        }
        final generated = await apiCatalog.generateAiItineraries(
          _authSession?.accessToken,
          totalBudgetPhp: budgetPhp,
          travelerCount: travelerCount,
          dayCount: daysCount.clamp(1, 14),
          destinationIds: targetDestIds,
          planningState: _planningState,
          inputRevision: _planningRevision,
          specialRequirements: trimmed,
          strictBudgetFilter: strictBudgetFilter,
          language: _aiLanguage,
          onRateLimitRetry: (waitSeconds) {
            _aiTypingStatus =
                'The AI is busy. Trying again in ${waitSeconds}s...';
            notifyListeners();
          },
        );
        if (generated is AiItinerarySuccess) {
          generatedRunId = generated.generationRunId ?? generatedRunId;
          aiOptions = [
            for (final rawOpt in generated.options)
              _parseBackendAiOption(
                rawOpt,
                generationRunId: generated.generationRunId,
                fallbackDestinationIds: targetDestIds,
                includeFlights: _needsFlights(trimmed),
              ),
          ];
          attachedTrip = aiOptions.first.trip;
        } else {
          final failure = generated as AiItineraryFailure;
          const blockingUserCodes = {
            'planning_over_budget',
            'planning_selection_invalid',
            'planning_input_mismatch',
          };
          var recovered = false;
          if (!blockingUserCodes.contains(failure.code)) {
            final fallbackOptions = await _buildCatalogDraftOptionsForPicks(
              destinationIds: targetDestIds,
              dayCount: daysCount.clamp(1, 14),
              travelerCount: travelerCount,
              budgetPhp: budgetPhp,
            );
            if (fallbackOptions.isNotEmpty) {
              aiOptions = fallbackOptions;
              attachedTrip = aiOptions.first.trip;
              recovered = true;
            }
          }
          if (!recovered) {
            _clearPendingAiRequest(completedRunId: serverAi.aiGenerationRunId);
            _addChatError(
              trimmed,
              failure.userFacingMessage(),
              errorCode: failure.code,
            );
            return;
          }
        }
      } else if (wantsItinerary && !isSignedIn && !isOnboarding) {
        // Avoid firing a second redundant LLM call (aiChat already replied above);
        // signed-out travelers receive the grounded aiChat response and can pick stops
        // or sign in to generate a full backend-validated itinerary.
      }

      final rawEffectiveText = aiOptions.isNotEmpty &&
              aiOptions.every((o) => o.isCatalogFallback)
          ? "The AI is busy, so here's a plan built from Lakbay's catalog, without AI."
          : serverAi.replyText;
      final effectiveText = _normalizeAiTypography(rawEffectiveText);
      final msgId = 'ai_${DateTime.now().millisecondsSinceEpoch}';
      _chatMessages.add(
        ChatMessage(
          id: msgId,
          isUser: false,
          text: effectiveText,
          timestamp: DateTime.now(),
          attachedTrip: aiOptions.length <= 1 ? attachedTrip : null,
          aiOptions: aiOptions,
          recommendedPlaces: recommendedPlaces,
          // Only what the AI suggested for this conversation, and none while the
          // app asks with its own buttons (a second set would be typed as text,
          // which the AI cannot save).
          suggestedReplies:
              _firstMissingDetail(planning) != null ? const [] : modelReplies,
          askNext: _firstMissingDetail(planning),
          offerPriorities: !_prioritySkipped &&
              _optionalDetails(planning).contains('priority_order'),
        ),
      );
      _aiTypingStatus = null;
      _isAiTyping = false;
      _clearPendingAiRequest(completedRunId: generatedRunId);
      if (serverAi.aiGenerationRunId != null) {
        _hydratedAiRunIds.add(serverAi.aiGenerationRunId!);
      }
      _syncActiveSession(
        titleHint: attachedTrip?.title ?? trimmed,
        hasTrip: attachedTrip != null || aiOptions.isNotEmpty,
      );
      _scheduleSaveState();
      notifyListeners();
      final preview = effectiveText.replaceAll(RegExp(r'\s+'), ' ').trim();
      _notifyAiCompletedIfAway(
        isItinerary: attachedTrip != null,
        runId: generatedRunId,
        title: attachedTrip != null
            ? 'Your Lakbay itinerary is ready'
            : 'Lakbay AI finished replying',
        body: attachedTrip != null
            ? '${attachedTrip.title} is ready to view.'
            : (preview.length > 100
                ? '${preview.substring(0, 97)}...'
                : (preview.isEmpty ? 'Tap to read your answer.' : preview)),
      );
      if (attachedTrip != null) {
        unawaited(
          _enrichChatMessageTripsInBackground(
            msgId,
            attachedTrip,
            options: aiOptions,
          ),
        );
      }
    } catch (_) {
      _addChatError(
        trimmed,
        'Something went wrong while talking to Lakbay AI. Please try again.',
      );
    }
  }

  /// Generates a Region XI trip via live Groq/Gemini AI (if configured in `.env`)
  /// or falls back to the local Davao Region itinerary builder.
  /// A trip drafted by the AI from the traveler's own words, or null when the
  /// AI is unreachable or did not return a usable plan. Nothing is invented
  /// to stand in for it.
  Future<ItineraryTrip?> createTripFromAiPrompt(String prompt) async {
    if (aiService.isConfigured) {
      try {
        final aiResult = await aiService.chatOrPlan(
          userPrompt: prompt,
          availableDestinations: _allTrips.map((t) => t.title).toList(),
          currentLocation: resolvedOriginLabel,
          userLat: originLat,
          userLng: originLng,
          preferredVibes: selectedVibes,
          strictBudget: strictBudgetFilter,
          language: _aiLanguage,
        );
        if (aiResult.hasStructuredItinerary) {
          return _buildItineraryFromAi(aiResult);
        }
      } catch (_) {
        // The caller tells the traveler and offers to try again.
      }
    }
    return null;
  }

  /// Exposes [_buildItineraryFromAi] when an onboarding/chat turn already produced
  /// a structured multi-day itinerary.
  ItineraryTrip buildTripFromAiResult(AiPlanResult ai) =>
      _buildItineraryFromAi(ai);

  /// Finalizes an itinerary during onboarding from picked destinations or chat context,
  /// using `/ai/itineraries/generate/guest` (or `/ai/trip-draft`) with automatic Phase 2
  /// `/planning/draft` catalog fallback when AI is busy or unavailable.
  Future<ItineraryTrip?> buildOnboardingItinerary({
    String? fallbackPrompt,
  }) async {
    for (final msg in _chatMessages.reversed) {
      if (msg.aiOptions.isNotEmpty) return msg.aiOptions.first.trip;
      if (msg.attachedTrip != null) return msg.attachedTrip;
    }

    final state = _planningState;
    final stateIds = (state?['destination_ids'] as List<dynamic>? ?? const [])
        .whereType<num>()
        .map((n) => n.toInt())
        .toList();
    final stopIds = [
      for (final stop in _tripBuilderStops)
        if (stop.apiDestinationId != null) stop.apiDestinationId!,
    ];
    final targetDestIds =
        {...stateIds, ...stopIds}.take(maxChatPicks).toList();

    final dayCount = ((state?['day_count'] as num?)?.toInt() ?? 2).clamp(1, 14);
    final travelerCount =
        ((state?['traveler_count'] as num?)?.toInt() ?? 2).clamp(1, 50);
    final budgetPhp = computeWholeTripBudgetPhp(state) ?? 6000.0;

    final userNotes = _chatMessages
        .where((m) => m.isUser && m.text.trim().isNotEmpty)
        .map((m) => m.text.trim())
        .join(' • ');
    final originNote = hasOrigin ? 'Origin: $effectiveOriginLabel. ' : '';
    final promptText = fallbackPrompt?.trim().isNotEmpty == true
        ? fallbackPrompt!.trim()
        : '$originNote${userNotes.isNotEmpty ? "Preferences: $userNotes. " : ""}Plan a $dayCount-day Davao Region trip for $travelerCount travelers.';

    if (apiCatalog.isConfigured && targetDestIds.isNotEmpty) {
      final adjustedState = <String, dynamic>{
        ..._ensurePlanningState(),
        'destination_ids': targetDestIds,
        'day_count': dayCount,
        'traveler_count': travelerCount,
        'total_budget': budgetPhp.toStringAsFixed(2),
        'budget_scope': 'whole_trip',
      };
      final generated = await apiCatalog.generateAiItineraries(
        _authSession?.accessToken,
        totalBudgetPhp: budgetPhp,
        travelerCount: travelerCount,
        dayCount: dayCount,
        destinationIds: targetDestIds,
        planningState: adjustedState,
        inputRevision: _planningRevision,
        specialRequirements: userNotes.isNotEmpty ? userNotes : null,
        strictBudgetFilter: strictBudgetFilter,
        language: _aiLanguage,
      );
      if (generated is AiItinerarySuccess && generated.options.isNotEmpty) {
        final built = _parseBackendAiOption(
          generated.options.first,
          generationRunId: generated.generationRunId,
          fallbackDestinationIds: targetDestIds,
          includeFlights: _needsFlights(promptText),
        ).trip;
        return _enrichTripWeatherAndRoute(built);
      }
      final fallback = await _buildCatalogDraftOptionsForPicks(
        destinationIds: targetDestIds,
        dayCount: dayCount,
        travelerCount: travelerCount,
        budgetPhp: budgetPhp,
        query: promptText,
      );
      if (fallback.isNotEmpty) {
        return _enrichTripWeatherAndRoute(fallback.first.trip);
      }
    }

    final aiDraft = await createTripFromAiPrompt(promptText);
    if (aiDraft != null) return aiDraft;

    final catalogDraft = await _buildCatalogDraftOptionsForPicks(
      destinationIds: targetDestIds,
      dayCount: dayCount,
      travelerCount: travelerCount,
      budgetPhp: budgetPhp,
      query: userNotes.isNotEmpty ? userNotes : 'Davao Region getaway',
    );
    if (catalogDraft.isNotEmpty) return catalogDraft.first.trip;

    return null;
  }

  /// Flights are offered when the traveler's start point is outside Region XI,
  /// or they ask for a flight in their own words. No list of cities is kept.
  bool _needsFlights(String prompt) {
    final lat = originLat, lng = originLng;
    final startsOutsideRegion =
        lat != null && lng != null && !MapboxService.isInsideDavaoRegion(lat, lng);
    return startsOutsideRegion ||
        RegExp(r'\b(flights?|fly(?:ing)? in|airfare|airplane)\b',
                caseSensitive: false)
            .hasMatch(prompt);
  }

  AiItineraryOptionDraft _parseBackendAiOption(
    Map<String, dynamic> rawOpt, {
    int? generationRunId,
    ItineraryTrip? fallbackTrip,
    String? preferredRemoteImageUrl,
    String? preferredHeroAsset,
    List<int> fallbackDestinationIds = const [],
    bool includeFlights = false,
    bool isCatalogFallback = false,
  }) {
    final effectiveFallback =
        isCatalogFallback || rawOpt['cost_source'] == 'catalog_deterministic';
    final optionNumber = (rawOpt['option_number'] as num?)?.toInt() ?? 1;
    final optTitle =
        (rawOpt['title'] ?? fallbackTrip?.title ?? 'Davao Region Option $optionNumber')
            .toString()
            .trim();
    final summary = (rawOpt['summary'] ?? '').toString().trim();
    final totalCostPhp =
        double.tryParse((rawOpt['estimated_total_cost'] ?? '0').toString()) ??
        0.0;
    final isOverBudget = rawOpt['is_over_budget'] as bool? ?? false;
    final phpRate = _currencyRates['PHP'] ?? 57.0;

    final rawDays = rawOpt['days'] as List<dynamic>? ?? const [];
    final parsedDays = <ItineraryDay>[];
    final discoveredDestIds = <int>{...fallbackDestinationIds};
    ExploreTrip? firstMatchedCatalog;

    String normIsland(String? raw) {
      final cleaned = (raw ?? '').trim().toLowerCase();
      return (cleaned.isEmpty || cleaned == 'davao_mainland') ? 'mainland' : cleaned;
    }

    String? prevStopIsland;

    for (final dRaw in rawDays) {
      if (dRaw is! Map) continue;
      final dayNum = (dRaw['day'] as num?)?.toInt() ?? (parsedDays.length + 1);
      final dayTitle = (dRaw['title'] ?? 'Day $dayNum').toString();
      final daySummary = (dRaw['summary'] ?? '').toString();
      final rawActs = dRaw['activities'] as List<dynamic>? ?? const [];

      final stops = <ItineraryStop>[];
      int? dayDestId;
      double? prevStopLat;
      double? prevStopLng;

      for (final aRaw in rawActs) {
        if (aRaw is! Map) continue;
        final dId = (aRaw['destination_id'] as num?)?.toInt();
        ExploreTrip? matchedCatalog;
        if (dId != null) {
          discoveredDestIds.add(dId);
          dayDestId ??= dId;
          for (final exp in _allTrips) {
            if (exp.apiDestinationId == dId) {
              matchedCatalog = exp;
              firstMatchedCatalog ??= exp;
              break;
            }
          }
        }
        final rawLat = (aRaw['lat'] as num?)?.toDouble();
        final rawLng = (aRaw['lng'] as num?)?.toDouble();
        final hasValidRaw = rawLat != null &&
            rawLng != null &&
            rawLat.isFinite &&
            rawLng.isFinite &&
            rawLat >= -90 &&
            rawLat <= 90 &&
            rawLng >= -180 &&
            rawLng <= 180;
        final actLat = hasValidRaw
            ? rawLat
            : (matchedCatalog?.lat ??
                prevStopLat ??
                fallbackTrip?.centerLat ??
                MapboxService.davaoCenterLat);
        final actLng = hasValidRaw
            ? rawLng
            : (matchedCatalog?.lng ??
                prevStopLng ??
                fallbackTrip?.centerLng ??
                MapboxService.davaoCenterLng);
        final actIslandGroup =
            aRaw['island_group']?.toString() ?? matchedCatalog?.islandGroup;
        final curIsland = normIsland(actIslandGroup);
        final crossedSea =
            prevStopIsland != null && prevStopIsland != curIsland;

        prevStopLat = actLat;
        prevStopLng = actLng;
        prevStopIsland = curIsland;

        final actCostPhp =
            double.tryParse((aRaw['estimated_cost'] ?? '0').toString()) ?? 0.0;
        final rawCat = aRaw['category']?.toString().trim();
        final transitMin = (aRaw['transit_buffer_minutes'] as num?)?.toInt();
        final rawActTime = aRaw['time']?.toString().trim();
        stops.add(
          ItineraryStop(
            time: (rawActTime != null && rawActTime.isNotEmpty)
                ? rawActTime
                : 'Time unconfirmed',
            title: (aRaw['title'] ?? 'Activity').toString(),
            description: (aRaw['description'] ?? '').toString(),
            category: (rawCat != null && rawCat.isNotEmpty)
                ? rawCat
                : (matchedCatalog?.tag ?? firstMatchedCatalog?.tag ?? 'sightseeing'),
            costEstimateUsd: actCostPhp / phpRate,
            lat: actLat,
            lng: actLng,
            destinationId: dId,
            islandGroup: actIslandGroup,
            travelFromPrevMinutes: transitMin,
            travelFromPrevMode: crossedSea ? TransportMode.ferry : null,
            isSeaCrossingFromPrev: crossedSea,
            durationMinutes: (aRaw['duration_minutes'] as num?)?.toInt(),
            notes: aRaw['notes']?.toString(),
            whyThisFits: aRaw['why_this_fits']?.toString(),
            localTip: aRaw['local_tip']?.toString(),
            isPinned: aRaw['is_pinned'] == true,
            timeBasis: aRaw['time_basis']?.toString(),
            durationBasis: aRaw['duration_basis']?.toString(),
            legBasis: aRaw['leg_basis']?.toString(),
            costBasis: aRaw['cost_basis']?.toString(),
          ),
        );
      }

      final dayLat = stops.isNotEmpty
          ? stops.first.lat
          : (fallbackTrip?.centerLat ?? MapboxService.davaoCenterLat);
      final dayLng = stops.isNotEmpty
          ? stops.first.lng
          : (fallbackTrip?.centerLng ?? MapboxService.davaoCenterLng);
      final dayTransitMinutes = (dRaw['transit_minutes'] as num?)?.toInt() ??
          (stops.isNotEmpty ? stops.first.travelFromPrevMinutes : null);
      final dayTransportDuration = dayNum > 1 &&
              dayTransitMinutes != null &&
              dayTransitMinutes > 0
          ? _formatDurationMinutes(dayTransitMinutes)
          : null;

      parsedDays.add(
        ItineraryDay(
          dayNumber: dayNum,
          cityTitle: dayTitle,
          summary: daySummary,
          lat: dayLat,
          lng: dayLng,
          transportFromPrevious: dayNum > 1 ? TransportMode.car : null,
          transportDuration: dayTransportDuration,
          apiDestinationId: dayDestId,
          stops: stops,
        ),
      );
    }

    final resolvedCenterPts = [
      for (final d in parsedDays)
        for (final s in d.stops) (s.lat, s.lng),
    ];
    final avgCenterLat = resolvedCenterPts.isNotEmpty
        ? resolvedCenterPts.fold<double>(0.0, (s, p) => s + p.$1) /
            resolvedCenterPts.length
        : (firstMatchedCatalog?.lat ??
            fallbackTrip?.centerLat ??
            MapboxService.davaoCenterLat);
    final avgCenterLng = resolvedCenterPts.isNotEmpty
        ? resolvedCenterPts.fold<double>(0.0, (s, p) => s + p.$2) /
            resolvedCenterPts.length
        : (firstMatchedCatalog?.lng ??
            fallbackTrip?.centerLng ??
            MapboxService.davaoCenterLng);

    final heroRemote = preferredRemoteImageUrl ??
        fallbackTrip?.remoteImageUrl ??
        (firstMatchedCatalog?.hasRemoteThumbnail == true
            ? firstMatchedCatalog!.thumbnailUrl
            : null);
    final heroLocal = preferredHeroAsset ??
        fallbackTrip?.heroAsset ??
        firstMatchedCatalog?.localAssetPath ??
        '';
    final destLabel = fallbackTrip?.destination ??
        firstMatchedCatalog?.regionName ??
        'Davao Region, Philippines';

    final parsedStartDate =
        DateTime.tryParse((rawOpt['start_date'] ?? '').toString()) ??
            fallbackTrip?.startDate ??
            activePlanningStartDate;
    final resolvedTravelMode =
        rawOpt['travel_mode']?.toString().trim().isNotEmpty == true
            ? rawOpt['travel_mode'].toString().trim()
            : (fallbackTrip?.preferredTravelMode ?? activePlanningTravelMode);
    var totalRouteMins = (rawOpt['route_duration_minutes'] as num?)?.toInt();
    if (totalRouteMins == null) {
      final sumStopTransit = parsedDays.fold<int>(
        0,
        (acc, d) =>
            acc +
            d.stops.fold<int>(
              0,
              (sAcc, s) => sAcc + (s.travelFromPrevMinutes ?? 0),
            ),
      );
      if (sumStopTransit > 0) totalRouteMins = sumStopTransit;
    }

    final trip = ItineraryTrip(
      id: fallbackTrip?.id ??
          'ai_opt_${generationRunId ?? DateTime.now().millisecondsSinceEpoch}_$optionNumber',
      title: optTitle,
      destination: destLabel,
      daysCount: parsedDays.isNotEmpty
          ? parsedDays.length
          : (fallbackTrip?.daysCount ?? 3),
      adults: (rawOpt['traveler_count'] as num?)?.toInt() ??
          fallbackTrip?.adults,
      children: fallbackTrip?.children ?? 0,
      centerLat: avgCenterLat,
      centerLng: avgCenterLng,
      heroAsset: heroLocal,
      remoteImageUrl: heroRemote,
      vibeTag: optionNumber == 1
          ? 'Best Value'
          : (optionNumber == 2 ? 'Balanced Pace' : 'Curated'),
      overviewText: summary.isNotEmpty
          ? summary
          : (fallbackTrip?.overviewText ?? ''),
      bestMonths: firstMatchedCatalog?.bestTimeToVisit ?? '',
      avgTemp: fallbackTrip?.avgTemp ?? '',
      startDate: parsedStartDate,
      expertName: effectiveFallback
          ? 'Lakbay Catalog Planner (No AI)'
          : 'Lakbay+ AI Planner',
      expertTip:
          firstMatchedCatalog?.travelNotes ?? fallbackTrip?.expertTip ?? '',
      days: parsedDays.isNotEmpty ? parsedDays : (fallbackTrip?.days ?? const []),
      // No airfare is invented: the app has no flight data.
      flights: const [],
      hotels: fallbackTrip?.hotels ?? const <HotelOffer>[],
      backendTripId: fallbackTrip?.backendTripId,
      backendDestinationId:
          discoveredDestIds.isNotEmpty ? discoveredDestIds.first : null,
      backendDestinationIds: discoveredDestIds.toList(),
      whatToBring:
          firstMatchedCatalog?.whatToBring ?? fallbackTrip?.whatToBring,
      entranceFee: firstMatchedCatalog?.entranceFee,
      operatingHours: firstMatchedCatalog?.operatingHours,
      isLocalOnly: !includeFlights,
      backendEstimatedCostPhp: totalCostPhp > 0 ? totalCostPhp : null,
      aiGenerationRunId: generationRunId,
      aiOptionNumber: optionNumber,
      isCatalogFallback: effectiveFallback,
      preferredTravelMode: resolvedTravelMode,
      routeDurationMinutes: totalRouteMins,
      unverifiedNotes: (rawOpt['unverified'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
    );

    return AiItineraryOptionDraft(
      optionNumber: optionNumber,
      title: optTitle,
      summary: summary,
      estimatedTotalCostPhp: totalCostPhp,
      isOverBudget: isOverBudget,
      generationRunId: generationRunId,
      isCatalogFallback: effectiveFallback,
      sourceLabel: effectiveFallback
          ? (rawOpt['source_label']?.toString() ??
              "Built from Lakbay's catalog, without AI")
          : null,
      trip: trip,
    );
  }

  /// The catalog place a stop of an itinerary refers to, matched by name, or
  /// null when the stop is not a known place (a meal, a transfer, a stay).
  ExploreTrip? catalogPlaceForStop(String title) => _matchCatalogPlaceByTitle(title);

  ExploreTrip? _matchCatalogPlaceByTitle(String title) {
    final norm = title
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (norm.isEmpty) return null;
    for (final exp in _allTrips) {
      final expNorm = exp.title
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (expNorm == norm) return exp;
    }
    const stopWords = {
      'davao', 'city', 'park', 'beach', 'resort', 'falls', 'island', 'the',
      'and', 'visit', 'explore', 'morning', 'afternoon', 'tour', 'samal',
    };
    final titleTokens = norm
        .split(' ')
        .where((t) => t.length >= 3 && !stopWords.contains(t))
        .toSet();
    for (final exp in _allTrips) {
      final expNorm = exp.title
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (expNorm.length >= 5 && (norm.contains(expNorm) || expNorm.contains(norm))) {
        return exp;
      }
      if (titleTokens.length >= 2) {
        final expTokens = expNorm
            .split(' ')
            .where((t) => t.length >= 3 && !stopWords.contains(t))
            .toSet();
        if (expTokens.length >= 2 &&
            titleTokens.intersection(expTokens).length >= 2) {
          return exp;
        }
      }
    }
    return null;
  }

  ItineraryTrip _buildItineraryFromAi(AiPlanResult ai) {
    final fallbackCenter = MapboxService.clampToDavaoRegion(
      ai.centerLat ?? MapboxService.davaoCenterLat,
      ai.centerLng ?? MapboxService.davaoCenterLng,
    );
    final usdRate = _currencyRates['PHP'] ?? 57.0;
    final discoveredDestIds = <int>{};
    ExploreTrip? firstCatalog;
    String? prevIsland;
    double? lastLat;
    double? lastLng;

    String normIsland(String? raw) {
      final c = (raw ?? '').trim().toLowerCase();
      return (c.isEmpty || c == 'davao_mainland') ? 'mainland' : c;
    }

    final days = ai.days.map((d) {
      int? dayDestId;
      final stops = d.activities.map((a) {
        ExploreTrip? matched;
        if (a.destinationId != null) {
          matched = _allTrips
              .where((e) => e.apiDestinationId == a.destinationId)
              .firstOrNull;
        }
        matched ??= _matchCatalogPlaceByTitle(a.title);
        final resolvedDestId = a.destinationId ?? matched?.apiDestinationId;
        if (resolvedDestId != null) {
          discoveredDestIds.add(resolvedDestId);
          dayDestId ??= resolvedDestId;
        }
        if (matched != null) {
          firstCatalog ??= matched;
        }

        final pos = MapboxService.clampToDavaoRegion(
          a.lat ?? matched?.lat ?? lastLat ?? fallbackCenter.$1,
          a.lng ?? matched?.lng ?? lastLng ?? fallbackCenter.$2,
        );
        lastLat = pos.$1;
        lastLng = pos.$2;

        final island = a.islandGroup ?? matched?.islandGroup;
        final curIsland = normIsland(island);
        final crossedSea = prevIsland != null && prevIsland != curIsland;
        prevIsland = curIsland;

        return ItineraryStop(
          time: a.time,
          title: a.title,
          description: a.description,
          category: a.category,
          costEstimateUsd: a.estimatedCostPhp != null
              ? a.estimatedCostPhp! / usdRate
              : 0.0,
          lat: pos.$1,
          lng: pos.$2,
          destinationId: resolvedDestId,
          islandGroup: island,
          travelFromPrevMode: crossedSea ? TransportMode.ferry : null,
          isSeaCrossingFromPrev: crossedSea,
        );
      }).toList();

      final dayLat = stops.isNotEmpty ? stops.first.lat : fallbackCenter.$1;
      final dayLng = stops.isNotEmpty ? stops.first.lng : fallbackCenter.$2;

      return ItineraryDay(
        dayNumber: d.day,
        cityTitle: d.title,
        summary: d.summary,
        lat: dayLat,
        lng: dayLng,
        transportFromPrevious:
            d.day > 1 ? TransportMode.car : null,
        transportDuration: null,
        apiDestinationId: dayDestId,
        stops: stops,
      );
    }).toList();

    final resolvedPts = [
      for (final day in days)
        for (final stop in day.stops) (stop.lat, stop.lng),
    ];
    final centerLat = resolvedPts.isNotEmpty
        ? resolvedPts.fold<double>(0.0, (s, p) => s + p.$1) / resolvedPts.length
        : fallbackCenter.$1;
    final centerLng = resolvedPts.isNotEmpty
        ? resolvedPts.fold<double>(0.0, (s, p) => s + p.$2) / resolvedPts.length
        : fallbackCenter.$2;

    final dest = ai.destination?.isNotEmpty == true
        ? ai.destination!
        : (firstCatalog?.regionName ?? 'Davao Region, Philippines');
    final title = ai.title?.isNotEmpty == true
        ? ai.title!
        : '${days.length}-Day $dest';

    return ItineraryTrip(
      id: 'ai_trip_${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      destination: dest,
      daysCount: ai.daysCount ?? days.length,
      centerLat: centerLat,
      centerLng: centerLng,
      heroAsset: firstCatalog?.localAssetPath ?? '',
      remoteImageUrl: firstCatalog?.hasRemoteThumbnail == true
          ? firstCatalog!.thumbnailUrl
          : null,
      vibeTag: ai.vibe?.isNotEmpty == true ? ai.vibe! : 'Davao AI Route',
      overviewText: ai.replyText,
      bestMonths: firstCatalog?.bestTimeToVisit ?? '',
      avgTemp: '',
      startDate: activePlanningStartDate,
      expertName: 'Lakbay+ AI',
      expertTip: firstCatalog?.travelNotes ?? '',
      days: days,
      flights: const [],
      hotels: const <HotelOffer>[],
      backendDestinationId:
          discoveredDestIds.isNotEmpty ? discoveredDestIds.first : null,
      backendDestinationIds: discoveredDestIds.toList(),
      isLocalOnly: true,
      preferredTravelMode: activePlanningTravelMode,
    );
  }

  ItineraryTrip buildDetailedItineraryFromExplore(
    ExploreTrip explore, {
    int? overrideDays,
    bool includeFlights = false,
  }) {
    final count = overrideDays ?? explore.days;
    final base = generateCustomTrip(
      id: explore.id,
      title: explore.title,
      destination:
          '${explore.title.replaceAll(RegExp(r'^\d+-Day\s*', caseSensitive: false), '')} (${explore.regionName})',
      daysCount: count,
      vibe: explore.tag?.isNotEmpty == true
          ? '${explore.tag} • ${explore.regionName}'
          : explore.regionName,
      heroAsset: explore.localAssetPath,
      remoteImageUrl: explore.hasRemoteThumbnail ? explore.thumbnailUrl : null,
      centerLat: explore.lat,
      centerLng: explore.lng,
      includeFlights: includeFlights,
    );
    final destId = explore.apiDestinationId ??
        (explore.id.startsWith('api_')
            ? int.tryParse(explore.id.replaceFirst('api_', ''))
            : null);

    if (destId == null &&
        !explore.hasRemoteThumbnail &&
        !explore.hasPlayableClip &&
        explore.description == null) {
      return base.copyWith(
        days: _anchorDaysOnExplorePlace(base.days, explore, destId),
        mediaUrl: explore.mediaUrl,
        mediaType: explore.mediaType,
        mediaDurationSeconds: explore.mediaDurationSeconds,
      );
    }

    String? formatCatalogFee(String? raw) {
      final clean = (raw ?? '').trim();
      if (clean.isEmpty) return null;
      final numeric = double.tryParse(clean.replaceAll('₱', '').replaceAll(',', '').trim());
      if (numeric != null && numeric == 0) return 'Free';
      return clean;
    }

    final entranceText = formatCatalogFee(explore.entranceFee);
    final overnightText = formatCatalogFee(explore.overnightFee);
    final notesParts = <String>[
      if (explore.description != null && explore.description!.isNotEmpty)
        explore.description!,
      if (entranceText != null) 'Entrance fee: $entranceText',
      if (overnightText != null) 'Overnight fee: $overnightText',
      if (explore.operatingHours != null && explore.operatingHours!.isNotEmpty)
        'Hours: ${explore.operatingHours}',
      if (explore.travelNotes != null && explore.travelNotes!.isNotEmpty)
        explore.travelNotes!,
    ];

    final cachedHotels = destId != null
        ? (_hotelRatesByDestId[destId] ?? const <HotelOffer>[])
        : const <HotelOffer>[];

    return ItineraryTrip(
      id: base.id,
      title: base.title,
      destination: base.destination,
      daysCount: base.daysCount,
      adults: base.adults,
      children: base.children,
      centerLat: base.centerLat,
      centerLng: base.centerLng,
      heroAsset: base.heroAsset,
      remoteImageUrl: explore.hasRemoteThumbnail ? explore.thumbnailUrl : null,
      mediaUrl: explore.mediaUrl,
      mediaType: explore.mediaType,
      mediaDurationSeconds: explore.mediaDurationSeconds,
      vibeTag: base.vibeTag,
      overviewText:
          notesParts.isNotEmpty ? notesParts.join('\n\n') : base.overviewText,
      bestMonths: explore.bestTimeToVisit ?? base.bestMonths,
      avgTemp: base.avgTemp,
      wmoWeatherCode: base.wmoWeatherCode,
      expertName: base.expertName,
      expertAvatarAsset: base.expertAvatarAsset,
      expertTip: base.expertTip,
      days: _anchorDaysOnExplorePlace(base.days, explore, destId),
      flights: base.flights,
      hotels: cachedHotels.isNotEmpty ? cachedHotels : base.hotels,
      backendDestinationId: destId,
      backendDestinationIds: destId != null ? [destId] : const [],
      whatToBring: explore.whatToBring,
      entranceFee: explore.entranceFee,
      operatingHours: explore.operatingHours,
      isLocalOnly: !includeFlights,
      backendEstimatedCostPhp: explore.estimatedCostPhp,
    );
  }

  /// Explore trips describe one real place. The generic Davao templates from
  /// [generateCustomTrip] must not leak in (e.g. a "Barangay San Pedro" day
  /// and fake stops in Poblacion for Tagbibinta Falls), so every day is
  /// rebuilt around the explore place: its name, description and coordinates.
  /// Weather, hotel and transport hints from the template days are kept.
  List<ItineraryDay> _anchorDaysOnExplorePlace(
    List<ItineraryDay> templateDays,
    ExploreTrip explore,
    int? destId,
  ) {
    final placeName = explore.title
        .replaceAll(RegExp(r'^\d+-Day\s*', caseSensitive: false), '')
        .trim();
    final description = explore.description?.trim().isNotEmpty == true
        ? explore.description!.trim()
        : 'Explore $placeName in ${explore.regionName}.';
    final details = <String>[
      if (explore.operatingHours?.isNotEmpty == true)
        'Hours: ${explore.operatingHours}',
      if (explore.entranceFee?.isNotEmpty == true)
        'Entrance: ${explore.entranceFee}',
    ].join(' • ');
    final tagLower = (explore.tag ?? '').toLowerCase();
    const natureWords = [
      'fall', 'beach', 'nature', 'park', 'mountain', 'island', 'spring',
      'lake', 'mangrove', 'wildlife', 'farm', 'peak', 'trail', 'forest',
    ];
    final category =
        natureWords.any(tagLower.contains) ? 'nature' : 'sight';

    return [
      for (final day in templateDays)
        ItineraryDay(
          dayNumber: day.dayNumber,
          cityTitle: day.dayNumber == 1
              ? placeName
              : 'Day ${day.dayNumber} • More time at $placeName',
          summary: day.dayNumber == 1
              ? description
              : 'Unhurried second look at $placeName and its surroundings.',
          lat: explore.lat,
          lng: explore.lng,
          wmoWeatherCode: day.wmoWeatherCode,
          tempCelsius: day.tempCelsius,
          transportFromPrevious:
              day.dayNumber == 1 ? day.transportFromPrevious : null,
          transportDuration: day.dayNumber == 1 ? day.transportDuration : null,
          recommendedHotel: day.recommendedHotel,
          apiDestinationId: destId,
          // Later days stay at the same place: mark them as continuation days
          // so the map does not stack duplicate pins or connectors.
          isContinuationDay: day.dayNumber > 1,
          continuationOfTitle: day.dayNumber > 1 ? placeName : null,
          stops: [
            if (day.dayNumber == 1)
            ItineraryStop(
              time: '08:30 AM',
              title: placeName,
              description: details.isEmpty
                  ? description
                  : '$description\n$details',
              category: category,
              costEstimateUsd: 0,
              lat: explore.lat,
              lng: explore.lng,
              destinationId: destId,
              stayDurationType: explore.stayDurationType,
              islandGroup: explore.islandGroup,
            ),
          ],
        ),
    ];
  }


  ItineraryTrip generateCustomTrip({
    String? id,
    String? title,
    required String destination,
    required int daysCount,
    required String vibe,
    String? heroAsset,
    String? remoteImageUrl,
    double? centerLat,
    double? centerLng,
    bool includeFlights = false,
  }) {
    final tripId = id ?? 'davao_${DateTime.now().millisecondsSinceEpoch}';
    final effectiveHero = heroAsset ?? '';
    final cleanTitle = title ?? '$daysCount-Day $destination';

    final (clampedLat, clampedLng) = MapboxService.clampToDavaoRegion(
      centerLat ?? MapboxService.davaoCenterLat,
      centerLng ?? MapboxService.davaoCenterLng,
    );

    // Only real catalog places, with their real coordinates. There is no typed-in
    // route, schedule, meal stop or cost here: the stops are the catalog's places
    // for this destination, nearest first, and real travel legs come from the
    // route service when the trip is planned.
    final places = _catalogPlacesFor(
      destination,
      clampedLat,
      clampedLng,
      near: centerLat != null && centerLng != null,
      limit: daysCount * 3,
    );
    final perDay = places.isEmpty ? 1 : (places.length / daysCount).ceil().clamp(1, 3);
    final days = <ItineraryDay>[];
    for (var d = 1; d <= daysCount; d++) {
      final dayPlaces = places.skip((d - 1) * perDay).take(perDay).toList();
      final first = dayPlaces.firstOrNull;
      days.add(
        ItineraryDay(
          dayNumber: d,
          cityTitle: first == null ? 'Day $d' : 'Day $d \u2022 ${first.title}',
          summary: dayPlaces.isEmpty
              ? 'No places added to this day yet.'
              : '${dayPlaces.length} ${dayPlaces.length == 1 ? 'place' : 'places'} from the Lakbay catalog.',
          lat: first?.lat ?? clampedLat,
          lng: first?.lng ?? clampedLng,
          stops: [
            for (final place in dayPlaces)
              ItineraryStop(
                time: '',
                title: place.title,
                description: place.description ?? '',
                category: _stopCategoryFor(place),
                lat: place.lat,
                lng: place.lng,
                destinationId: place.apiDestinationId,
                stayDurationType: place.stayDurationType,
                islandGroup: place.islandGroup,
              ),
          ],
        ),
      );
    }

    return ItineraryTrip(
      id: tripId,
      title: cleanTitle,
      destination: destination,
      daysCount: daysCount,
      centerLat: clampedLat,
      centerLng: clampedLng,
      heroAsset: effectiveHero,
      vibeTag: vibe,
      // Nothing is invented here: no climate, no named experts, no schedules,
      // no airfare. Weather, stays and notes arrive from the live services.
      overviewText: '',
      bestMonths: '',
      avgTemp: '',
      expertName: '',
      expertTip: '',
      days: days,
      flights: const [],
      hotels: const <HotelOffer>[],
      remoteImageUrl: remoteImageUrl,
      isLocalOnly: true,
    );
  }

  /// Catalog places that belong to [destination] (matched by name, district or
  /// region), nearest to ([lat], [lng]) first. When nothing matches by name and
  /// [near] is true, the closest places within about 40 km are used instead.
  List<ExploreTrip> _catalogPlacesFor(
    String destination,
    double lat,
    double lng, {
    required bool near,
    required int limit,
  }) {
    const ignored = {
      'davao', 'region', 'island', 'city', 'the', 'and', 'trip', 'day', 'days',
      'tour', 'highlights', 'curated', 'multi', 'stop', 'custom',
    };
    final words = destination
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .where((w) => w.length > 3 && !ignored.contains(w) && int.tryParse(w) == null)
        .toSet();
    double distance(ExploreTrip t) =>
        MapboxService.haversineKm(lat, lng, t.lat, t.lng);

    var matched = words.isEmpty
        ? <ExploreTrip>[]
        : _allTrips.where((t) {
            final haystack =
                '${t.title} ${t.district ?? ''} ${t.regionName} ${t.tag ?? ''}'.toLowerCase();
            return words.any(haystack.contains);
          }).toList();
    if (matched.isEmpty && near) {
      matched = _allTrips.where((t) => distance(t) <= 40).toList();
    }
    matched.sort((a, b) => distance(a).compareTo(distance(b)));
    return matched.take(limit).toList();
  }

  String _stopCategoryFor(ExploreTrip place) {
    final label = '${place.tag ?? ''} ${place.title}'.toLowerCase();
    const nature = ['falls', 'waterfall', 'mountain', 'park', 'island', 'beach', 'lake', 'spring', 'farm', 'garden'];
    return nature.any(label.contains) ? 'nature' : 'sight';
  }


  /// Resolves the best origin label from manual selection, reverse-geocoded GPS,
  /// or user profile location. Empty when neither GPS nor manual start is set.
  String get effectiveOriginLabel {
    final manual = _manualOriginLabel?.trim() ?? '';
    if (manual.isNotEmpty) return manual;
    final profileCity = _profile.location.trim();
    if (profileCity.isNotEmpty) return profileCity;
    if (hasUserLocation) {
      return '${_userLat!.toStringAsFixed(3)}°, ${_userLng!.toStringAsFixed(3)}°';
    }
    return '';
  }

  /// A short name for the starting place to show in the header: a place
  /// name when there is one, "Pinned location" when only coordinates are
  /// known, and an empty string when no start is set.
  String get originDisplayName {
    final label = effectiveOriginLabel.trim();
    if (label.isEmpty) return '';
    final looksLikeCoordinates =
        RegExp(r'^-?\d+(\.\d+)?°?,\s*-?\d+(\.\d+)?°?$').hasMatch(label);
    return looksLikeCoordinates ? 'Pinned location' : label;
  }

  /// Where a trip starts, in a word or two ("Tubaon", "Pinned location"), for
  /// lines like "~34 min from Tubaon". Empty when no start is set.
  String get originShortName => originDisplayName.split(',').first.trim();

  /// Concise start label for top header pills: keeps 2-part names like
  /// "Tubaon, Tarragona" and trims multi-part geocoder strings ("New Visayas,
  /// Panabo, Davao del Norte, Philippines" -> "New Visayas, Panabo") or
  /// over-long names cleanly without mid-word truncation on narrow phones.
  String get originHeaderName {
    final full = originDisplayName.trim();
    if (full.isEmpty || full == 'Pinned location') return full;
    final parts = full
        .split(',')
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return full;
    if (parts.length >= 2) {
      final twoParts = '${parts[0]}, ${parts[1]}';
      if (twoParts.length <= 22) return twoParts;
    }
    return parts.first;
  }

  /// A travel time always says where it starts, so "~34 min" is never a guess
  /// about which start it means.
  String travelTimeLabel(num minutes) {
    final from = originShortName;
    return from.isEmpty ? '~$minutes min' : '~$minutes min from $from';
  }

  String? get resolvedOriginLabel {
    final label = effectiveOriginLabel.trim();
    return label.isEmpty ? null : label;
  }

  /// Great-circle distance in kilometers between the user GPS fix and `(lat, lng)`.
  double distanceKmFromUser(double lat, double lng) {
    if (!hasUserLocation) return 0;
    const earthRadiusKm = 6371.0;
    final dLat = (lat - _userLat!) * math.pi / 180.0;
    final dLng = (lng - _userLng!) * math.pi / 180.0;
    final lat1 = _userLat! * math.pi / 180.0;
    final lat2 = lat * math.pi / 180.0;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1) *
            math.cos(lat2) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * earthRadiusKm * math.asin(math.min(1.0, math.sqrt(a)));
  }

  /// Resolves a destination photo thumbnail (`imageUrl` / `imageAsset`) for a day marker.
  ({String? imageUrl, String imageAsset}) resolveDayMarkerMedia(
    ItineraryTrip trip,
    ItineraryDay day,
  ) {
    final candidates = allTrips;
    final titleLower = day.cityTitle.toLowerCase();
    ExploreTrip? matched;
    if (day.apiDestinationId != null) {
      for (final candidate in candidates) {
        if (candidate.apiDestinationId == day.apiDestinationId) {
          matched = candidate;
          break;
        }
      }
    }
    matched ??= () {
      ExploreTrip? best;
      double bestDist = double.infinity;
      for (final candidate in candidates) {
        final candidateLower = candidate.title.toLowerCase();
        if (titleLower.contains(candidateLower) ||
            candidateLower.contains(titleLower.split('—').first.trim())) {
          return candidate;
        }
        final dLat = candidate.lat - day.lat;
        final dLng = candidate.lng - day.lng;
        final distSq = dLat * dLat + dLng * dLng;
        if (distSq < bestDist) {
          bestDist = distSq;
          best = candidate;
        }
      }
      return bestDist < 0.08 ? best : null;
    }();

    final remote = (matched != null && matched.hasRemoteThumbnail)
        ? matched.thumbnailUrl
        : (trip.remoteImageUrl != null &&
                (trip.remoteImageUrl!.startsWith('http://') ||
                    trip.remoteImageUrl!.startsWith('https://'))
            ? trip.remoteImageUrl
            : null);
    final ownPhoto = matched?.localAssetPath ?? '';
    final asset = ownPhoto.isNotEmpty ? ownPhoto : trip.heroAsset;
    return (imageUrl: remote, imageAsset: asset);
  }

  bool _didAutoDetectOnShellEntry = false;

  /// Refreshes current GPS location silently on startup when permission is already granted.
  Future<bool> refreshCurrentLocationSilently({
    bool requireExistingGrant = false,
  }) async {
    try {
      final hasPermission = await locationService.hasGrantedPermission();
      if (!hasPermission &&
          (requireExistingGrant || locationService.customFetcher == null)) {
        return false;
      }
      if (!locationSharingEnabled) return false;
      final res = await locationService.captureCurrentLocation();
      if (!res.granted || res.lat == null || res.lng == null) {
        return false;
      }
      _userLat = res.lat;
      _userLng = res.lng;
      if (res.resolvedLabel != null && res.resolvedLabel!.trim().isNotEmpty) {
        _profile = _profile.copyWith(location: res.resolvedLabel!.trim());
      }
      _scheduleSaveState();
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Auto-detects GPS location once upon entering the main app shell when missing.
  Future<void> autoDetectLocationOnShellEntry() async {
    if (_didAutoDetectOnShellEntry) return;
    _didAutoDetectOnShellEntry = true;
    if (!locationSharingEnabled || hasUserLocation) return;
    try {
      final res = await locationService.captureCurrentLocation();
      if (!res.granted || res.lat == null || res.lng == null) {
        return;
      }
      _userLat = res.lat;
      _userLng = res.lng;
      if (res.resolvedLabel != null && res.resolvedLabel!.trim().isNotEmpty) {
        _profile = _profile.copyWith(location: res.resolvedLabel!.trim());
      }
      _scheduleSaveState();
      notifyListeners();
    } catch (_) {
      // Never block shell startup or clobber settings if platform GPS is unavailable.
    }
  }
}

extension _NullableLet<T> on T? {
  R? letOrNull<R>(R? Function(T) fn) => this == null ? null : fn(this as T);
}
