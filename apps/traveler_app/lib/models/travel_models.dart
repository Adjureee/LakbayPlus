import '../core/plain_words.dart';

// Core domain models for Lakbay+ — Davao Region (Region XI) AI Travel Planner.

import 'timeline_models.dart';
import 'weather_models.dart';

enum TransportMode { flight, train, car, bus, ferry }

TransportMode _transportModeFromName(String? value) {
  for (final mode in TransportMode.values) {
    if (mode.name == value) return mode;
  }
  return TransportMode.car;
}

class GeoPoint {
  final double lat;
  final double lng;
  final String? label;
  final TransportMode legMode;
  final int? dayNumber;

  const GeoPoint({
    required this.lat,
    required this.lng,
    this.label,
    this.legMode = TransportMode.car,
    this.dayNumber,
  });

  Map<String, dynamic> toJson() => {
        'lat': lat,
        'lng': lng,
        if (label != null) 'label': label,
        'legMode': legMode.name,
        if (dayNumber != null) 'dayNumber': dayNumber,
      };

  factory GeoPoint.fromJson(Map<String, dynamic> json) => GeoPoint(
        lat: (json['lat'] as num?)?.toDouble() ?? 0.0,
        lng: (json['lng'] as num?)?.toDouble() ?? 0.0,
        label: json['label'] as String?,
        legMode: _transportModeFromName(json['legMode'] as String?),
        dayNumber: (json['dayNumber'] as num?)?.toInt(),
      );
}

enum MapboxStylePreset {
  outdoors(
    id: 'outdoors-v12',
    title: 'Outdoors',
    subtitle: 'Topographic terrain & trails',
  ),
  satelliteStreets(
    id: 'satellite-streets-v12',
    title: 'Satellite',
    subtitle: 'Aerial imagery & coral reefs',
  ),
  coastalLight(
    id: 'light-v11',
    title: 'Coastal Light',
    subtitle: 'Minimalist Lakbay+ street map',
  ),
  navigationDay(
    id: 'navigation-day-v1',
    title: 'Traffic',
    subtitle: 'Daytime roads with live traffic',
  ),
  navigationNight(
    id: 'navigation-night-v1',
    title: 'Night Nav',
    subtitle: 'High-contrast evening transit',
  );

  final String id;
  final String title;
  final String subtitle;

  const MapboxStylePreset({
    required this.id,
    required this.title,
    required this.subtitle,
  });
}

class BackdropItem {
  final String id;
  final String place;
  final String country;
  final String photographer;
  final String unsplashUrl;

  const BackdropItem({
    required this.id,
    required this.place,
    required this.country,
    required this.photographer,
    required this.unsplashUrl,
  });

  String get localAssetPath => 'assets/home_backdrops/$id.jpg';

  factory BackdropItem.fromJson(Map<String, dynamic> json) {
    return BackdropItem(
      id: json['id'] as String? ?? '01-samal-island',
      place: json['place'] as String? ?? 'Samal Island',
      country: json['country'] as String? ?? 'Davao Region',
      photographer: json['photographer'] as String? ?? 'Unsplash',
      unsplashUrl: json['unsplashUrl'] as String? ?? '',
    );
  }
}

class ExploreTrip {
  final String locale;
  final String id;
  final String title;
  final int days;
  final double lat;
  final double lng;
  final String thumbnailUrl;
  final String? tag;

  // Live backend destination metadata (populated when synced with FastAPI).
  final int? apiDestinationId;
  final String? description;
  final String? district;
  final String? activities;
  final double? estimatedCostPhp;
  final String? entranceFee;
  final String? overnightFee;
  final String? operatingHours;
  final String? bestTimeToVisit;
  final String? travelNotes;
  final String? whatToBring;
  final String? islandGroup;
  final String? stayDurationType;
  final String? mediaUrl;
  final String? mediaType;
  final double? mediaDurationSeconds;

  /// The on-foot access trail drawn by an admin (an encoded polyline), or null
  /// when the place has none.
  final String? accessTrailPolyline;
  final String? howToGetThere;
  final String? estimatedTravelTime;
  final String? parkingNote;
  final String? transportAccessibility;
  final int? typicalVisitMinMinutes;
  final int? typicalVisitMaxMinutes;

  const ExploreTrip({
    required this.locale,
    required this.id,
    required this.title,
    this.days = 1,
    required this.lat,
    required this.lng,
    required this.thumbnailUrl,
    this.tag,
    this.apiDestinationId,
    this.description,
    this.district,
    this.activities,
    this.estimatedCostPhp,
    this.entranceFee,
    this.overnightFee,
    this.operatingHours,
    this.bestTimeToVisit,
    this.travelNotes,
    this.whatToBring,
    this.islandGroup,
    this.stayDurationType,
    this.mediaUrl,
    this.mediaType,
    this.mediaDurationSeconds,
    this.accessTrailPolyline,
    this.howToGetThere,
    this.estimatedTravelTime,
    this.parkingNote,
    this.transportAccessibility,
    this.typicalVisitMinMinutes,
    this.typicalVisitMaxMinutes,
  });

  bool get isApiBacked => apiDestinationId != null || id.startsWith('api_');

  bool get hasRemoteThumbnail =>
      thumbnailUrl.startsWith('http://') || thumbnailUrl.startsWith('https://');

  bool get hasPlayableClip =>
      (mediaUrl ?? '').startsWith('http') &&
      (mediaType == 'gif' || mediaType == 'video');

  bool get hasOvernightOption => (overnightFee ?? '').trim().isNotEmpty;

  String get localAssetPath => ownPhotoAssetFor(title);

  /// Normalizes backend or CSV stay duration types into canonical keys, or null
  /// when the data does not explicitly specify one.
  String? get normalizedStayDurationType => normalizeStayDurationType(
        stayDurationType,
        category: tag ?? '',
        overnightFee: overnightFee ?? '',
      );

  /// Human-friendly typical visit length label displayed on single-place cards.
  String? get stayDurationLabel => switch (normalizedStayDurationType) {
        'short' => '1–2 hrs',
        'half_day' => 'Half day',
        'full_day' => 'Full day',
        'overnight' => 'Overnight stay',
        'multi_day' => 'Multi-day',
        _ => null,
      };

  /// Explicit clock metadata copy (never bare "Half day" or fabricated).
  String? get typicalVisitLabel =>
      stayDurationLabel == null ? null : 'Typical visit: $stayDurationLabel';

  /// Clean municipality/district subtitle for Explore place cards.
  String get municipalityLabel {
    final d = district?.trim() ?? '';
    return d.isNotEmpty ? d : regionName;
  }

  String get regionName {
    final lower = '${title.toLowerCase()} ${(district ?? '').toLowerCase()}';
    final ig = (islandGroup ?? '').toLowerCase();
    if (ig == 'samal' ||
        ig == 'talikud' ||
        lower.contains('samal') ||
        lower.contains('igacos') ||
        lower.contains('talikud') ||
        lower.contains('pearl farm')) {
      return PlainWords.samal;
    }
    if (ig == 'balut' || lower.contains('balut') || lower.contains('sarangani')) {
      return 'Davao Occidental';
    }
    if (lower.contains('mati') ||
        lower.contains('dahican') ||
        lower.contains('aliwagwag') ||
        lower.contains('cape san agustin') ||
        lower.contains('oriental') ||
        lower.contains('baganga')) {
      return 'Davao Oriental';
    }
    if (lower.contains('apo') ||
        lower.contains('kapatagan') ||
        lower.contains('digos') ||
        lower.contains('passig') ||
        lower.contains('sta. cruz')) {
      return 'Davao del Sur';
    }
    if (lower.contains('maragusan') ||
        lower.contains('kopiat') ||
        lower.contains('monkayo') ||
        lower.contains('nabunturan')) {
      return 'Davao de Oro';
    }
    if (lower.contains('tagum') ||
        lower.contains('carmen') ||
        lower.contains('kapalong') ||
        lower.contains('panabo')) {
      return 'Davao del Norte';
    }
    if (lower.contains('davao city') ||
        lower.contains('eagle') ||
        lower.contains('malagos') ||
        lower.contains('eden') ||
        lower.contains('calinan') ||
        lower.contains('toril') ||
        lower.contains("people's park") ||
        lower.contains('peoples park') ||
        lower.contains('san pedro') ||
        lower.contains('poblacion') ||
        lower.contains('marilog') ||
        lower.contains('buda')) {
      return 'Davao City';
    }
    final d = district?.trim() ?? '';
    return d.isNotEmpty ? d : PlainWords.region;
  }

  /// Base estimate in USD (repository formats into PHP ₱ at 57.0 default or live FX).
  int get estimatedPriceUsd {
    if (estimatedCostPhp != null && estimatedCostPhp! > 0) {
      return (estimatedCostPhp! / 57.0).round().clamp(15, 2500);
    }
    return (days * 72) + (id.hashCode.abs() % 95);
  }

  ExploreTrip copyWith({
    String? tag,
    int? days,
    double? lat,
    double? lng,
    String? thumbnailUrl,
    String? islandGroup,
    String? stayDurationType,
    String? mediaUrl,
    String? mediaType,
    double? mediaDurationSeconds,
  }) {
    return ExploreTrip(
      locale: locale,
      id: id,
      title: title,
      days: days ?? this.days,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      tag: tag ?? this.tag,
      apiDestinationId: apiDestinationId,
      description: description,
      district: district,
      activities: activities,
      estimatedCostPhp: estimatedCostPhp,
      entranceFee: entranceFee,
      overnightFee: overnightFee,
      operatingHours: operatingHours,
      bestTimeToVisit: bestTimeToVisit,
      travelNotes: travelNotes,
      whatToBring: whatToBring,
      islandGroup: islandGroup ?? this.islandGroup,
      stayDurationType: stayDurationType ?? this.stayDurationType,
      mediaUrl: mediaUrl ?? this.mediaUrl,
      mediaType: mediaType ?? this.mediaType,
      mediaDurationSeconds: mediaDurationSeconds ?? this.mediaDurationSeconds,
      accessTrailPolyline: accessTrailPolyline,
    );
  }

  Map<String, dynamic> toJson() => {
        'locale': locale,
        'id': id,
        'title': title,
        'days': days,
        'lat': lat,
        'lng': lng,
        'thumbnailUrl': thumbnailUrl,
        if (tag != null) 'tag': tag,
        if (apiDestinationId != null) 'apiDestinationId': apiDestinationId,
        if (description != null) 'description': description,
        if (district != null) 'district': district,
        if (activities != null) 'activities': activities,
        if (estimatedCostPhp != null) 'estimatedCostPhp': estimatedCostPhp,
        if (entranceFee != null) 'entranceFee': entranceFee,
        if (overnightFee != null) 'overnightFee': overnightFee,
        if (operatingHours != null) 'operatingHours': operatingHours,
        if (bestTimeToVisit != null) 'bestTimeToVisit': bestTimeToVisit,
        if (travelNotes != null) 'travelNotes': travelNotes,
        if (whatToBring != null) 'whatToBring': whatToBring,
        if (islandGroup != null) 'islandGroup': islandGroup,
        if (stayDurationType != null) 'stayDurationType': stayDurationType,
        if (mediaUrl != null) 'mediaUrl': mediaUrl,
        if (mediaType != null) 'mediaType': mediaType,
        if (mediaDurationSeconds != null)
          'mediaDurationSeconds': mediaDurationSeconds,
        if (accessTrailPolyline != null)
          'accessTrailPolyline': accessTrailPolyline,
      };

  factory ExploreTrip.fromJson(Map<String, dynamic> json) {
    return ExploreTrip(
      accessTrailPolyline: json['accessTrailPolyline'] as String?,
      locale: json['locale'] as String? ?? 'en',
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      days: (json['days'] as num?)?.toInt() ?? 1,
      lat: (json['lat'] as num?)?.toDouble() ?? 7.0731,
      lng: (json['lng'] as num?)?.toDouble() ?? 125.6128,
      thumbnailUrl: json['thumbnailUrl'] as String? ?? '',
      tag: json['tag'] as String?,
      apiDestinationId: (json['apiDestinationId'] as num?)?.toInt(),
      description: json['description'] as String?,
      district: json['district'] as String?,
      activities: json['activities'] as String?,
      estimatedCostPhp: (json['estimatedCostPhp'] as num?)?.toDouble(),
      entranceFee: json['entranceFee'] as String?,
      overnightFee: json['overnightFee'] as String?,
      operatingHours: json['operatingHours'] as String?,
      bestTimeToVisit: json['bestTimeToVisit'] as String?,
      travelNotes: json['travelNotes'] as String?,
      whatToBring: json['whatToBring'] as String?,
      islandGroup: json['islandGroup'] as String?,
      stayDurationType: json['stayDurationType'] as String?,
      mediaUrl: json['mediaUrl'] as String?,
      mediaType: json['mediaType'] as String?,
      mediaDurationSeconds: (json['mediaDurationSeconds'] as num?)?.toDouble(),
    );
  }
}

/// Normalizes explicit stay duration strings across DB, CSV, and API payloads.
/// Returns null when empty or unknown instead of fabricating a duration.
String? normalizeStayDurationType(
  String? raw, {
  String category = '',
  String overnightFee = '',
}) {
  final cleanedRaw = (raw ?? '').trim().toLowerCase();
  if (cleanedRaw.isEmpty) return null;
  final text = cleanedRaw.replaceAll('-', '_').replaceAll(RegExp(r'\s+'), '_');
  if (text == 'short' ||
      text == 'half_day' ||
      text == 'full_day' ||
      text == 'overnight' ||
      text == 'multi_day') {
    return text;
  }
  if (text.contains('short') ||
      cleanedRaw.contains('1-2 hour') ||
      cleanedRaw.contains('1–2 hour') ||
      text.contains('1_2_hour')) {
    return 'short';
  }
  if (text == 'half' || text.contains('half_day') || text.contains('half')) {
    return 'half_day';
  }
  if (text == 'full' || text.contains('full_day') || text.contains('full')) {
    return 'full_day';
  }
  if (text.contains('multi')) return 'multi_day';
  if (text.contains('overnight')) return 'overnight';
  return null;
}

/// Curated multi-place starter route in Explore that pre-fills the Trip Tray.
class SuggestedRoute {
  final String id;
  final String title;
  final List<String> destinationIds;
  /// How many days the route is meant for, or null when the data does not say.
  final int? suggestedDays;

  const SuggestedRoute({
    required this.id,
    required this.title,
    required this.destinationIds,
    this.suggestedDays,
  });

  factory SuggestedRoute.fromJson(Map<String, dynamic> json) {
    final idsRaw = json['destination_ids'] as List<dynamic>? ??
        json['destinationIds'] as List<dynamic>? ??
        const [];
    return SuggestedRoute(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? 'Suggested route').toString(),
      destinationIds: idsRaw.map((e) => e.toString()).toList(),
      suggestedDays:
          ((json['suggested_days'] ?? json['suggestedDays']) as num?)?.toInt(),
    );
  }
}

class DiscoverySectionItem {
  final String tripId;
  final String tag;

  const DiscoverySectionItem({
    required this.tripId,
    required this.tag,
  });

  factory DiscoverySectionItem.fromJson(Map<String, dynamic> json) {
    return DiscoverySectionItem(
      tripId: json['tripId'] as String? ?? '',
      tag: json['tag'] as String? ?? '✨',
    );
  }
}

class DiscoverySection {
  final String id;
  final String title;
  final String subtitle;
  final List<DiscoverySectionItem> items;

  const DiscoverySection({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.items,
  });

  factory DiscoverySection.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'] as List<dynamic>? ?? const [];
    return DiscoverySection(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      subtitle: json['subtitle'] as String? ?? '',
      items: rawItems
          .whereType<Map<String, dynamic>>()
          .map(DiscoverySectionItem.fromJson)
          .toList(),
    );
  }
}

class CityDescription {
  final String city;
  final String country;
  final String description;
  final String? longDescription;

  /// Weather code for this city, or null: there is no weather unless a forecast gave one.
  final int? wmoWeatherCode;

  const CityDescription({
    required this.city,
    required this.country,
    required this.description,
    this.longDescription,
    this.wmoWeatherCode,
  });

  factory CityDescription.fromJson(Map<String, dynamic> json) {
    return CityDescription(
      city: json['city'] as String? ?? '',
      country: json['country'] as String? ?? '',
      description: json['description'] as String? ?? '',
    );
  }

  CityDescription copyWith({String? longDescription, int? wmoWeatherCode}) {
    return CityDescription(
      city: city,
      country: country,
      description: description,
      longDescription: longDescription ?? this.longDescription,
      wmoWeatherCode: wmoWeatherCode ?? this.wmoWeatherCode,
    );
  }
}

class OnboardingOption {
  final String id;
  final Map<String, String> labels;

  const OnboardingOption({
    required this.id,
    required this.labels,
  });

  String labelFor(String locale) => labels[locale] ?? labels['en'] ?? id;

  factory OnboardingOption.fromJson(Map<String, dynamic> json) {
    final rawLabel = json['label'] as Map<String, dynamic>? ?? const {};
    return OnboardingOption(
      id: json['id'] as String? ?? '',
      labels: rawLabel.map((k, v) => MapEntry(k, v.toString())),
    );
  }
}

class OnboardingStep {
  final String stepId;
  final String type;
  final String phaseId;
  final Map<String, String> prompts;
  final Map<String, String> ctaLabels;
  final List<OnboardingOption> options;

  const OnboardingStep({
    required this.stepId,
    required this.type,
    required this.phaseId,
    required this.prompts,
    required this.ctaLabels,
    required this.options,
  });

  String promptFor(String locale) => prompts[locale] ?? prompts['en'] ?? '';

  String ctaFor(String locale) =>
      ctaLabels[locale] ?? ctaLabels['en'] ?? 'Continue';

  factory OnboardingStep.fromJson(Map<String, dynamic> json) {
    final rawPrompt = json['prompt'] as Map<String, dynamic>? ?? const {};
    final rawCta = (json['cta'] as Map<String, dynamic>?)?['label']
            as Map<String, dynamic>? ??
        const {};
    final rawOptions = json['options'] as List<dynamic>? ?? const [];

    return OnboardingStep(
      stepId: json['stepId'] as String? ?? '',
      type: json['type'] as String? ?? 'info',
      phaseId: json['phaseId'] as String? ?? 'phase_intro',
      prompts: rawPrompt.map((k, v) => MapEntry(k, v.toString())),
      ctaLabels: rawCta.map((k, v) => MapEntry(k, v.toString())),
      options: rawOptions
          .whereType<Map<String, dynamic>>()
          .map(OnboardingOption.fromJson)
          .toList(),
    );
  }
}

class TripChecklistItem {
  final String id;
  final String label;
  final String? category;
  final bool checked;

  const TripChecklistItem({
    required this.id,
    required this.label,
    this.category,
    this.checked = false,
  });

  TripChecklistItem copyWith({
    String? id,
    String? label,
    String? category,
    bool? checked,
  }) {
    return TripChecklistItem(
      id: id ?? this.id,
      label: label ?? this.label,
      category: category ?? this.category,
      checked: checked ?? this.checked,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        if (category != null && category!.isNotEmpty) 'category': category,
        'checked': checked,
      };

  factory TripChecklistItem.fromJson(Map<String, dynamic> json) =>
      TripChecklistItem(
        id: (json['id'] ?? '').toString(),
        label: (json['label'] ?? '').toString(),
        category: json['category']?.toString(),
        checked: json['checked'] == true,
      );
}

class ItineraryStop {
  final String time;
  final String title;
  final String description;
  final String category; // 'sightseeing', 'food', 'transit', 'stay', 'rest', 'sight', 'nature'
  final double costEstimateUsd;
  final double lat;
  final double lng;
  final int? destinationId;
  final String? stayDurationType;
  final String? islandGroup;
  final int? travelFromPrevMinutes;
  final double? travelFromPrevKm;
  final TransportMode? travelFromPrevMode;
  final bool isSeaCrossingFromPrev;
  final int? durationMinutes;
  final String? notes;
  final String? whyThisFits;
  final String? localTip;
  final bool isPinned;
  final String? timeBasis; // confirmed | estimated | provisional | unknown
  final String? durationBasis;
  final String? legBasis;
  final String? costBasis;

  const ItineraryStop({
    required this.time,
    required this.title,
    required this.description,
    required this.category,
    this.costEstimateUsd = 0,
    required this.lat,
    required this.lng,
    this.destinationId,
    this.stayDurationType,
    this.islandGroup,
    this.travelFromPrevMinutes,
    this.travelFromPrevKm,
    this.travelFromPrevMode,
    this.isSeaCrossingFromPrev = false,
    this.durationMinutes,
    this.notes,
    this.whyThisFits,
    this.localTip,
    this.isPinned = false,
    this.timeBasis,
    this.durationBasis,
    this.legBasis,
    this.costBasis,
  });

  ItineraryStop copyWith({
    String? time,
    String? title,
    String? description,
    String? category,
    double? costEstimateUsd,
    double? lat,
    double? lng,
    int? destinationId,
    String? stayDurationType,
    String? islandGroup,
    int? travelFromPrevMinutes,
    double? travelFromPrevKm,
    TransportMode? travelFromPrevMode,
    bool? isSeaCrossingFromPrev,
    int? durationMinutes,
    String? notes,
    String? whyThisFits,
    String? localTip,
    bool? isPinned,
    String? timeBasis,
    String? durationBasis,
    String? legBasis,
    String? costBasis,
  }) {
    return ItineraryStop(
      time: time ?? this.time,
      title: title ?? this.title,
      description: description ?? this.description,
      category: category ?? this.category,
      costEstimateUsd: costEstimateUsd ?? this.costEstimateUsd,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      destinationId: destinationId ?? this.destinationId,
      stayDurationType: stayDurationType ?? this.stayDurationType,
      islandGroup: islandGroup ?? this.islandGroup,
      travelFromPrevMinutes:
          travelFromPrevMinutes ?? this.travelFromPrevMinutes,
      travelFromPrevKm: travelFromPrevKm ?? this.travelFromPrevKm,
      travelFromPrevMode: travelFromPrevMode ?? this.travelFromPrevMode,
      isSeaCrossingFromPrev:
          isSeaCrossingFromPrev ?? this.isSeaCrossingFromPrev,
      durationMinutes: durationMinutes ?? this.durationMinutes,
      notes: notes ?? this.notes,
      whyThisFits: whyThisFits ?? this.whyThisFits,
      localTip: localTip ?? this.localTip,
      isPinned: isPinned ?? this.isPinned,
      timeBasis: timeBasis ?? this.timeBasis,
      durationBasis: durationBasis ?? this.durationBasis,
      legBasis: legBasis ?? this.legBasis,
      costBasis: costBasis ?? this.costBasis,
    );
  }

  Map<String, dynamic> toJson() => {
        'time': time,
        'title': title,
        'description': description,
        'category': category,
        'costEstimateUsd': costEstimateUsd,
        'lat': lat,
        'lng': lng,
        if (destinationId != null) 'destinationId': destinationId,
        if (stayDurationType != null) 'stayDurationType': stayDurationType,
        if (islandGroup != null) 'islandGroup': islandGroup,
        if (travelFromPrevMinutes != null)
          'travelFromPrevMinutes': travelFromPrevMinutes,
        if (travelFromPrevKm != null) 'travelFromPrevKm': travelFromPrevKm,
        if (travelFromPrevMode != null)
          'travelFromPrevMode': travelFromPrevMode!.name,
        if (isSeaCrossingFromPrev)
          'isSeaCrossingFromPrev': isSeaCrossingFromPrev,
        if (durationMinutes != null) 'durationMinutes': durationMinutes,
        if (notes != null && notes!.isNotEmpty) 'notes': notes,
        if (whyThisFits != null && whyThisFits!.isNotEmpty)
          'whyThisFits': whyThisFits,
        if (localTip != null && localTip!.isNotEmpty) 'localTip': localTip,
        if (isPinned) 'isPinned': isPinned,
        if (timeBasis != null) 'timeBasis': timeBasis,
        if (durationBasis != null) 'durationBasis': durationBasis,
        if (legBasis != null) 'legBasis': legBasis,
        if (costBasis != null) 'costBasis': costBasis,
      };

  factory ItineraryStop.fromJson(Map<String, dynamic> json) {
    final rawTime = (json['time'] as String?)?.trim();
    return ItineraryStop(
      time: (rawTime != null && rawTime.isNotEmpty)
          ? rawTime
          : 'Time unconfirmed',
      title: json['title'] as String? ?? '',
      description: json['description'] as String? ?? '',
      category: json['category'] as String? ?? 'sight',
      costEstimateUsd: (json['costEstimateUsd'] as num?)?.toDouble() ?? 0,
      lat: (json['lat'] as num?)?.toDouble() ?? 7.0731,
      lng: (json['lng'] as num?)?.toDouble() ?? 125.6128,
      destinationId: (json['destinationId'] as num?)?.toInt(),
      stayDurationType: json['stayDurationType'] as String?,
      islandGroup: json['islandGroup'] as String?,
      travelFromPrevMinutes: (json['travelFromPrevMinutes'] as num?)?.toInt(),
      travelFromPrevKm: (json['travelFromPrevKm'] as num?)?.toDouble(),
      travelFromPrevMode: json['travelFromPrevMode'] != null
          ? _transportModeFromName(json['travelFromPrevMode'] as String?)
          : null,
      isSeaCrossingFromPrev: json['isSeaCrossingFromPrev'] == true,
      durationMinutes: (json['durationMinutes'] as num?)?.toInt() ??
          (json['duration_minutes'] as num?)?.toInt(),
      notes: json['notes'] as String?,
      whyThisFits: (json['whyThisFits'] ?? json['why_this_fits']) as String?,
      localTip: (json['localTip'] ?? json['local_tip']) as String?,
      isPinned: json['isPinned'] == true || json['is_pinned'] == true,
      timeBasis: (json['timeBasis'] ?? json['time_basis']) as String?,
      durationBasis:
          (json['durationBasis'] ?? json['duration_basis']) as String?,
      legBasis: (json['legBasis'] ?? json['leg_basis']) as String?,
      costBasis: (json['costBasis'] ?? json['cost_basis']) as String?,
    );
  }
}

/// A stay from the Lakbay catalog. Anything the catalog does not say is null,
/// and the screen says "not listed" instead of inventing it.
class HotelOffer {
  final String id;
  final String name;
  final String city;

  /// Guest rating, or null: the catalog has none, so none is shown.
  final double? rating;
  final int? stars;

  /// The catalog price in pesos, or null when no price is listed.
  final double? pricePhp;

  /// What the price is for, for example `per_room_per_night`, or null when the
  /// catalog does not say. A unit is never assumed.
  final String? chargingUnit;
  final int? capacity;
  final List<String> facilities;

  /// Where the information comes from.
  final String sourceLabel;
  final String imageAsset;
  final String? remoteImageUrl;
  final double lat;
  final double lng;
  final int? apiAccommodationId;

  const HotelOffer({
    required this.id,
    required this.name,
    required this.city,
    this.rating,
    this.stars,
    this.pricePhp,
    this.chargingUnit,
    this.capacity,
    this.facilities = const [],
    this.sourceLabel = 'Lakbay catalog',
    this.imageAsset = '',
    this.remoteImageUrl,
    required this.lat,
    required this.lng,
    this.apiAccommodationId,
  });

  /// True only when the catalog says the price is per night.
  bool get isPricedPerNight =>
      pricePhp != null && (chargingUnit ?? '').contains('night');

  /// The nightly price in USD for cost totals, or null when it is not a
  /// known per-night price.
  double? nightlyUsd(double phpPerUsd) =>
      isPricedPerNight ? pricePhp! / phpPerUsd : null;

  /// Lowest and highest catalog price per night across [hotels], counting only
  /// stays the catalog prices per night. Null when none is, so no range is
  /// ever implied from prices in other units or from stays with no price.
  static ({double min, double max})? nightlyRangePhp(Iterable<HotelOffer> hotels) {
    double? lo;
    double? hi;
    for (final h in hotels) {
      if (!h.isPricedPerNight) continue;
      final v = h.pricePhp!;
      lo = lo == null || v < lo ? v : lo;
      hi = hi == null || v > hi ? v : hi;
    }
    return lo == null ? null : (min: lo, max: hi!);
  }

  /// The unit in words ("per room per night"), or null when not listed.
  String? get chargingUnitLabel => chargingUnit == null || chargingUnit!.isEmpty
      ? null
      : chargingUnit!.replaceAll('_', ' ');

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'city': city,
        if (rating != null) 'rating': rating,
        if (stars != null) 'stars': stars,
        if (pricePhp != null) 'pricePhp': pricePhp,
        if (chargingUnit != null) 'chargingUnit': chargingUnit,
        if (capacity != null) 'capacity': capacity,
        'facilities': facilities,
        'sourceLabel': sourceLabel,
        'imageAsset': imageAsset,
        if (remoteImageUrl != null) 'remoteImageUrl': remoteImageUrl,
        'lat': lat,
        'lng': lng,
        if (apiAccommodationId != null) 'apiAccommodationId': apiAccommodationId,
      };

  /// Reads a saved stay, or null for one saved by an older version: those were
  /// invented by the app (made-up ratings and prices), so they are dropped.
  static HotelOffer? tryFromJson(Map<String, dynamic> json) {
    if (!json.containsKey('sourceLabel')) return null;
    final lat = (json['lat'] as num?)?.toDouble();
    final lng = (json['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) return null;
    return HotelOffer(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      city: json['city'] as String? ?? '',
      rating: (json['rating'] as num?)?.toDouble(),
      stars: (json['stars'] as num?)?.toInt(),
      pricePhp: (json['pricePhp'] as num?)?.toDouble(),
      chargingUnit: json['chargingUnit'] as String?,
      capacity: (json['capacity'] as num?)?.toInt(),
      facilities: (json['facilities'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      sourceLabel: json['sourceLabel'] as String? ?? 'Lakbay catalog',
      imageAsset: json['imageAsset'] as String? ?? '',
      remoteImageUrl: json['remoteImageUrl'] as String?,
      lat: lat,
      lng: lng,
      apiAccommodationId: (json['apiAccommodationId'] as num?)?.toInt(),
    );
  }
}

class FlightOffer {
  final String id;
  final String airline;
  final String originCode;
  final String destinationCode;
  final String duration;
  final bool isDirect;
  final int priceRoundtripUsd;
  final String cabinClass;

  const FlightOffer({
    required this.id,
    required this.airline,
    required this.originCode,
    required this.destinationCode,
    required this.duration,
    required this.isDirect,
    required this.priceRoundtripUsd,
    this.cabinClass = 'Economy',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'airline': airline,
        'originCode': originCode,
        'destinationCode': destinationCode,
        'duration': duration,
        'isDirect': isDirect,
        'priceRoundtripUsd': priceRoundtripUsd,
        'cabinClass': cabinClass,
      };

  factory FlightOffer.fromJson(Map<String, dynamic> json) => FlightOffer(
        id: json['id'] as String? ?? '',
        airline: json['airline'] as String? ?? 'Cebu Pacific',
        originCode: json['originCode'] as String? ?? 'MNL',
        destinationCode: json['destinationCode'] as String? ?? 'DVO',
        duration: json['duration'] as String? ?? '1h 50m',
        isDirect: json['isDirect'] as bool? ?? true,
        priceRoundtripUsd: (json['priceRoundtripUsd'] as num?)?.toInt() ?? 88,
        cabinClass: json['cabinClass'] as String? ?? 'Economy',
      );
}

class ItineraryDay {
  final int dayNumber;
  final String cityTitle;
  final String summary;
  final double lat;
  final double lng;
  /// From a real forecast for this day's date, or null (no forecast yet).
  final int? wmoWeatherCode;
  final int? tempCelsius;
  final TransportMode? transportFromPrevious;
  final String? transportDuration;
  final List<ItineraryStop> stops;
  final HotelOffer? recommendedHotel;
  final int? apiDestinationId;
  final double? visitHours;
  final double? transitHours;
  final double? totalHours;
  final bool isContinuationDay;
  final String? continuationOfTitle;
  final String? overloadWarning;

  const ItineraryDay({
    required this.dayNumber,
    required this.cityTitle,
    required this.summary,
    required this.lat,
    required this.lng,
    this.wmoWeatherCode,
    this.tempCelsius,
    this.transportFromPrevious,
    this.transportDuration,
    required this.stops,
    this.recommendedHotel,
    this.apiDestinationId,
    this.visitHours,
    this.transitHours,
    this.totalHours,
    this.isContinuationDay = false,
    this.continuationOfTitle,
    this.overloadWarning,
  });

  ItineraryDay copyWith({
    int? dayNumber,
    String? cityTitle,
    String? summary,
    double? lat,
    double? lng,
    List<ItineraryStop>? stops,
    int? wmoWeatherCode,
    int? tempCelsius,
    bool clearWeather = false,
    TransportMode? transportFromPrevious,
    String? transportDuration,
    double? visitHours,
    double? transitHours,
    double? totalHours,
    bool? isContinuationDay,
    String? continuationOfTitle,
    String? overloadWarning,
    int? apiDestinationId,
  }) {
    return ItineraryDay(
      dayNumber: dayNumber ?? this.dayNumber,
      cityTitle: cityTitle ?? this.cityTitle,
      summary: summary ?? this.summary,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      wmoWeatherCode:
          clearWeather ? null : (wmoWeatherCode ?? this.wmoWeatherCode),
      tempCelsius: clearWeather ? null : (tempCelsius ?? this.tempCelsius),
      transportFromPrevious:
          transportFromPrevious ?? this.transportFromPrevious,
      transportDuration: transportDuration ?? this.transportDuration,
      stops: stops ?? this.stops,
      recommendedHotel: recommendedHotel,
      apiDestinationId: apiDestinationId ?? this.apiDestinationId,
      visitHours: visitHours ?? this.visitHours,
      transitHours: transitHours ?? this.transitHours,
      totalHours: totalHours ?? this.totalHours,
      isContinuationDay: isContinuationDay ?? this.isContinuationDay,
      continuationOfTitle: continuationOfTitle ?? this.continuationOfTitle,
      overloadWarning: overloadWarning ?? this.overloadWarning,
    );
  }

  Map<String, dynamic> toJson() => {
        'dayNumber': dayNumber,
        'cityTitle': cityTitle,
        'summary': summary,
        'lat': lat,
        'lng': lng,
        if (wmoWeatherCode != null) 'forecastCode': wmoWeatherCode,
        if (tempCelsius != null) 'forecastTempC': tempCelsius,
        if (transportFromPrevious != null)
          'transportFromPrevious': transportFromPrevious!.name,
        if (transportDuration != null) 'transportDuration': transportDuration,
        'stops': stops.map((s) => s.toJson()).toList(),
        if (recommendedHotel != null)
          'recommendedHotel': recommendedHotel!.toJson(),
        if (apiDestinationId != null) 'apiDestinationId': apiDestinationId,
        if (visitHours != null) 'visitHours': visitHours,
        if (transitHours != null) 'transitHours': transitHours,
        if (totalHours != null) 'totalHours': totalHours,
        if (isContinuationDay) 'isContinuationDay': isContinuationDay,
        if (continuationOfTitle != null)
          'continuationOfTitle': continuationOfTitle,
        if (overloadWarning != null) 'overloadWarning': overloadWarning,
      };

  factory ItineraryDay.fromJson(Map<String, dynamic> json) => ItineraryDay(
        dayNumber: (json['dayNumber'] as num?)?.toInt() ?? 1,
        cityTitle: json['cityTitle'] as String? ?? 'Day 1',
        summary: json['summary'] as String? ?? '',
        lat: (json['lat'] as num?)?.toDouble() ?? 7.0731,
        lng: (json['lng'] as num?)?.toDouble() ?? 125.6128,
        // Only forecasts saved by this version; the old 2 / 29 defaults are ignored.
        wmoWeatherCode: (json['forecastCode'] as num?)?.toInt(),
        tempCelsius: (json['forecastTempC'] as num?)?.toInt(),
        transportFromPrevious: json['transportFromPrevious'] != null
            ? _transportModeFromName(json['transportFromPrevious'] as String?)
            : null,
        transportDuration: json['transportDuration'] as String?,
        stops: (json['stops'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(ItineraryStop.fromJson)
            .toList(),
        recommendedHotel: json['recommendedHotel'] is Map<String, dynamic>
            ? HotelOffer.tryFromJson(
                json['recommendedHotel'] as Map<String, dynamic>,
              )
            : null,
        apiDestinationId: (json['apiDestinationId'] as num?)?.toInt(),
        visitHours: (json['visitHours'] as num?)?.toDouble(),
        transitHours: (json['transitHours'] as num?)?.toDouble(),
        totalHours: (json['totalHours'] as num?)?.toDouble(),
        isContinuationDay: json['isContinuationDay'] == true,
        continuationOfTitle: json['continuationOfTitle'] as String?,
        overloadWarning: json['overloadWarning'] as String?,
      );
}

class AdminTransportRate {
  final int transportationId;
  final int destinationId;
  final String vehicleType;
  final String transportMode;
  final String routeFrom;
  final String routeTo;
  final double pricePhp;
  final String? chargingUnit;
  final int? durationMinutes;
  final String? durationText;
  final String? notes;

  const AdminTransportRate({
    required this.transportationId,
    required this.destinationId,
    required this.vehicleType,
    required this.transportMode,
    required this.routeFrom,
    required this.routeTo,
    required this.pricePhp,
    this.chargingUnit,
    this.durationMinutes,
    this.durationText,
    this.notes,
  });

  factory AdminTransportRate.fromApi(Map<String, dynamic> json) =>
      AdminTransportRate(
        transportationId:
            (json['transportation_id'] as num?)?.toInt() ?? 0,
        destinationId: (json['destination_id'] as num?)?.toInt() ?? 0,
        vehicleType: (json['vehicle_type'] ?? 'Van / Shuttle').toString(),
        transportMode: (json['transport_mode'] ?? 'road').toString(),
        routeFrom: (json['route_from'] ?? 'Origin').toString(),
        routeTo: (json['route_to'] ?? 'Destination').toString(),
        pricePhp: double.tryParse((json['price'] ?? '0').toString()) ?? 0,
        chargingUnit: json['charging_unit']?.toString(),
        durationMinutes: (json['duration_minutes'] as num?)?.toInt(),
        durationText: json['duration_text']?.toString(),
        notes: json['notes']?.toString(),
      );
}

class RoutePlanOptimizationSummary {
  final String orderMethod;
  final String costSource;
  final double baselineDistanceKm;
  final double optimizedDistanceKm;
  final double distanceSavedKm;
  final double distanceSavedPercent;
  final double baselineTransitMinutes;
  final double optimizedTransitMinutes;
  final double minutesSaved;
  final String pace;
  final int suggestedDays;
  final bool roundtrip;

  const RoutePlanOptimizationSummary({
    required this.orderMethod,
    required this.costSource,
    required this.baselineDistanceKm,
    required this.optimizedDistanceKm,
    required this.distanceSavedKm,
    required this.distanceSavedPercent,
    required this.baselineTransitMinutes,
    required this.optimizedTransitMinutes,
    required this.minutesSaved,
    this.pace = 'balanced',
    this.suggestedDays = 3,
    this.roundtrip = false,
  });

  static String labelForMethod(String orderMethod) => switch (orderMethod) {
        'exact_held_karp' || 'exact' => 'Shortest order',
        'two_opt' || 'nearest_neighbor_2opt' || 'island_aware' =>
          'Optimized order',
        'nearest_neighbor' => 'Nearest stop first',
        _ => 'Your stop order',
      };

  String get methodLabel => labelForMethod(orderMethod);

  /// Whether the distances here come from a road router rather than straight lines.
  bool get usesRoadDistances => switch (costSource) {
        'osrm' || 'mapbox' || 'google_routes' => true,
        _ => false,
      };

  String get sourceLabel =>
      usesRoadDistances ? 'Road distances' : 'Straight-line estimate';

  /// What the visit order was chosen by, for a screen that already shows the
  /// route's own distance (so this summary's total is not shown beside it).
  String get orderBasisLabel => usesRoadDistances
      ? 'Ordered by road distance'
      : 'Ordered by straight-line distance';

  /// The headline without a distance total, for a screen that already shows
  /// the route's own distance: two different totals for one trip contradict.
  String get orderHeadline {
    if (distanceSavedKm >= 0.5 && distanceSavedPercent >= 1.0) {
      return 'Visit order optimized: '
          '${distanceSavedPercent.toStringAsFixed(0)}% shorter';
    }
    if (optimizedDistanceKm < 0.5) return 'No driving between stops';
    return 'No shorter visit order found';
  }

  String get savingsHeadline {
    final base = baselineDistanceKm.toStringAsFixed(0);
    final opt = optimizedDistanceKm.toStringAsFixed(0);
    final pct = distanceSavedPercent.toStringAsFixed(0);
    if (distanceSavedKm >= 0.5 && distanceSavedPercent >= 1.0) {
      return 'Visit order optimized: $base km \u2192 $opt km (\u2212$pct%)';
    }
    // A one-stop trip (or stops side by side) has nothing to optimize.
    if (optimizedDistanceKm < 0.5) return 'No driving between stops';
    return 'Route optimized: $opt km total';
  }

  Map<String, dynamic> toJson() => {
        'orderMethod': orderMethod,
        'costSource': costSource,
        'baselineDistanceKm': baselineDistanceKm,
        'optimizedDistanceKm': optimizedDistanceKm,
        'distanceSavedKm': distanceSavedKm,
        'distanceSavedPercent': distanceSavedPercent,
        'baselineTransitMinutes': baselineTransitMinutes,
        'optimizedTransitMinutes': optimizedTransitMinutes,
        'minutesSaved': minutesSaved,
        'pace': pace,
        'suggestedDays': suggestedDays,
        'roundtrip': roundtrip,
      };

  factory RoutePlanOptimizationSummary.fromJson(Map<String, dynamic> json) {
    return RoutePlanOptimizationSummary(
      orderMethod: json['orderMethod'] as String? ?? 'requested',
      costSource: json['costSource'] as String? ?? 'haversine',
      baselineDistanceKm:
          (json['baselineDistanceKm'] as num?)?.toDouble() ?? 0.0,
      optimizedDistanceKm:
          (json['optimizedDistanceKm'] as num?)?.toDouble() ?? 0.0,
      distanceSavedKm: (json['distanceSavedKm'] as num?)?.toDouble() ?? 0.0,
      distanceSavedPercent:
          (json['distanceSavedPercent'] as num?)?.toDouble() ?? 0.0,
      baselineTransitMinutes:
          (json['baselineTransitMinutes'] as num?)?.toDouble() ?? 0.0,
      optimizedTransitMinutes:
          (json['optimizedTransitMinutes'] as num?)?.toDouble() ?? 0.0,
      minutesSaved: (json['minutesSaved'] as num?)?.toDouble() ?? 0.0,
      pace: json['pace'] as String? ?? 'balanced',
      suggestedDays: (json['suggestedDays'] as num?)?.toInt() ?? 3,
      roundtrip: json['roundtrip'] == true,
    );
  }
}

class ItineraryTrip {
  final String id;
  final String title;
  final String destination;
  final int daysCount;
  /// How many adults are travelling, or null until the traveler says.
  final int? adults;
  final int children;

  /// Everyone travelling, or null when the number of adults is not set.
  int? get travelerCount => adults == null ? null : adults! + children;
  final double centerLat;
  final double centerLng;
  final String heroAsset;
  final String? remoteImageUrl;
  final String? mediaUrl;
  final String? mediaType;
  final double? mediaDurationSeconds;
  final String vibeTag;
  final String overviewText;
  final String bestMonths;
  /// Today's real weather at the place (for example "29°C • Clear"), or empty.
  final String avgTemp;
  final double? avgTempC;
  final String? weatherCondition;
  final int? wmoWeatherCode;
  final List<String> unverifiedNotes;

  /// The day the trip starts, or null until the traveler sets it. Needed to show a forecast.
  final DateTime? startDate;
  final String expertName;
  final String expertAvatarAsset;
  final String expertTip;
  final List<ItineraryDay> days;
  final List<FlightOffer> flights;
  final List<HotelOffer> hotels;
  final int? backendTripId;
  final int? backendDestinationId;
  final List<int> backendDestinationIds;
  final String? whatToBring;
  final String? entranceFee;
  final String? operatingHours;
  final bool isLocalOnly;
  final List<String> advisories;
  final double? backendEstimatedCostPhp;
  final double? backendBudgetPhp;
  final int? aiGenerationRunId;
  final int? aiOptionNumber;
  final RoutePlanOptimizationSummary? optimizationSummary;
  final List<String> routeWarnings;
  final String pace;
  final bool roundtrip;
  final String? lockedFirstDestinationId;
  final List<RouteSegmentGeometry> routeSegments;
  final List<SeaCrossingInfo> seaCrossings;
  final bool isCatalogFallback;
  final String backendStatus; // planned | ongoing | completed | archived
  final DateTime? endDate;
  final DateTime? completedAt;
  final List<TripChecklistItem> checklist;
  final String? preferredTravelMode;
  final int? routeDurationMinutes;
  final double? routeDistanceKm;

  bool get isArchived => backendStatus == 'archived';
  bool get isCompleted => backendStatus == 'completed';
  bool get isEndDatePassed {
    final end = endDate;
    if (end == null) return false;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final endDay = DateTime(end.year, end.month, end.day);
    return endDay.isBefore(today);
  }

  bool get hasEnded =>
      isCompleted ||
      (endDate != null && endDate!.isBefore(DateTime.now()));

  String formattedAvgTemp(String unit) {
    if (avgTempC != null) {
      final t = formatTemperature(avgTempC, unit);
      final cond = (weatherCondition ?? '').trim();
      return cond.isEmpty ? t : '$t • $cond';
    }
    return avgTemp;
  }

  const ItineraryTrip({
    required this.id,
    required this.title,
    required this.destination,
    required this.daysCount,
    this.adults,
    this.children = 0,
    required this.centerLat,
    required this.centerLng,
    required this.heroAsset,
    this.remoteImageUrl,
    this.mediaUrl,
    this.mediaType,
    this.mediaDurationSeconds,
    required this.vibeTag,
    required this.overviewText,
    required this.bestMonths,
    required this.avgTemp,
    this.avgTempC,
    this.weatherCondition,
    this.wmoWeatherCode,
    this.unverifiedNotes = const [],
    this.startDate,
    required this.expertName,
    this.expertAvatarAsset = '',
    required this.expertTip,
    required this.days,
    required this.flights,
    required this.hotels,
    this.backendTripId,
    this.backendDestinationId,
    this.backendDestinationIds = const [],
    this.whatToBring,
    this.entranceFee,
    this.operatingHours,
    this.isLocalOnly = true,
    this.advisories = const [],
    this.backendEstimatedCostPhp,
    this.backendBudgetPhp,
    this.aiGenerationRunId,
    this.aiOptionNumber,
    this.optimizationSummary,
    this.routeWarnings = const [],
    this.pace = 'balanced',
    this.roundtrip = false,
    this.lockedFirstDestinationId,
    this.routeSegments = const [],
    this.seaCrossings = const [],
    this.isCatalogFallback = false,
    this.backendStatus = 'planned',
    this.endDate,
    this.completedAt,
    this.checklist = const [],
    this.preferredTravelMode,
    this.routeDurationMinutes,
    this.routeDistanceKm,
  });

  int get totalEstimatedCostUsd {
    if (backendEstimatedCostPhp != null && backendEstimatedCostPhp! > 0) {
      return (backendEstimatedCostPhp! / 57.0).round().clamp(1, 999999);
    }
    return _plannedCostUsd.round();
  }

  /// What the plan itself costs in dollars, not rounded: rounding each trip to
  /// whole dollars before converting to pesos moved the total away from the sum
  /// of its stops.
  double get _plannedCostUsd {
    final flightTotal =
        flights.isNotEmpty ? flights.first.priceRoundtripUsd * (adults ?? 1) : 0;
    // Only a stay the catalog prices per night is counted; nothing is assumed.
    final nightlyUsd = hotels.isEmpty ? null : hotels.first.nightlyUsd(57.0);
    final hotelTotal = nightlyUsd != null && daysCount > 1
        ? (nightlyUsd * (daysCount - 1).clamp(1, 30)).round()
        : 0;
    final activityTotal = days
        .expand((d) => d.stops)
        .fold<double>(0.0, (sum, s) => sum + s.costEstimateUsd);
    // 0 means no cost is known; the screens say "Cost not listed" instead of
    // showing an assumed daily rate.
    return flightTotal + hotelTotal + activityTotal;
  }

  /// True when the trip has at least one cost the catalog or the plan gave.
  bool get hasCostEstimate => totalEstimatedCostUsd > 0;

  /// The one peso figure every screen shows for this trip's estimated total, or
  /// null when no cost is known. The server's exact peso total wins; converting
  /// the whole-dollar [totalEstimatedCostUsd] back to pesos drifts by up to a
  /// few hundred pesos, so it is only the fallback.
  double? totalEstimatedCostPhp(double phpPerUsd) {
    final exact = backendEstimatedCostPhp;
    if (exact != null && exact > 0) {
      return _isOldWholeDollarTotal(exact, phpPerUsd)
          ? _plannedCostUsd * phpPerUsd
          : exact;
    }
    return hasCostEstimate ? _plannedCostUsd * phpPerUsd : null;
  }

  /// Trips saved before the rounding fix carry a total that is the plan's cost
  /// rounded to whole dollars and converted to pesos (1,500 pesos of stops saved as
  /// 1,482). That figure is a whole number of dollars at today's rate and is within a
  /// dollar of what the stops add up to. A server total that is not a whole number of
  /// dollars, or is further from the stops (it may include costs no stop shows), is
  /// real and stays.
  bool _isOldWholeDollarTotal(double exactPhp, double phpPerUsd) {
    if (phpPerUsd <= 0) return false;
    final planned = _plannedCostUsd;
    if (planned <= 0) return false;
    final usd = exactPhp / phpPerUsd;
    final wholeDollars = (usd - usd.roundToDouble()).abs() < 0.01;
    return wholeDollars && (usd - planned).abs() <= 1.0;
  }

  List<GeoPoint> get routeWaypoints {
    final waypoints = <GeoPoint>[];
    for (final d in days) {
      if (d.isContinuationDay && d.stops.isEmpty) {
        continue;
      }
      final dayStops = d.stops.where((s) {
        if (!d.isContinuationDay) return true;
        return s.category != 'stay';
      }).toList();
      if (dayStops.isNotEmpty) {
        for (var idx = 0; idx < dayStops.length; idx++) {
          final stop = dayStops[idx];
          if (waypoints.isNotEmpty) {
            final prev = waypoints.last;
            final sameCoords = (prev.lat - stop.lat).abs() < 1e-5 &&
                (prev.lng - stop.lng).abs() < 1e-5;
            if (sameCoords && d.isContinuationDay) continue;
          }
          final label = dayStops.length == 1
              ? 'D${d.dayNumber}'
              : 'D${d.dayNumber}.${idx + 1}';
          final mode = stop.travelFromPrevMode ??
              (idx == 0
                  ? (d.transportFromPrevious ?? TransportMode.car)
                  : TransportMode.car);
          waypoints.add(
            GeoPoint(
              lat: stop.lat,
              lng: stop.lng,
              label: label,
              legMode: mode,
              dayNumber: d.dayNumber,
            ),
          );
        }
      } else if (!d.isContinuationDay) {
        waypoints.add(
          GeoPoint(
            lat: d.lat,
            lng: d.lng,
            label: 'D${d.dayNumber}',
            legMode: d.transportFromPrevious ?? TransportMode.car,
            dayNumber: d.dayNumber,
          ),
        );
      }
    }
    return waypoints;
  }

  List<int> get effectiveBackendDestinationIds {
    final ids = <int>{
      ...backendDestinationIds,
      ?backendDestinationId,
      for (final d in days) ?d.apiDestinationId,
      for (final d in days)
        for (final s in d.stops) ?s.destinationId,
    };
    return ids.toList();
  }

  ItineraryTrip copyWith({
    String? title,
    String? destination,
    int? daysCount,
    int? adults,
    int? children,
    int? backendTripId,
    List<int>? backendDestinationIds,
    List<HotelOffer>? hotels,
    List<FlightOffer>? flights,
    String? avgTemp,
    double? avgTempC,
    String? weatherCondition,
    int? wmoWeatherCode,
    List<String>? unverifiedNotes,
    DateTime? startDate,
    List<ItineraryDay>? days,
    String? whatToBring,
    bool? isLocalOnly,
    List<String>? advisories,
    double? backendEstimatedCostPhp,
    double? backendBudgetPhp,
    RoutePlanOptimizationSummary? optimizationSummary,
    List<String>? routeWarnings,
    String? pace,
    bool? roundtrip,
    String? lockedFirstDestinationId,
    List<RouteSegmentGeometry>? routeSegments,
    List<SeaCrossingInfo>? seaCrossings,
    String? expertName,
    bool? isCatalogFallback,
    String? backendStatus,
    DateTime? endDate,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    List<TripChecklistItem>? checklist,
    String? mediaUrl,
    String? mediaType,
    double? mediaDurationSeconds,
    String? preferredTravelMode,
    int? routeDurationMinutes,
    double? routeDistanceKm,
  }) {
    return ItineraryTrip(
      id: id,
      title: title ?? this.title,
      destination: destination ?? this.destination,
      daysCount: daysCount ?? this.daysCount,
      adults: adults ?? this.adults,
      children: children ?? this.children,
      centerLat: centerLat,
      centerLng: centerLng,
      heroAsset: heroAsset,
      remoteImageUrl: remoteImageUrl,
      mediaUrl: mediaUrl ?? this.mediaUrl,
      mediaType: mediaType ?? this.mediaType,
      mediaDurationSeconds: mediaDurationSeconds ?? this.mediaDurationSeconds,
      vibeTag: vibeTag,
      overviewText: overviewText,
      bestMonths: bestMonths,
      avgTemp: avgTemp ?? this.avgTemp,
      avgTempC: avgTempC ?? this.avgTempC,
      weatherCondition: weatherCondition ?? this.weatherCondition,
      wmoWeatherCode: wmoWeatherCode ?? this.wmoWeatherCode,
      unverifiedNotes: unverifiedNotes ?? this.unverifiedNotes,
      startDate: startDate ?? this.startDate,
      expertName: expertName ?? this.expertName,
      expertAvatarAsset: expertAvatarAsset,
      expertTip: expertTip,
      days: days ?? this.days,
      flights: flights ?? this.flights,
      hotels: hotels ?? this.hotels,
      backendTripId: backendTripId ?? this.backendTripId,
      backendDestinationId: backendDestinationId,
      backendDestinationIds:
          backendDestinationIds ?? this.backendDestinationIds,
      whatToBring: whatToBring ?? this.whatToBring,
      entranceFee: entranceFee,
      operatingHours: operatingHours,
      isLocalOnly: isLocalOnly ?? this.isLocalOnly,
      advisories: advisories ?? this.advisories,
      backendEstimatedCostPhp:
          backendEstimatedCostPhp ?? this.backendEstimatedCostPhp,
      backendBudgetPhp: backendBudgetPhp ?? this.backendBudgetPhp,
      aiGenerationRunId: aiGenerationRunId,
      aiOptionNumber: aiOptionNumber,
      optimizationSummary: optimizationSummary ?? this.optimizationSummary,
      routeWarnings: routeWarnings ?? this.routeWarnings,
      pace: pace ?? this.pace,
      roundtrip: roundtrip ?? this.roundtrip,
      lockedFirstDestinationId:
          lockedFirstDestinationId ?? this.lockedFirstDestinationId,
      routeSegments: routeSegments ?? this.routeSegments,
      seaCrossings: seaCrossings ?? this.seaCrossings,
      isCatalogFallback: isCatalogFallback ?? this.isCatalogFallback,
      backendStatus: backendStatus ?? this.backendStatus,
      endDate: endDate ?? this.endDate,
      completedAt: clearCompletedAt ? null : (completedAt ?? this.completedAt),
      checklist: checklist ?? this.checklist,
      preferredTravelMode: preferredTravelMode ?? this.preferredTravelMode,
      routeDurationMinutes: routeDurationMinutes ?? this.routeDurationMinutes,
      routeDistanceKm: routeDistanceKm ?? this.routeDistanceKm,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'destination': destination,
        'daysCount': daysCount,
        'adults': adults,
        'children': children,
        'centerLat': centerLat,
        'centerLng': centerLng,
        'heroAsset': heroAsset,
        if (remoteImageUrl != null) 'remoteImageUrl': remoteImageUrl,
        if (mediaUrl != null) 'mediaUrl': mediaUrl,
        if (mediaType != null) 'mediaType': mediaType,
        if (mediaDurationSeconds != null)
          'mediaDurationSeconds': mediaDurationSeconds,
        'vibeTag': vibeTag,
        'overviewText': overviewText,
        'bestMonths': bestMonths,
        'avgTemp': avgTemp,
        if (avgTempC != null) 'avgTempC': avgTempC,
        if (weatherCondition != null) 'weatherCondition': weatherCondition,
        if (wmoWeatherCode != null) 'wmoWeatherCode': wmoWeatherCode,
        if (unverifiedNotes.isNotEmpty) 'unverifiedNotes': unverifiedNotes,
        if (startDate != null) 'startDate': startDate!.toIso8601String(),
        'expertName': expertName,
        'expertAvatarAsset': expertAvatarAsset,
        'expertTip': expertTip,
        'days': days.map((d) => d.toJson()).toList(),
        'flights': flights.map((f) => f.toJson()).toList(),
        'hotels': hotels.map((h) => h.toJson()).toList(),
        if (backendTripId != null) 'backendTripId': backendTripId,
        if (backendDestinationId != null)
          'backendDestinationId': backendDestinationId,
        if (backendDestinationIds.isNotEmpty)
          'backendDestinationIds': backendDestinationIds,
        if (whatToBring != null) 'whatToBring': whatToBring,
        if (entranceFee != null) 'entranceFee': entranceFee,
        if (operatingHours != null) 'operatingHours': operatingHours,
        'isLocalOnly': isLocalOnly,
        if (advisories.isNotEmpty) 'advisories': advisories,
        if (backendEstimatedCostPhp != null)
          'backendEstimatedCostPhp': backendEstimatedCostPhp,
        if (backendBudgetPhp != null) 'backendBudgetPhp': backendBudgetPhp,
        if (aiGenerationRunId != null) 'aiGenerationRunId': aiGenerationRunId,
        if (aiOptionNumber != null) 'aiOptionNumber': aiOptionNumber,
        if (optimizationSummary != null)
          'optimizationSummary': optimizationSummary!.toJson(),
        if (routeWarnings.isNotEmpty) 'routeWarnings': routeWarnings,
        if (pace != 'balanced') 'pace': pace,
        if (roundtrip) 'roundtrip': roundtrip,
        if (lockedFirstDestinationId != null)
          'lockedFirstDestinationId': lockedFirstDestinationId,
        if (routeSegments.isNotEmpty)
          'routeSegments': routeSegments.map((s) => s.toJson()).toList(),
        if (seaCrossings.isNotEmpty)
          'seaCrossings': seaCrossings.map((c) => c.toJson()).toList(),
        if (isCatalogFallback) 'isCatalogFallback': true,
        if (backendStatus != 'planned') 'backendStatus': backendStatus,
        if (endDate != null) 'endDate': endDate!.toIso8601String(),
        if (completedAt != null) 'completedAt': completedAt!.toIso8601String(),
        if (checklist.isNotEmpty)
          'checklist': checklist.map((c) => c.toJson()).toList(),
        if (preferredTravelMode != null)
          'preferredTravelMode': preferredTravelMode,
        if (routeDurationMinutes != null)
          'routeDurationMinutes': routeDurationMinutes,
        if (routeDistanceKm != null) 'routeDistanceKm': routeDistanceKm,
      };

  factory ItineraryTrip.fromJson(Map<String, dynamic> json) => ItineraryTrip(
        id: json['id'] as String? ?? '',
        title: json['title'] as String? ?? '',
        destination: json['destination'] as String? ?? '',
        daysCount: (json['daysCount'] as num?)?.toInt() ?? 3,
        adults: (json['adults'] as num?)?.toInt(),
        children: (json['children'] as num?)?.toInt() ?? 0,
        centerLat: (json['centerLat'] as num?)?.toDouble() ?? 7.0731,
        centerLng: (json['centerLng'] as num?)?.toDouble() ?? 125.6128,
        heroAsset: json['heroAsset'] as String? ??
            'assets/home_backdrops/01-samal-island.jpg',
        remoteImageUrl: json['remoteImageUrl'] as String?,
        mediaUrl: json['mediaUrl'] as String?,
        mediaType: json['mediaType'] as String?,
        mediaDurationSeconds:
            (json['mediaDurationSeconds'] as num?)?.toDouble(),
        vibeTag: json['vibeTag'] as String? ?? 'Davao Region',
        overviewText: json['overviewText'] as String? ?? '',
        bestMonths: _unlessInvented(json['bestMonths'] as String?, 'Dec – May (Dry)'),
        avgTemp: _unlessInvented(json['avgTemp'] as String?, '29°C / 84°F'),
        avgTempC: (json['avgTempC'] as num?)?.toDouble(),
        weatherCondition: json['weatherCondition'] as String?,
        wmoWeatherCode: _unlessInvented(json['avgTemp'] as String?, '29°C / 84°F').isEmpty
            ? null
            : (json['wmoWeatherCode'] as num?)?.toInt(),
        unverifiedNotes: (json['unverifiedNotes'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        startDate: DateTime.tryParse((json['startDate'] ?? '').toString()),
        expertName: json['expertName'] as String? ?? 'Lakbay+ AI',
        expertAvatarAsset:
            json['expertAvatarAsset'] as String? ?? 'assets/experts/carla.webp',
        expertTip: json['expertTip'] as String? ?? '',
        days: (json['days'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(ItineraryDay.fromJson)
            .toList(),
        flights: (json['flights'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(FlightOffer.fromJson)
            .toList(),
        hotels: (json['hotels'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(HotelOffer.tryFromJson)
            .whereType<HotelOffer>()
            .toList(),
        backendTripId: (json['backendTripId'] as num?)?.toInt(),
        backendDestinationId: (json['backendDestinationId'] as num?)?.toInt(),
        backendDestinationIds:
            (json['backendDestinationIds'] as List<dynamic>? ?? const [])
                .whereType<num>()
                .map((n) => n.toInt())
                .toList(),
        whatToBring: json['whatToBring'] as String?,
        entranceFee: json['entranceFee'] as String?,
        operatingHours: json['operatingHours'] as String?,
        isLocalOnly: json['isLocalOnly'] as bool? ?? true,
        advisories: (json['advisories'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        backendEstimatedCostPhp:
            (json['backendEstimatedCostPhp'] as num?)?.toDouble(),
        backendBudgetPhp: (json['backendBudgetPhp'] as num?)?.toDouble(),
        aiGenerationRunId: (json['aiGenerationRunId'] as num?)?.toInt(),
        aiOptionNumber: (json['aiOptionNumber'] as num?)?.toInt(),
        optimizationSummary:
            json['optimizationSummary'] is Map<String, dynamic>
                ? RoutePlanOptimizationSummary.fromJson(
                    json['optimizationSummary'] as Map<String, dynamic>,
                  )
                : null,
        routeWarnings: (json['routeWarnings'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        pace: json['pace'] as String? ?? 'balanced',
        roundtrip: json['roundtrip'] == true,
        lockedFirstDestinationId: json['lockedFirstDestinationId'] as String?,
        routeSegments: (json['routeSegments'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(RouteSegmentGeometry.fromJson)
            .toList(),
        seaCrossings: (json['seaCrossings'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(SeaCrossingInfo.fromJson)
            .toList(),
        isCatalogFallback: json['isCatalogFallback'] == true,
        backendStatus: (json['backendStatus'] as String?) ?? 'planned',
        endDate: DateTime.tryParse((json['endDate'] ?? '').toString()),
        completedAt: DateTime.tryParse(
          (json['completedAt'] ?? json['completed_at'] ?? '').toString(),
        ),
        checklist: (json['checklist'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(TripChecklistItem.fromJson)
            .toList(),
        preferredTravelMode: json['preferredTravelMode'] as String?,
        routeDurationMinutes: (json['routeDurationMinutes'] as num?)?.toInt(),
        routeDistanceKm: (json['routeDistanceKm'] as num?)?.toDouble(),
      );
}

class AiItineraryOptionDraft {
  final int optionNumber;
  final String title;
  final String summary;
  final double estimatedTotalCostPhp;
  final bool isOverBudget;
  final int? generationRunId;
  final bool isCatalogFallback;
  final String? sourceLabel;
  final ItineraryTrip trip;

  const AiItineraryOptionDraft({
    required this.optionNumber,
    required this.title,
    required this.summary,
    required this.estimatedTotalCostPhp,
    required this.isOverBudget,
    this.generationRunId,
    this.isCatalogFallback = false,
    this.sourceLabel,
    required this.trip,
  });

  AiItineraryOptionDraft copyWith({ItineraryTrip? trip}) =>
      AiItineraryOptionDraft(
        optionNumber: optionNumber,
        title: title,
        summary: summary,
        estimatedTotalCostPhp: estimatedTotalCostPhp,
        isOverBudget: isOverBudget,
        generationRunId: generationRunId,
        isCatalogFallback: isCatalogFallback,
        sourceLabel: sourceLabel,
        trip: trip ?? this.trip,
      );

  Map<String, dynamic> toJson() => {
        'optionNumber': optionNumber,
        'title': title,
        'summary': summary,
        'estimatedTotalCostPhp': estimatedTotalCostPhp,
        'isOverBudget': isOverBudget,
        if (generationRunId != null) 'generationRunId': generationRunId,
        if (isCatalogFallback) 'isCatalogFallback': true,
        if (sourceLabel != null) 'sourceLabel': sourceLabel,
        'trip': trip.toJson(),
      };

  factory AiItineraryOptionDraft.fromJson(Map<String, dynamic> json) =>
      AiItineraryOptionDraft(
        optionNumber: (json['optionNumber'] as num?)?.toInt() ?? 1,
        title: json['title'] as String? ?? 'Davao Option',
        summary: json['summary'] as String? ?? '',
        estimatedTotalCostPhp:
            (json['estimatedTotalCostPhp'] as num?)?.toDouble() ?? 0.0,
        isOverBudget: json['isOverBudget'] as bool? ?? false,
        generationRunId: (json['generationRunId'] as num?)?.toInt(),
        isCatalogFallback: json['isCatalogFallback'] == true,
        sourceLabel: json['sourceLabel'] as String?,
        trip: ItineraryTrip.fromJson(
          (json['trip'] as Map<String, dynamic>? ?? const {}),
        ),
      );
}

class PlanningFeedbackFinding {
  final String code;
  final String category;
  final String severity;
  final String message;

  const PlanningFeedbackFinding({
    required this.code,
    required this.category,
    required this.severity,
    required this.message,
  });

  factory PlanningFeedbackFinding.fromJson(Map<String, dynamic> json) =>
      PlanningFeedbackFinding(
        code: (json['code'] ?? '').toString(),
        category: (json['category'] ?? 'info').toString(),
        severity: (json['severity'] ?? 'info').toString(),
        message: (json['message'] ?? '').toString(),
      );
}

class ChatMessage {
  final String id;
  final bool isUser;
  final String text;
  final DateTime timestamp;
  final ItineraryTrip? attachedTrip;

  /// The timeline the server built from the picks, when there is one.
  final TimelineData? timeline;
  final List<AiItineraryOptionDraft> aiOptions;
  final List<TopPlaceRecommendation> recommendedPlaces;
  final List<String> suggestedReplies;

  /// A failed request shown as an error, with the message to send again.
  /// Nothing is invented to cover for a failure.
  final bool isError;
  final String? retryText;
  final String? errorCode;
  final int? retryAfterSeconds;

  /// The detail the AI is asking for next (for example `activity_level`), so
  /// the answer buttons can show under the reply. Not saved: only the latest
  /// reply offers them.
  final String? askNext;

  /// Offer the optional "what matters most?" choice under this reply.
  final bool offerPriorities;

  const ChatMessage({
    required this.id,
    required this.isUser,
    required this.text,
    required this.timestamp,
    this.attachedTrip,
    this.timeline,
    this.aiOptions = const [],
    this.recommendedPlaces = const [],
    this.suggestedReplies = const [],
    this.isError = false,
    this.retryText,
    this.errorCode,
    this.retryAfterSeconds,
    this.askNext,
    this.offerPriorities = false,
  });

  ChatMessage copyWith({
    ItineraryTrip? attachedTrip,
    List<AiItineraryOptionDraft>? aiOptions,
  }) =>
      ChatMessage(
        id: id,
        isUser: isUser,
        text: text,
        timestamp: timestamp,
        attachedTrip: attachedTrip ?? this.attachedTrip,
        timeline: timeline,
        aiOptions: aiOptions ?? this.aiOptions,
        recommendedPlaces: recommendedPlaces,
        suggestedReplies: suggestedReplies,
        isError: isError,
        retryText: retryText,
        errorCode: errorCode,
        retryAfterSeconds: retryAfterSeconds,
        askNext: askNext,
        offerPriorities: offerPriorities,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'isUser': isUser,
        'text': text,
        'timestamp': timestamp.toIso8601String(),
        if (attachedTrip != null) 'attachedTrip': attachedTrip!.toJson(),
        if (timeline != null) 'timeline': timeline!.toJson(),
        if (aiOptions.isNotEmpty)
          'aiOptions': aiOptions.map((o) => o.toJson()).toList(),
        if (recommendedPlaces.isNotEmpty)
          'recommendedPlaces':
              recommendedPlaces.map((p) => p.toJson()).toList(),
        if (suggestedReplies.isNotEmpty) 'suggestedReplies': suggestedReplies,
        if (isError) 'isError': true,
        if (retryText != null) 'retryText': retryText,
        if (errorCode != null) 'errorCode': errorCode,
        if (retryAfterSeconds != null) 'retryAfterSeconds': retryAfterSeconds,
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        id: json['id'] as String? ?? '',
        isUser: json['isUser'] as bool? ?? false,
        text: json['text'] as String? ?? '',
        timestamp: DateTime.tryParse(json['timestamp'] as String? ?? '') ??
            DateTime.now(),
        attachedTrip: json['attachedTrip'] is Map<String, dynamic>
            ? ItineraryTrip.fromJson(
                json['attachedTrip'] as Map<String, dynamic>,
              )
            : null,
        timeline: json['timeline'] is Map<String, dynamic>
            ? TimelineData.fromJson(json['timeline'] as Map<String, dynamic>)
            : null,
        aiOptions: (json['aiOptions'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(AiItineraryOptionDraft.fromJson)
            .toList(),
        recommendedPlaces:
            (json['recommendedPlaces'] as List<dynamic>? ?? const [])
                .whereType<Map<String, dynamic>>()
                .map(TopPlaceRecommendation.fromJson)
                .toList(),
        suggestedReplies:
            (json['suggestedReplies'] as List<dynamic>? ?? const [])
                .map((e) => e.toString())
                .toList(),
      );
}

class UserProfile {
  final String firstName;
  final String lastName;
  final String headline;
  final String location;
  final String email;

  /// The name other travelers use to find and invite this traveler. It is
  /// kept by the server; empty until it has been loaded or the traveler signs in.
  final String username;

  /// The traveler's profile photo (an https address), or empty for initials.
  final String avatarUrl;

  /// The banner photo the traveler chose for their profile (an https
  /// address), or empty for the app's default banner.
  final String coverUrl;

  const UserProfile({
    this.avatarUrl = '',
    this.coverUrl = '',
    this.firstName = '',
    this.lastName = '',
    this.headline = '',
    this.location = '',
    this.email = '',
    this.username = '',
  });

  String get fullName => '$firstName $lastName'.trim();

  String get initials {
    final parts = '$firstName $lastName'
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'ME';
    return parts.take(3).map((p) => p[0].toUpperCase()).join();
  }

  UserProfile copyWith({
    String? firstName,
    String? lastName,
    String? headline,
    String? location,
    String? email,
    String? username,
    String? avatarUrl,
    String? coverUrl,
  }) {
    return UserProfile(
      avatarUrl: avatarUrl ?? this.avatarUrl,
      coverUrl: coverUrl ?? this.coverUrl,
      firstName: firstName ?? this.firstName,
      lastName: lastName ?? this.lastName,
      headline: headline ?? this.headline,
      location: location ?? this.location,
      email: email ?? this.email,
      username: username ?? this.username,
    );
  }

  Map<String, dynamic> toJson() => {
        'firstName': firstName,
        'lastName': lastName,
        'headline': headline,
        'location': location,
        'email': email,
        'username': username,
        'avatarUrl': avatarUrl,
        'coverUrl': coverUrl,
      };

  factory UserProfile.fromJson(Map<String, dynamic> json) => UserProfile(
        firstName: json['firstName'] as String? ?? '',
        lastName: json['lastName'] as String? ?? '',
        headline: json['headline'] as String? ?? '',
        location: json['location'] as String? ?? '',
        email: json['email'] as String? ?? '',
        username: json['username'] as String? ?? '',
        avatarUrl: json['avatarUrl'] as String? ?? '',
        coverUrl: json['coverUrl'] as String? ?? '',
      );
}

class ChatSession {
  final String id;
  final String title;
  /// Stored for older saves; always 'Today' when written, so it says nothing
  /// about when the chat was used. The history groups by [lastActiveAt].
  final String groupLabel;
  final bool isTrip;
  final DateTime createdAt;
  final List<ChatMessage> messages;

  /// When the chat was last used: its newest message, or when it was made.
  DateTime get lastActiveAt =>
      messages.isEmpty ? createdAt : messages.last.timestamp;

  const ChatSession({
    required this.id,
    required this.title,
    required this.groupLabel,
    required this.isTrip,
    required this.createdAt,
    required this.messages,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'groupLabel': groupLabel,
        'isTrip': isTrip,
        'createdAt': createdAt.toIso8601String(),
        'messages': messages.map((m) => m.toJson()).toList(),
      };

  factory ChatSession.fromJson(Map<String, dynamic> json) => ChatSession(
        id: json['id'] as String? ?? '',
        title: json['title'] as String? ?? 'New Trip',
        groupLabel: json['groupLabel'] as String? ?? 'Today',
        isTrip: json['isTrip'] as bool? ?? false,
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
            DateTime.now(),
        messages: (json['messages'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(ChatMessage.fromJson)
            .toList(),
      );
}

class LakbayAuthSession {
  final String accessToken;
  final String refreshToken;
  final int userId;
  final String fullName;
  final String email;
  final String role;

  const LakbayAuthSession({
    required this.accessToken,
    required this.refreshToken,
    required this.userId,
    required this.fullName,
    required this.email,
    required this.role,
  });

  Map<String, dynamic> toJson() => {
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'userId': userId,
        'fullName': fullName,
        'email': email,
        'role': role,
      };

  factory LakbayAuthSession.fromJson(Map<String, dynamic> json) =>
      LakbayAuthSession(
        accessToken: json['accessToken'] as String? ?? '',
        refreshToken: json['refreshToken'] as String? ?? '',
        userId: (json['userId'] as num?)?.toInt() ?? 0,
        fullName: json['fullName'] as String? ?? '',
        email: json['email'] as String? ?? '',
        role: json['role'] as String? ?? 'traveler',
      );
}

class RoadRouteLeg {
  final int? fromDestinationId;
  final int? toDestinationId;
  final String fromName;
  final String toName;
  final double distanceKm;
  final int durationMinutes;
  final bool isEstimated;

  const RoadRouteLeg({
    this.fromDestinationId,
    this.toDestinationId,
    required this.fromName,
    required this.toName,
    required this.distanceKm,
    required this.durationMinutes,
    this.isEstimated = false,
  });
}

class BackendRouteResult {
  final String routeProvider;
  final bool isEstimated;
  final double totalDistanceKm;
  final int totalDurationMinutes;
  final List<GeoPoint> geometryPoints;
  final List<String> warnings;
  final List<int> orderedDestinationIds;

  /// Road and sea parts in travel order (present when the trip crosses water).
  final List<RouteSegmentGeometry> segments;
  final List<SeaCrossingInfo> seaCrossings;

  const BackendRouteResult({
    required this.routeProvider,
    required this.isEstimated,
    required this.totalDistanceKm,
    required this.totalDurationMinutes,
    required this.geometryPoints,
    this.warnings = const [],
    this.orderedDestinationIds = const [],
    this.segments = const [],
    this.seaCrossings = const [],
  });
}

class BackendRoutePlanStop {
  final int? destinationId;
  final String name;
  final double lat;
  final double lng;
  final String? islandGroup;
  final String stayDurationType;
  final double visitHours;

  const BackendRoutePlanStop({
    this.destinationId,
    required this.name,
    required this.lat,
    required this.lng,
    this.islandGroup,
    required this.stayDurationType,
    required this.visitHours,
  });
}

class BackendRoutePlanDay {
  final int dayNumber;
  final List<BackendRoutePlanStop> stops;
  final double visitHours;
  final double transitHours;
  final double totalHours;
  final bool isContinuationDay;
  final String? continuationOfName;
  final bool isOverloaded;
  final String? overloadWarning;

  const BackendRoutePlanDay({
    required this.dayNumber,
    required this.stops,
    required this.visitHours,
    required this.transitHours,
    required this.totalHours,
    this.isContinuationDay = false,
    this.continuationOfName,
    this.isOverloaded = false,
    this.overloadWarning,
  });
}

class BackendRoutePlanResult {
  final RoutePlanOptimizationSummary summary;
  final List<String> warnings;
  final List<int> skippedDestinationIds;
  final List<BackendRoutePlanDay> days;
  final BackendRouteResult route;

  const BackendRoutePlanResult({
    required this.summary,
    required this.warnings,
    required this.skippedDestinationIds,
    required this.days,
    required this.route,
  });
}

/// A drawable part of a route. Road parts follow real roads unless
/// [isEstimated]; estimated parts are straight connectors drawn dashed.
class RouteSegmentGeometry {
  final TransportMode mode;
  final List<GeoPoint> points;
  final String fromName;
  final String toName;
  final bool isEstimated;

  const RouteSegmentGeometry({
    required this.mode,
    required this.points,
    required this.fromName,
    required this.toName,
    this.isEstimated = false,
  });

  bool get isSea => mode == TransportMode.ferry;

  Map<String, dynamic> toJson() => {
        'mode': mode.name,
        'points': points.map((p) => p.toJson()).toList(),
        'fromName': fromName,
        'toName': toName,
        if (isEstimated) 'isEstimated': isEstimated,
      };

  factory RouteSegmentGeometry.fromJson(Map<String, dynamic> json) =>
      RouteSegmentGeometry(
        mode: _transportModeFromName(json['mode'] as String?),
        points: (json['points'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(GeoPoint.fromJson)
            .toList(),
        fromName: json['fromName'] as String? ?? '',
        toName: json['toName'] as String? ?? '',
        isEstimated: json['isEstimated'] == true,
      );
}

/// A pier-to-pier boat ride (RoRo barge, passenger ferry or pump boat).
class SeaCrossingInfo {
  final String vesselType;
  final String boardPort;
  final String landPort;
  final double boardLat;
  final double boardLng;
  final double landLat;
  final double landLng;
  final int crossingMinutes;
  final int typicalWaitMinutes;
  final bool allowsPrivateVehicle;
  final String? scheduleText;
  final double? farePassenger;
  final double? fareVehicle;
  final bool verified;

  const SeaCrossingInfo({
    required this.vesselType,
    required this.boardPort,
    required this.landPort,
    required this.boardLat,
    required this.boardLng,
    required this.landLat,
    required this.landLng,
    required this.crossingMinutes,
    required this.typicalWaitMinutes,
    required this.allowsPrivateVehicle,
    this.scheduleText,
    this.farePassenger,
    this.fareVehicle,
    this.verified = false,
  });

  String get vesselLabel => switch (vesselType) {
        'roro_barge' => 'RoRo barge',
        'passenger_ferry' => 'Passenger ferry',
        'pump_boat' => 'Pump boat',
        _ => 'Boat',
      };

  Map<String, dynamic> toJson() => {
        'vesselType': vesselType,
        'boardPort': boardPort,
        'landPort': landPort,
        'boardLat': boardLat,
        'boardLng': boardLng,
        'landLat': landLat,
        'landLng': landLng,
        'crossingMinutes': crossingMinutes,
        'typicalWaitMinutes': typicalWaitMinutes,
        'allowsPrivateVehicle': allowsPrivateVehicle,
        if (scheduleText != null) 'scheduleText': scheduleText,
        if (farePassenger != null) 'farePassenger': farePassenger,
        if (fareVehicle != null) 'fareVehicle': fareVehicle,
        if (verified) 'verified': verified,
      };

  factory SeaCrossingInfo.fromJson(Map<String, dynamic> json) => SeaCrossingInfo(
        vesselType: json['vesselType'] as String? ?? '',
        boardPort: json['boardPort'] as String? ?? 'Pier',
        landPort: json['landPort'] as String? ?? 'Pier',
        boardLat: (json['boardLat'] as num?)?.toDouble() ?? 0,
        boardLng: (json['boardLng'] as num?)?.toDouble() ?? 0,
        landLat: (json['landLat'] as num?)?.toDouble() ?? 0,
        landLng: (json['landLng'] as num?)?.toDouble() ?? 0,
        crossingMinutes: (json['crossingMinutes'] as num?)?.toInt() ?? 0,
        typicalWaitMinutes: (json['typicalWaitMinutes'] as num?)?.toInt() ?? 0,
        allowsPrivateVehicle: json['allowsPrivateVehicle'] == true,
        scheduleText: json['scheduleText'] as String?,
        farePassenger: (json['farePassenger'] as num?)?.toDouble(),
        fareVehicle: (json['fareVehicle'] as num?)?.toDouble(),
        verified: json['verified'] == true,
      );
}

class TripMemberItem {
  final int tripMemberId;
  final int tripId;
  final int userId;
  final String fullName;
  final String? username;
  final String? avatarUrl;
  final String email;
  final String role;
  final String status;

  const TripMemberItem({
    required this.tripMemberId,
    required this.tripId,
    required this.userId,
    required this.fullName,
    this.username,
    this.avatarUrl,
    required this.email,
    required this.role,
    required this.status,
  });

  /// Invited but has not accepted yet. Their email is hidden by the server.
  bool get isPending => status == 'invited';

  factory TripMemberItem.fromJson(Map<String, dynamic> json) => TripMemberItem(
        tripMemberId: (json['trip_member_id'] as num?)?.toInt() ?? 0,
        tripId: (json['trip_id'] as num?)?.toInt() ?? 0,
        userId: (json['user_id'] as num?)?.toInt() ?? 0,
        fullName: (json['full_name'] ?? '').toString(),
        username: json['username']?.toString(),
        avatarUrl: _cleanOptionalUrl(json['avatar_url']),
        email: (json['email'] ?? '').toString(),
        role: (json['role'] ?? 'member').toString(),
        status: (json['status'] ?? 'active').toString(),
      );
}

/// A trip the signed-in traveler has been invited to and has not answered.
class TripInvitationItem {
  final int tripMemberId;
  final int tripId;
  final String tripTitle;
  final String invitedByName;
  final String role;

  const TripInvitationItem({
    required this.tripMemberId,
    required this.tripId,
    required this.tripTitle,
    required this.invitedByName,
    required this.role,
  });

  factory TripInvitationItem.fromJson(Map<String, dynamic> json) =>
      TripInvitationItem(
        tripMemberId: (json['trip_member_id'] as num?)?.toInt() ?? 0,
        tripId: (json['trip_id'] as num?)?.toInt() ?? 0,
        tripTitle: (json['trip_title'] ?? '').toString(),
        invitedByName: (json['invited_by_name'] ?? '').toString(),
        role: (json['role'] ?? 'member').toString(),
      );
}

/// Another traveler found while inviting (never includes an email).
class UserSearchItem {
  final int userId;
  final String username;
  final String fullName;
  final String? avatarUrl;

  const UserSearchItem({
    required this.userId,
    required this.username,
    required this.fullName,
    this.avatarUrl,
  });

  factory UserSearchItem.fromJson(Map<String, dynamic> json) => UserSearchItem(
        userId: (json['user_id'] as num?)?.toInt() ?? 0,
        username: (json['username'] ?? '').toString(),
        fullName: (json['full_name'] ?? '').toString(),
        avatarUrl: _cleanOptionalUrl(json['avatar_url']),
      );
}

class TripTaskItem {
  final int tripTaskId;
  final int tripId;
  final int? assignedTripMemberId;
  final String title;
  final String? description;
  final String status; // pending | ongoing | completed
  final DateTime? dueDate;

  const TripTaskItem({
    required this.tripTaskId,
    required this.tripId,
    this.assignedTripMemberId,
    required this.title,
    this.description,
    required this.status,
    this.dueDate,
  });

  factory TripTaskItem.fromJson(Map<String, dynamic> json) {
    final rawStatus = (json['status'] ?? 'pending').toString();
    return TripTaskItem(
      tripTaskId: (json['trip_task_id'] as num?)?.toInt() ?? 0,
      tripId: (json['trip_id'] as num?)?.toInt() ?? 0,
      assignedTripMemberId: (json['assigned_trip_member_id'] as num?)?.toInt(),
      title: (json['title'] ?? '').toString(),
      description: json['description']?.toString(),
      status: rawStatus == 'in_progress' ? 'ongoing' : rawStatus,
      dueDate: DateTime.tryParse(json['due_date']?.toString() ?? ''),
    );
  }
}

class TripExpenseItem {
  final int tripExpenseId;
  final int tripId;
  final int paidByTripMemberId;
  final String paidByFullName;
  final String category;
  final String title;
  final double amount;
  final DateTime expenseDate;
  final String? notes;
  final String status;

  const TripExpenseItem({
    required this.tripExpenseId,
    required this.tripId,
    required this.paidByTripMemberId,
    required this.paidByFullName,
    required this.category,
    required this.title,
    required this.amount,
    required this.expenseDate,
    this.notes,
    required this.status,
  });

  factory TripExpenseItem.fromJson(Map<String, dynamic> json) =>
      TripExpenseItem(
        tripExpenseId: (json['trip_expense_id'] as num?)?.toInt() ?? 0,
        tripId: (json['trip_id'] as num?)?.toInt() ?? 0,
        paidByTripMemberId:
            (json['paid_by_trip_member_id'] as num?)?.toInt() ?? 0,
        paidByFullName: (json['paid_by_full_name'] ?? 'Traveler').toString(),
        category: (json['category'] ?? 'other').toString(),
        title: (json['title'] ?? '').toString(),
        amount: _parseDoubleModel(json['amount']),
        expenseDate:
            DateTime.tryParse(json['expense_date']?.toString() ?? '') ??
                DateTime.now(),
        notes: json['notes']?.toString(),
        status: (json['status'] ?? 'active').toString(),
      );
}

class TripExpenseCategoryTotal {
  final String category;
  final double total;

  const TripExpenseCategoryTotal({
    required this.category,
    required this.total,
  });

  factory TripExpenseCategoryTotal.fromJson(Map<String, dynamic> json) =>
      TripExpenseCategoryTotal(
        category: (json['category'] ?? 'other').toString(),
        total: _parseDoubleModel(json['total']),
      );
}

class TripExpenseMemberBalance {
  final int tripMemberId;
  final int userId;
  final String fullName;
  final double paidTotal;
  final double shareTotal;
  final double netBalance;

  const TripExpenseMemberBalance({
    required this.tripMemberId,
    required this.userId,
    required this.fullName,
    required this.paidTotal,
    required this.shareTotal,
    required this.netBalance,
  });

  factory TripExpenseMemberBalance.fromJson(Map<String, dynamic> json) =>
      TripExpenseMemberBalance(
        tripMemberId: (json['trip_member_id'] as num?)?.toInt() ?? 0,
        userId: (json['user_id'] as num?)?.toInt() ?? 0,
        fullName: (json['full_name'] ?? '').toString(),
        paidTotal: _parseDoubleModel(json['paid_total']),
        shareTotal: _parseDoubleModel(json['share_total']),
        netBalance: _parseDoubleModel(json['net_balance']),
      );
}

class TripExpenseSummary {
  final int tripId;
  final double totalBudget;
  final double totalSpent;
  final double remainingBudget;
  final double overBudgetAmount;
  final bool isOverBudget;
  final double percentUsed;
  final String budgetAlertLevel; // ok | warning_80 | exceeded
  final int adultCount;
  final int childCount;
  final double adultShare;
  final double childShare;
  final List<TripExpenseCategoryTotal> categoryBreakdown;
  final List<TripExpenseMemberBalance> memberBalances;

  const TripExpenseSummary({
    required this.tripId,
    required this.totalBudget,
    required this.totalSpent,
    required this.remainingBudget,
    required this.overBudgetAmount,
    required this.isOverBudget,
    required this.percentUsed,
    required this.budgetAlertLevel,
    required this.adultCount,
    required this.childCount,
    required this.adultShare,
    required this.childShare,
    required this.categoryBreakdown,
    required this.memberBalances,
  });

  factory TripExpenseSummary.fromJson(Map<String, dynamic> json) =>
      TripExpenseSummary(
        tripId: (json['trip_id'] as num?)?.toInt() ?? 0,
        totalBudget: _parseDoubleModel(json['total_budget']),
        totalSpent: _parseDoubleModel(json['total_spent']),
        remainingBudget: _parseDoubleModel(json['remaining_budget']),
        overBudgetAmount: _parseDoubleModel(json['over_budget_amount']),
        isOverBudget: json['is_over_budget'] == true,
        percentUsed: _parseDoubleModel(json['percent_used']),
        budgetAlertLevel: (json['budget_alert_level'] ?? 'ok').toString(),
        adultCount: (json['adult_count'] as num?)?.toInt() ?? 1,
        childCount: (json['child_count'] as num?)?.toInt() ?? 0,
        adultShare: _parseDoubleModel(json['adult_share']),
        childShare: _parseDoubleModel(json['child_share']),
        categoryBreakdown:
            (json['category_breakdown'] as List<dynamic>? ?? const [])
                .whereType<Map<String, dynamic>>()
                .map(TripExpenseCategoryTotal.fromJson)
                .toList(),
        memberBalances:
            (json['member_balances'] as List<dynamic>? ?? const [])
                .whereType<Map<String, dynamic>>()
                .map(TripExpenseMemberBalance.fromJson)
                .toList(),
      );
}

class TripMemoryItem {
  final int tripMemoryId;
  final int tripId;
  final String uploadedByFullName;
  final int? destinationId;
  final String? destinationName;
  final String imageUrl;
  final String? localFilePath;
  final String? caption;
  final String? locationTag;
  final int likeCount;
  final int commentCount;
  final DateTime createdAt;
  final String uploadStatus; // synced | pending | failed
  final String? uploadError;
  final String? localBytesBase64;
  final bool isPublic;

  bool get isOutbox => uploadStatus != 'synced';

  const TripMemoryItem({
    required this.tripMemoryId,
    required this.tripId,
    required this.uploadedByFullName,
    this.destinationId,
    this.destinationName,
    required this.imageUrl,
    this.localFilePath,
    this.caption,
    this.locationTag,
    this.likeCount = 0,
    this.commentCount = 0,
    required this.createdAt,
    this.uploadStatus = 'synced',
    this.uploadError,
    this.localBytesBase64,
    this.isPublic = false,
  });

  TripMemoryItem copyWith({
    int? tripMemoryId,
    int? tripId,
    String? imageUrl,
    String? localFilePath,
    int? likeCount,
    String? uploadStatus,
    String? uploadError,
    String? localBytesBase64,
    bool? isPublic,
  }) =>
      TripMemoryItem(
        tripMemoryId: tripMemoryId ?? this.tripMemoryId,
        tripId: tripId ?? this.tripId,
        uploadedByFullName: uploadedByFullName,
        destinationId: destinationId,
        destinationName: destinationName,
        imageUrl: imageUrl ?? this.imageUrl,
        localFilePath: localFilePath ?? this.localFilePath,
        caption: caption,
        locationTag: locationTag,
        likeCount: likeCount ?? this.likeCount,
        commentCount: commentCount,
        createdAt: createdAt,
        uploadStatus: uploadStatus ?? this.uploadStatus,
        uploadError: uploadError ?? this.uploadError,
        localBytesBase64: localBytesBase64 ?? this.localBytesBase64,
        isPublic: isPublic ?? this.isPublic,
      );

  Map<String, dynamic> toJson() => {
        'trip_memory_id': tripMemoryId,
        'trip_id': tripId,
        'uploaded_by_full_name': uploadedByFullName,
        if (destinationId != null) 'destination_id': destinationId,
        if (destinationName != null) 'destination_name': destinationName,
        'image_url': imageUrl,
        if (localFilePath != null) 'local_file_path': localFilePath,
        if (caption != null) 'caption': caption,
        if (locationTag != null) 'location_tag': locationTag,
        'like_count': likeCount,
        'comment_count': commentCount,
        'created_at': createdAt.toIso8601String(),
        if (uploadStatus != 'synced') 'upload_status': uploadStatus,
        if (uploadError != null) 'upload_error': uploadError,
        if (localBytesBase64 != null) 'local_bytes_base64': localBytesBase64,
        'is_public': isPublic,
      };

  factory TripMemoryItem.fromJson(Map<String, dynamic> json) => TripMemoryItem(
        tripMemoryId: (json['trip_memory_id'] as num?)?.toInt() ?? 0,
        tripId: (json['trip_id'] as num?)?.toInt() ?? 0,
        uploadedByFullName:
            (json['uploaded_by_full_name'] ?? 'Traveler').toString(),
        destinationId: (json['destination_id'] as num?)?.toInt(),
        destinationName: json['destination_name']?.toString(),
        imageUrl: (json['image_url'] ?? '').toString(),
        localFilePath: json['local_file_path']?.toString(),
        caption: json['caption']?.toString(),
        locationTag: json['location_tag']?.toString(),
        likeCount: (json['like_count'] as num?)?.toInt() ?? 0,
        commentCount: (json['comment_count'] as num?)?.toInt() ?? 0,
        createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
            DateTime.now(),
        uploadStatus: (json['upload_status'] ?? 'synced').toString(),
        uploadError: json['upload_error']?.toString(),
        localBytesBase64: json['local_bytes_base64']?.toString(),
        isPublic: json['is_public'] == true,
      );
}

class PublicDestinationMemory {
  final int tripMemoryId;
  final int destinationId;
  final String imageUrl;
  final String? caption;
  final String? locationTag;
  final DateTime? takenAt;
  final DateTime createdAt;
  final int likeCount;
  final String travelerDisplayName;
  final String? travelerUsername;
  final String? travelerAvatarUrl;

  const PublicDestinationMemory({
    required this.tripMemoryId,
    required this.destinationId,
    required this.imageUrl,
    this.caption,
    this.locationTag,
    this.takenAt,
    required this.createdAt,
    this.likeCount = 0,
    required this.travelerDisplayName,
    this.travelerUsername,
    this.travelerAvatarUrl,
  });

  factory PublicDestinationMemory.fromJson(Map<String, dynamic> json) =>
      PublicDestinationMemory(
        tripMemoryId: (json['trip_memory_id'] as num?)?.toInt() ?? 0,
        destinationId: (json['destination_id'] as num?)?.toInt() ?? 0,
        imageUrl: (json['image_url'] ?? '').toString(),
        caption: json['caption']?.toString(),
        locationTag: json['location_tag']?.toString(),
        takenAt: DateTime.tryParse(json['taken_at']?.toString() ?? ''),
        createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
            DateTime.now(),
        likeCount: (json['like_count'] as num?)?.toInt() ?? 0,
        travelerDisplayName:
            (json['traveler_display_name'] ?? 'Lakbay Traveler').toString(),
        travelerUsername: json['traveler_username']?.toString(),
        travelerAvatarUrl: json['traveler_avatar_url']?.toString(),
      );
}

class AppNotificationItem {
  final int notificationId;
  final int? actorUserId;
  final String? actorFullName;
  final int? tripId;
  final String? tripTitle;
  final String eventType;
  final String title;
  final String message;
  final String? entityType;
  final int? entityId;
  final Map<String, dynamic> metadata;
  final bool isRead;
  final DateTime createdAt;

  const AppNotificationItem({
    required this.notificationId,
    this.actorUserId,
    this.actorFullName,
    this.tripId,
    this.tripTitle,
    required this.eventType,
    required this.title,
    required this.message,
    this.entityType,
    this.entityId,
    this.metadata = const {},
    required this.isRead,
    required this.createdAt,
  });

  int? get resolvedFriendshipId => entityType == 'friendship'
      ? entityId
      : (metadata['friendship_id'] as num?)?.toInt();

  int? get resolvedAiRunId => entityType == 'ai_run'
      ? entityId
      : (metadata['ai_generation_run_id'] as num?)?.toInt();

  AppNotificationItem copyWith({bool? isRead}) => AppNotificationItem(
        notificationId: notificationId,
        actorUserId: actorUserId,
        actorFullName: actorFullName,
        tripId: tripId,
        tripTitle: tripTitle,
        eventType: eventType,
        title: title,
        message: message,
        entityType: entityType,
        entityId: entityId,
        metadata: metadata,
        isRead: isRead ?? this.isRead,
        createdAt: createdAt,
      );

  factory AppNotificationItem.fromJson(Map<String, dynamic> json) {
    final rawMeta = json['metadata'];
    return AppNotificationItem(
      notificationId: (json['notification_id'] as num?)?.toInt() ?? 0,
      actorUserId: (json['actor_user_id'] as num?)?.toInt(),
      actorFullName: _cleanOptionalUrl(json['actor_full_name']),
      tripId: (json['trip_id'] as num?)?.toInt(),
      tripTitle: json['trip_title']?.toString(),
      eventType: (json['event_type'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      message: (json['message'] ?? '').toString(),
      entityType: _cleanOptionalUrl(json['entity_type']),
      entityId: (json['entity_id'] as num?)?.toInt(),
      metadata: rawMeta is Map
          ? rawMeta.map((k, v) => MapEntry(k.toString(), v))
          : const {},
      isRead: json['is_read'] == true,
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

class TripReviewItem {
  final int tripReviewId;
  final int tripId;
  final String fullName;
  final int postTripRating;
  final int accuracyRating;
  final int routeEfficiencyRating;
  final int budgetAdherenceRating;
  final int overallExperienceRating;
  final String? comments;
  final DateTime createdAt;

  const TripReviewItem({
    required this.tripReviewId,
    required this.tripId,
    required this.fullName,
    required this.postTripRating,
    required this.accuracyRating,
    required this.routeEfficiencyRating,
    required this.budgetAdherenceRating,
    required this.overallExperienceRating,
    this.comments,
    required this.createdAt,
  });

  factory TripReviewItem.fromJson(Map<String, dynamic> json) => TripReviewItem(
        tripReviewId: (json['trip_review_id'] as num?)?.toInt() ?? 0,
        tripId: (json['trip_id'] as num?)?.toInt() ?? 0,
        fullName: (json['full_name'] ?? 'Traveler').toString(),
        postTripRating: (json['post_trip_rating'] as num?)?.toInt() ?? 5,
        accuracyRating: (json['accuracy_rating'] as num?)?.toInt() ?? 5,
        routeEfficiencyRating:
            (json['route_efficiency_rating'] as num?)?.toInt() ?? 5,
        budgetAdherenceRating:
            (json['budget_adherence_rating'] as num?)?.toInt() ?? 5,
        overallExperienceRating:
            (json['overall_experience_rating'] as num?)?.toInt() ?? 5,
        comments: json['comments']?.toString(),
        createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
            DateTime.now(),
      );
}

class AppAssessmentData {
  final int? functionalSuitabilityRating;
  final int? informationAccuracyRating;
  final int? performanceRating;
  final int? interactionRating;
  final int? reliabilityRating;
  final int? sharingClarityRating;
  final String? comment;

  const AppAssessmentData({
    this.functionalSuitabilityRating,
    this.informationAccuracyRating,
    this.performanceRating,
    this.interactionRating,
    this.reliabilityRating,
    this.sharingClarityRating,
    this.comment,
  });

  factory AppAssessmentData.fromJson(Map<String, dynamic> json) =>
      AppAssessmentData(
        functionalSuitabilityRating:
            (json['functional_suitability_rating'] as num?)?.toInt(),
        informationAccuracyRating:
            (json['information_accuracy_rating'] as num?)?.toInt(),
        performanceRating: (json['performance_rating'] as num?)?.toInt(),
        interactionRating: (json['interaction_rating'] as num?)?.toInt(),
        reliabilityRating: (json['reliability_rating'] as num?)?.toInt(),
        sharingClarityRating:
            (json['sharing_clarity_rating'] as num?)?.toInt(),
        comment: json['comment']?.toString(),
      );
}

/// A preference the traveler can choose (for example "Nature attractions"),
/// served by the API from `GET /destinations/facets`. Nothing about which
/// preferences exist is typed into the app.
class PreferenceGroup {
  final String key;
  final String label;
  final String description;
  final int count;
  final List<PreferenceSubtype> subtypes;

  const PreferenceGroup({
    required this.key,
    required this.label,
    this.description = '',
    this.count = 0,
    this.subtypes = const [],
  });

  factory PreferenceGroup.fromJson(Map<String, dynamic> json) =>
      PreferenceGroup(
        key: (json['key'] ?? '').toString(),
        label: (json['label'] ?? '').toString(),
        description: (json['description'] ?? '').toString(),
        count: (json['count'] as num?)?.toInt() ?? 0,
        subtypes: (json['subtypes'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(PreferenceSubtype.fromJson)
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'key': key,
        'label': label,
        'description': description,
        'count': count,
        'subtypes': subtypes.map((s) => s.toJson()).toList(),
      };
}

class PreferenceSubtype {
  final String key;
  final String label;
  final int count;

  const PreferenceSubtype({
    required this.key,
    required this.label,
    this.count = 0,
  });

  factory PreferenceSubtype.fromJson(Map<String, dynamic> json) =>
      PreferenceSubtype(
        key: (json['key'] ?? '').toString(),
        label: (json['label'] ?? '').toString(),
        count: (json['count'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {'key': key, 'label': label, 'count': count};
}

class CategoryFacet {
  final String key;
  final String label;
  final int count;
  final String group;
  final List<String> groups;
  final List<String> examples;

  const CategoryFacet({
    required this.key,
    required this.label,
    this.count = 0,
    this.group = 'other',
    this.groups = const [],
    this.examples = const [],
  });

  factory CategoryFacet.fromJson(Map<String, dynamic> json) => CategoryFacet(
        key: (json['key'] ?? '').toString(),
        label: (json['label'] ?? '').toString(),
        count: (json['count'] as num?)?.toInt() ?? 0,
        group: (json['group'] ?? 'other').toString(),
        groups: (json['groups'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        examples: (json['examples'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'key': key,
        'label': label,
        'count': count,
        'group': group,
        if (groups.isNotEmpty) 'groups': groups,
        if (examples.isNotEmpty) 'examples': examples,
      };
}

class TopPlaceRecommendation {
  final int rank;
  final int destinationId;
  final String name;
  final String? district;
  final String? category;
  final String? imageUrl;
  final double? estimatedCost;
  final double score;
  final List<String> reasons;
  final bool routeVerified;
  final String travelMode;
  final int? travelMinutes;
  final double? travelDistanceKm;

  /// The place's pin, from the server, so a card never needs a guessed location.
  final double? lat;
  final double? lng;

  /// 1 fits every limit; 2 or 3 relax a limit (the first reasons say which).
  final int matchTier;

  const TopPlaceRecommendation({
    required this.rank,
    required this.destinationId,
    required this.name,
    this.district,
    this.category,
    this.imageUrl,
    this.estimatedCost,
    required this.score,
    this.reasons = const [],
    required this.routeVerified,
    required this.travelMode,
    this.travelMinutes,
    this.travelDistanceKm,
    this.lat,
    this.lng,
    this.matchTier = 1,
  });

  String get fallbackAssetPath =>
      ownPhotoAssetFor(name);

  Map<String, dynamic> toJson() => {
        'rank': rank,
        'destination_id': destinationId,
        'name': name,
        if (district != null) 'district': district,
        if (category != null) 'category': category,
        if (imageUrl != null) 'image_url': imageUrl,
        if (estimatedCost != null) 'estimated_cost': estimatedCost,
        'score': score,
        'reasons': reasons,
        'route_verified': routeVerified,
        'travel_mode': travelMode,
        if (travelMinutes != null) 'travel_minutes': travelMinutes,
        if (travelDistanceKm != null) 'travel_distance_km': travelDistanceKm,
        if (lat != null) 'lat': lat,
        if (lng != null) 'lng': lng,
        if (matchTier != 1) 'match_tier': matchTier,
      };

  factory TopPlaceRecommendation.fromJson(Map<String, dynamic> json) {
    final minutes = json['travel_minutes'] ?? json['route_duration_minutes'];
    final distanceKm = json['travel_distance_km'] ?? json['route_distance_km'];
    return TopPlaceRecommendation(
      rank: (json['rank'] as num?)?.toInt() ?? 0,
      destinationId: (json['destination_id'] as num?)?.toInt() ?? 0,
      name: (json['name'] ?? '').toString(),
      district: json['district']?.toString(),
      category: json['category']?.toString(),
      imageUrl: json['image_url']?.toString(),
      estimatedCost: json['estimated_cost'] == null
          ? null
          : _parseDoubleModel(json['estimated_cost']),
      score: _parseDoubleModel(json['score']),
      reasons: (json['reasons'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      routeVerified: json['route_verified'] == true,
      travelMode: (json['travel_mode'] ?? 'driving').toString(),
      travelMinutes: (minutes as num?)?.toInt(),
      travelDistanceKm:
          distanceKm == null ? null : _parseDoubleModel(distanceKm),
      lat: (json['lat'] as num?)?.toDouble(),
      lng: (json['lng'] as num?)?.toDouble(),
      matchTier: (json['match_tier'] as num?)?.toInt() ?? 1,
    );
  }
}

class TopPlacesResult {
  final String method;
  final List<TopPlaceRecommendation> items;
  final List<String> warnings;

  const TopPlacesResult({
    required this.method,
    required this.items,
    this.warnings = const [],
  });

  factory TopPlacesResult.fromJson(Map<String, dynamic> json) =>
      TopPlacesResult(
        method: (json['method'] ?? 'simple_additive_weighting').toString(),
        items: (json['items'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(TopPlaceRecommendation.fromJson)
            .toList(),
        warnings: (json['warnings'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

/// The bundled photo of this exact place, or an empty string when the app has
/// none. A match needs the place's own name: a photo of Samal Island's beach is
/// not a photo of any other Samal resort, and the old "closest region" guess put
/// People's Park or Eden on places that look nothing like them.
String ownPhotoAssetFor(String seed) {
  final lower = seed.toLowerCase();
  const photos = <(String, List<String>)>[
    ('01-samal-island.jpg', ['samal island beach area', 'samal island (igacos)']),
    ('02-dahican-mati.jpg', ['dahican beach']),
    ('03-mount-apo.jpg', ['mount apo']),
    ('04-eden-toril.jpg', ['eden nature park']),
    ('05-aliwagwag-falls.jpg', ['aliwagwag']),
    ('06-cape-san-agustin.jpg', ['cape san agustin']),
    ('07-malagos-eagle.jpg', ['philippine eagle center']),
    ('08-peoples-park.jpg', ["people's park", 'peoples park']),
    ('09-marilog-bemwa.jpg', ['marilog highlands']),
    ('10-calamba-clouds.jpg', ['maragusan sea of clouds']),
  ];
  for (final (file, names) in photos) {
    if (names.any(lower.contains)) return 'assets/home_backdrops/$file';
  }
  return '';
}

double _parseDoubleModel(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? 0.0;
  return 0.0;
}


/// A value older builds saved as an invented default ("29°C / 84°F",
/// "Dec – May (Dry)") is treated as not set.
String _unlessInvented(String? value, String invented) =>
    (value == null || value.trim() == invented) ? '' : value;

String? _cleanOptionalUrl(Object? raw) {
  final text = raw?.toString().trim();
  return (text == null || text.isEmpty) ? null : text;
}

class FriendUserSummary {
  final int userId;
  final String fullName;
  final String? username;
  final String? avatarUrl;
  final String? coverUrl;
  final String? headline;
  final String? location;

  const FriendUserSummary({
    required this.userId,
    required this.fullName,
    this.username,
    this.avatarUrl,
    this.coverUrl,
    this.headline,
    this.location,
  });

  String get initials {
    final parts = fullName
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'L';
    return parts.take(2).map((p) => p[0].toUpperCase()).join();
  }

  factory FriendUserSummary.fromJson(Map<String, dynamic> json) =>
      FriendUserSummary(
        userId: (json['user_id'] as num?)?.toInt() ?? 0,
        fullName: (json['full_name'] ?? '').toString(),
        username: _cleanOptionalUrl(json['username']),
        avatarUrl: _cleanOptionalUrl(json['avatar_url']),
        coverUrl: _cleanOptionalUrl(json['cover_url']),
        headline: _cleanOptionalUrl(json['headline']),
        location: _cleanOptionalUrl(json['location']),
      );
}

class FriendListItem extends FriendUserSummary {
  final int friendshipId;
  final int mutualFriendsCount;
  final int sharedTripsCount;
  final DateTime? friendsSince;

  const FriendListItem({
    required this.friendshipId,
    required super.userId,
    required super.fullName,
    super.username,
    super.avatarUrl,
    super.coverUrl,
    super.headline,
    super.location,
    this.mutualFriendsCount = 0,
    this.sharedTripsCount = 0,
    this.friendsSince,
  });

  factory FriendListItem.fromJson(Map<String, dynamic> json) => FriendListItem(
        friendshipId: (json['friendship_id'] as num?)?.toInt() ?? 0,
        userId: (json['user_id'] as num?)?.toInt() ?? 0,
        fullName: (json['full_name'] ?? '').toString(),
        username: _cleanOptionalUrl(json['username']),
        avatarUrl: _cleanOptionalUrl(json['avatar_url']),
        coverUrl: _cleanOptionalUrl(json['cover_url']),
        headline: _cleanOptionalUrl(json['headline']),
        location: _cleanOptionalUrl(json['location']),
        mutualFriendsCount:
            (json['mutual_friends_count'] as num?)?.toInt() ?? 0,
        sharedTripsCount: (json['shared_trips_count'] as num?)?.toInt() ?? 0,
        friendsSince:
            DateTime.tryParse(json['friends_since']?.toString() ?? ''),
      );
}

class FriendRequestItem {
  final int friendshipId;
  final String direction; // incoming | outgoing
  final FriendUserSummary otherUser;
  final int mutualFriendsCount;
  final DateTime createdAt;

  const FriendRequestItem({
    required this.friendshipId,
    required this.direction,
    required this.otherUser,
    this.mutualFriendsCount = 0,
    required this.createdAt,
  });

  factory FriendRequestItem.fromJson(Map<String, dynamic> json) {
    final other = json['other_user'];
    return FriendRequestItem(
      friendshipId: (json['friendship_id'] as num?)?.toInt() ?? 0,
      direction: (json['direction'] ?? 'incoming').toString(),
      otherUser: other is Map<String, dynamic>
          ? FriendUserSummary.fromJson(other)
          : const FriendUserSummary(userId: 0, fullName: 'Traveler'),
      mutualFriendsCount: (json['mutual_friends_count'] as num?)?.toInt() ?? 0,
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '') ??
              DateTime.now(),
    );
  }
}

class FriendSearchResult {
  final int userId;
  final String username;
  final String fullName;
  final String? avatarUrl;
  final String? headline;
  final String? location;
  final String friendshipStatus; // none | outgoing_pending | incoming_pending | friends
  final int? friendshipId;
  final int mutualFriendsCount;

  const FriendSearchResult({
    required this.userId,
    required this.username,
    required this.fullName,
    this.avatarUrl,
    this.headline,
    this.location,
    required this.friendshipStatus,
    this.friendshipId,
    this.mutualFriendsCount = 0,
  });

  String get initials {
    final parts = fullName
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'L';
    return parts.take(2).map((p) => p[0].toUpperCase()).join();
  }

  FriendSearchResult copyWith({
    String? friendshipStatus,
    int? friendshipId,
    bool clearFriendshipId = false,
  }) =>
      FriendSearchResult(
        userId: userId,
        username: username,
        fullName: fullName,
        avatarUrl: avatarUrl,
        headline: headline,
        location: location,
        friendshipStatus: friendshipStatus ?? this.friendshipStatus,
        friendshipId:
            clearFriendshipId ? null : (friendshipId ?? this.friendshipId),
        mutualFriendsCount: mutualFriendsCount,
      );

  factory FriendSearchResult.fromJson(Map<String, dynamic> json) =>
      FriendSearchResult(
        userId: (json['user_id'] as num?)?.toInt() ?? 0,
        username: (json['username'] ?? '').toString(),
        fullName: (json['full_name'] ?? '').toString(),
        avatarUrl: _cleanOptionalUrl(json['avatar_url']),
        headline: _cleanOptionalUrl(json['headline']),
        location: _cleanOptionalUrl(json['location']),
        friendshipStatus: (json['friendship_status'] ?? 'none').toString(),
        friendshipId: (json['friendship_id'] as num?)?.toInt(),
        mutualFriendsCount:
            (json['mutual_friends_count'] as num?)?.toInt() ?? 0,
      );
}

class TravelerPublicProfile extends FriendUserSummary {
  final String friendshipStatus;
  final int? friendshipId;
  final int friendsCount;
  final int mutualFriendsCount;
  final int sharedTripsCount;

  const TravelerPublicProfile({
    required super.userId,
    required super.fullName,
    super.username,
    super.avatarUrl,
    super.coverUrl,
    super.headline,
    super.location,
    required this.friendshipStatus,
    this.friendshipId,
    this.friendsCount = 0,
    this.mutualFriendsCount = 0,
    this.sharedTripsCount = 0,
  });

  TravelerPublicProfile copyWith({
    String? friendshipStatus,
    int? friendshipId,
    bool clearFriendshipId = false,
    int? friendsCount,
  }) =>
      TravelerPublicProfile(
        userId: userId,
        fullName: fullName,
        username: username,
        avatarUrl: avatarUrl,
        coverUrl: coverUrl,
        headline: headline,
        location: location,
        friendshipStatus: friendshipStatus ?? this.friendshipStatus,
        friendshipId:
            clearFriendshipId ? null : (friendshipId ?? this.friendshipId),
        friendsCount: friendsCount ?? this.friendsCount,
        mutualFriendsCount: mutualFriendsCount,
        sharedTripsCount: sharedTripsCount,
      );

  factory TravelerPublicProfile.fromJson(Map<String, dynamic> json) =>
      TravelerPublicProfile(
        userId: (json['user_id'] as num?)?.toInt() ?? 0,
        fullName: (json['full_name'] ?? '').toString(),
        username: _cleanOptionalUrl(json['username']),
        avatarUrl: _cleanOptionalUrl(json['avatar_url']),
        coverUrl: _cleanOptionalUrl(json['cover_url']),
        headline: _cleanOptionalUrl(json['headline']),
        location: _cleanOptionalUrl(json['location']),
        friendshipStatus: (json['friendship_status'] ?? 'none').toString(),
        friendshipId: (json['friendship_id'] as num?)?.toInt(),
        friendsCount: (json['friends_count'] as num?)?.toInt() ?? 0,
        mutualFriendsCount:
            (json['mutual_friends_count'] as num?)?.toInt() ?? 0,
        sharedTripsCount: (json['shared_trips_count'] as num?)?.toInt() ?? 0,
      );
}

class AiRunStatusItem {
  final int aiGenerationRunId;
  final String requestPurpose; // chat | itinerary_generation | itinerary_refinement
  final String status; // running | succeeded | failed
  final String? errorMessage;
  final Map<String, dynamic>? resultPayload;
  final DateTime createdAt;
  final DateTime updatedAt;

  const AiRunStatusItem({
    required this.aiGenerationRunId,
    required this.requestPurpose,
    required this.status,
    this.errorMessage,
    this.resultPayload,
    required this.createdAt,
    required this.updatedAt,
  });

  factory AiRunStatusItem.fromJson(Map<String, dynamic> json) {
    final rawPayload = json['result_payload'];
    return AiRunStatusItem(
      aiGenerationRunId:
          (json['ai_generation_run_id'] as num?)?.toInt() ?? 0,
      requestPurpose: (json['request_purpose'] ?? '').toString(),
      status: (json['status'] ?? 'running').toString(),
      errorMessage: _cleanOptionalUrl(json['error_message']),
      resultPayload: rawPayload is Map
          ? rawPayload.map((k, v) => MapEntry(k.toString(), v))
          : null,
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(json['updated_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}
