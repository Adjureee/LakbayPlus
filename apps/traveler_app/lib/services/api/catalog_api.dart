part of '../lakbay_api_catalog_service.dart';

mixin _CatalogApiMixin on _LakbayApiBase {
  /// Verified public-transport routes to a place (`GET /destinations/{id}/commute`).
  /// Returns null when the request fails, so the screen can say it could not
  /// check, and an empty list when no route has been verified yet.
  Future<List<CommuteRoute>?> fetchCommuteRoutes(int destinationId) async {
    final base = _base;
    if (base.isEmpty) return null;
    try {
      final res = await _client
          .get(Uri.parse('$base/destinations/$destinationId/commute'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 404) return const <CommuteRoute>[];
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      return [
        for (final raw in (decoded['routes'] as List? ?? const []))
          if (raw is Map<String, dynamic>) CommuteRoute.fromJson(raw),
      ];
    } catch (_) {
      return null;
    }
  }

  /// Live preference groups and normalized categories from `GET /destinations/facets`.
  Future<({List<PreferenceGroup> groups, List<CategoryFacet> categories})>
      fetchDestinationFacets() async {
    final base = _base;
    if (base.isEmpty) {
      return (groups: const <PreferenceGroup>[], categories: const <CategoryFacet>[]);
    }
    try {
      final res = await _client
          .get(Uri.parse('$base/destinations/facets'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) {
        return (groups: const <PreferenceGroup>[], categories: const <CategoryFacet>[]);
      }
      final decoded = jsonDecode(res.body);
      if (decoded is! Map) {
        return (groups: const <PreferenceGroup>[], categories: const <CategoryFacet>[]);
      }
      final rawGroups = decoded['groups'];
      final groups = rawGroups is List
          ? rawGroups
              .whereType<Map<String, dynamic>>()
              .map(PreferenceGroup.fromJson)
              .where((g) => g.key.isNotEmpty && g.label.isNotEmpty)
              .toList()
          : const <PreferenceGroup>[];
      final rawCategories = decoded['categories'];
      final categories = rawCategories is List
          ? rawCategories
              .whereType<Map<String, dynamic>>()
              .map(CategoryFacet.fromJson)
              .where((c) => c.key.isNotEmpty && c.label.isNotEmpty)
              .toList()
          : const <CategoryFacet>[];
      return (groups: groups, categories: categories);
    } catch (_) {
      return (groups: const <PreferenceGroup>[], categories: const <CategoryFacet>[]);
    }
  }

  /// The preference groups travelers can choose, with live counts. Empty when
  /// the server cannot be reached, so callers keep what they already have.
  Future<List<PreferenceGroup>> fetchPreferenceGroups() async {
    final facets = await fetchDestinationFacets();
    return facets.groups;
  }

  /// Fetches up to [limit] ranked places in a catalog category without calling AI.
  Future<List<TopPlaceRecommendation>> browsePlacesByCategory({
    String? category,
    String? province,
    double? userLat,
    double? userLng,
    int limit = 5,
  }) async {
    final base = _base;
    if (base.isEmpty) return const [];
    try {
      final params = <String, String>{
        'limit': limit.clamp(1, 5).toString(),
        if (category != null && category.trim().isNotEmpty)
          'category': category.trim(),
        if (province != null && province.trim().isNotEmpty)
          'province': province.trim(),
        if (userLat != null && userLng != null) 'lat': userLat.toString(),
        if (userLat != null && userLng != null) 'lng': userLng.toString(),
      };
      final uri =
          Uri.parse('$base/destinations/browse').replace(queryParameters: params);
      final res = await _client.get(uri).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return const [];
      final decoded = jsonDecode(res.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(TopPlaceRecommendation.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Fetches all active destinations across pages (`limit` per request).
  Future<List<ExploreTrip>> fetchActiveDestinations({int limit = 100}) {
    return fetchAllActiveDestinations(pageSize: limit);
  }

  Future<List<ExploreTrip>> fetchAllActiveDestinations({
    int pageSize = 100,
    int maxPages = 10,
  }) async {
    final base = _base;
    if (base.isEmpty) return const [];

    final collected = <ExploreTrip>[];
    final seenIds = <String>{};

    lastDestinationsFailureTransient = false;
    try {
      var failed = false;
      for (var page = 0; page < maxPages; page++) {
        final offset = page * pageSize;
        final uri = Uri.parse('$base/destinations?limit=$pageSize&offset=$offset');
        final res = await _client.get(uri).timeout(const Duration(seconds: 8));
        if (res.statusCode != 200) {
          failed = true;
          lastDestinationsFailureTransient =
              res.statusCode >= 500 || res.statusCode == 429;
          break;
        }

        final decoded = jsonDecode(res.body);
        final List<dynamic> rows;
        if (decoded is List) {
          rows = decoded;
        } else if (decoded is Map && decoded['items'] is List) {
          rows = decoded['items'] as List<dynamic>;
        } else {
          failed = true;
          break;
        }

        if (rows.isEmpty) break;
        for (final raw in rows) {
          if (raw is! Map) continue;
          final trip = _parseDestination(raw);
          if (trip == null || seenIds.contains(trip.id)) continue;
          seenIds.add(trip.id);
          collected.add(trip);
        }
        if (rows.length < pageSize) break;
      }
      lastDestinationsFetchFailed = failed && collected.isEmpty;
      return collected;
    } catch (e) {
      lastDestinationsFetchFailed = collected.isEmpty;
      // No answer (timeout or network error) may clear by itself.
      lastDestinationsFailureTransient =
          e is TimeoutException || e is http.ClientException;
      return collected;
    }
  }

  /// Fetches admin-curated featured Top Davao Picks from `GET /destinations/featured`.
  Future<List<ExploreTrip>> fetchFeaturedDestinations({int limit = 10}) async {
    final base = _base;
    if (base.isEmpty) return const [];
    try {
      final res = await _client
          .get(Uri.parse('$base/destinations/featured?limit=$limit'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const [];
      final decoded = jsonDecode(res.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map(_parseDestination)
          .whereType<ExploreTrip>()
          .toList();
    } catch (_) {
      return const [];
    }
  }

  ExploreTrip? _parseDestination(Map raw) {
    final idStr = (raw['destination_id'] ?? raw['id'] ?? '').toString().trim();
    final destId = int.tryParse(idStr);
    final name = (raw['name'] ?? '').toString().trim();
    final lat = _toDouble(raw['lat'] ?? raw['latitude']);
    final lng = _toDouble(raw['lng'] ?? raw['longitude']);
    if (idStr.isEmpty || name.isEmpty || lat == null || lng == null) return null;

    final district = (raw['district'] ?? raw['location'] ?? '').toString().trim();
    final category = (raw['category'] ?? '').toString().trim();
    final imageUrl = (raw['image_url'] ?? '').toString().trim();
    final description = (raw['description'] ?? '').toString().trim();
    final activities = (raw['activities'] ?? '').toString().trim();
    final estimatedCostPhp = _toDouble(raw['estimated_cost']);
    final entranceFee = (raw['entrance_fee'] ?? '').toString().trim();
    final overnightFee = (raw['overnight_fee'] ?? '').toString().trim();
    final operatingHours = (raw['operating_hours'] ?? '').toString().trim();
    final bestTime = (raw['best_time_to_visit'] ?? '').toString().trim();
    final travelNotes = (raw['travel_notes'] ?? '').toString().trim();
    final whatToBring = (raw['what_to_bring'] ?? '').toString().trim();
    final trail = (raw['access_trail_polyline'] ?? '').toString().trim();
    final stayDurationRaw =
        (raw['stay_duration_type'] ?? '').toString().trim().toLowerCase();
    final islandGroupRaw =
        (raw['island_group'] ?? '').toString().trim().toLowerCase();
    final mediaUrlRaw = (raw['media_url'] ?? '').toString().trim();
    final mediaTypeRaw = (raw['media_type'] ?? '').toString().trim().toLowerCase();
    final mediaDurationSeconds = _toDouble(raw['media_duration_seconds']);
    final howToGetThere = (raw['how_to_get_there'] ?? '').toString().trim();
    final estimatedTravelTime =
        (raw['estimated_travel_time'] ?? '').toString().trim();
    final parkingNote = (raw['parking_note'] ?? '').toString().trim();
    final transportAccessibility =
        (raw['transport_accessibility'] ?? '').toString().trim();
    final typicalVisitMinMinutes =
        (raw['typical_visit_min_minutes'] as num?)?.toInt();
    final typicalVisitMaxMinutes =
        (raw['typical_visit_max_minutes'] as num?)?.toInt();
    final stayDuration = normalizeStayDurationType(
      stayDurationRaw,
      category: category,
      overnightFee: overnightFee,
    );

    return ExploreTrip(
      locale: 'en',
      id: 'api_$idStr',
      title: name,
      days: 1,
      lat: lat,
      lng: lng,
      thumbnailUrl: imageUrl,
      tag: category.isNotEmpty ? category : 'Place',
      apiDestinationId: destId,
      islandGroup: islandGroupRaw.isNotEmpty ? islandGroupRaw : null,
      stayDurationType: stayDuration,
      mediaUrl: mediaUrlRaw.isNotEmpty ? mediaUrlRaw : null,
      mediaType: mediaTypeRaw.isNotEmpty ? mediaTypeRaw : null,
      mediaDurationSeconds: mediaDurationSeconds,
      description: description.isNotEmpty ? description : null,
      district: district.isNotEmpty ? district : null,
      activities: activities.isNotEmpty ? activities : null,
      estimatedCostPhp: estimatedCostPhp,
      entranceFee: entranceFee.isNotEmpty ? entranceFee : null,
      overnightFee: overnightFee.isNotEmpty ? overnightFee : null,
      operatingHours: operatingHours.isNotEmpty ? operatingHours : null,
      bestTimeToVisit: bestTime.isNotEmpty ? bestTime : null,
      travelNotes: travelNotes.isNotEmpty ? travelNotes : null,
      whatToBring: whatToBring.isNotEmpty ? whatToBring : null,
      accessTrailPolyline: trail.isNotEmpty ? trail : null,
      howToGetThere: howToGetThere.isNotEmpty ? howToGetThere : null,
      estimatedTravelTime:
          estimatedTravelTime.isNotEmpty ? estimatedTravelTime : null,
      parkingNote: parkingNote.isNotEmpty ? parkingNote : null,
      transportAccessibility:
          transportAccessibility.isNotEmpty ? transportAccessibility : null,
      typicalVisitMinMinutes: typicalVisitMinMinutes,
      typicalVisitMaxMinutes: typicalVisitMaxMinutes,
    );
  }

  /// Pulls live admin-maintained accommodations and transportation rates for a
  /// synced backend destination (`/destinations/{id}/accommodations` & `/transportations`).
  Future<({List<HotelOffer> hotels, List<AdminTransportRate> transports})>
      fetchDestinationMarketRates(
    int destinationId, {
    String city = 'Davao Region',
    String fallbackImageAsset = 'assets/home_backdrops/01-samal-island.jpg',
    String? remoteImageUrl,
    // Where the trip is: hotels without their own pin are shown here.
    required double lat,
    required double lng,
    double phpPerUsd = 57.0,
  }) async {
    final base = _base;
    if (base.isEmpty) {
      return (hotels: const <HotelOffer>[], transports: const <AdminTransportRate>[]);
    }

    try {
      final results = await Future.wait([
        _client
            .get(Uri.parse('$base/destinations/$destinationId/accommodations'))
            .timeout(const Duration(seconds: 8)),
        _client
            .get(Uri.parse('$base/destinations/$destinationId/transportations'))
            .timeout(const Duration(seconds: 8)),
      ]);

      final hotels = <HotelOffer>[];
      final accRes = results[0];
      if (accRes.statusCode == 200) {
        final decoded = jsonDecode(accRes.body);
        if (decoded is List) {
          for (final raw in decoded) {
            if (raw is! Map) continue;
            if (raw['is_available'] == false) continue;
            final accId = (raw['accommodation_id'] as num?)?.toInt();
            final name = (raw['name'] ?? '').toString().trim();
            if (name.isEmpty) continue;
            final price = _toDouble(raw['price']);
            final roomType = (raw['room_type'] ?? '').toString().trim();
            final unit = (raw['charging_unit'] ?? '').toString().trim();
            hotels.add(
              HotelOffer(
                id: 'acc_${accId ?? hotels.length + 1}',
                name: name,
                city: city,
                // Only what the catalog says: no rating, stars, unit or
                // capacity is made up, and no price means "not listed".
                pricePhp: (price != null && price > 0) ? price : null,
                chargingUnit: unit.isEmpty ? null : unit,
                capacity: (raw['capacity'] as num?)?.toInt(),
                facilities: [if (roomType.isNotEmpty) roomType],
                sourceLabel: 'Lakbay catalog',
                lat: lat,
                lng: lng,
                apiAccommodationId: accId,
              ),
            );
          }
        }
      }

      final transports = <AdminTransportRate>[];
      final trRes = results[1];
      if (trRes.statusCode == 200) {
        final decoded = jsonDecode(trRes.body);
        if (decoded is List) {
          for (final raw in decoded) {
            if (raw is! Map<String, dynamic>) continue;
            if (raw['is_available'] == false) continue;
            transports.add(AdminTransportRate.fromApi(raw));
          }
        }
      }

      return (hotels: hotels, transports: transports);
    } catch (_) {
      return (hotels: const <HotelOffer>[], transports: const <AdminTransportRate>[]);
    }
  }

}
