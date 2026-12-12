import '../models/travel_models.dart';

class LakbayApiException implements Exception {
  final int? statusCode;
  final String message;
  final String? code;
  final int? retryAfterSeconds;

  const LakbayApiException(
    this.message, {
    this.statusCode,
    this.code,
    this.retryAfterSeconds,
  });

  @override
  String toString() => message;
}

/// Google sign-in worked, but there is no Lakbay account for that email yet.
/// The app asks the traveler before creating one.
class GoogleAccountNotRegistered extends LakbayApiException {
  final String email;
  final String fullName;

  /// The Google token to send again once the traveler confirms.
  String idToken = '';

  GoogleAccountNotRegistered({required this.email, required this.fullName})
      : super(
          'No Lakbay account uses this Google email yet.',
          statusCode: 409,
          code: 'google_account_not_registered',
        );
}

sealed class AiChatResult {
  const AiChatResult();
}

class AiChatSuccess extends AiChatResult {
  final int? aiGenerationRunId;
  final String replyText;
  final String modelId;
  final List<Map<String, dynamic>> results;
  final List<Map<String, dynamic>> retrievedContext;
  final Map<String, dynamic>? planning;

  const AiChatSuccess({
    this.aiGenerationRunId,
    required this.replyText,
    required this.modelId,
    this.results = const [],
    this.retrievedContext = const [],
    this.planning,
  });
}

class AiChatFailure extends AiChatResult {
  final String code;
  final String message;
  final int? statusCode;
  final int? retryAfterSeconds;

  const AiChatFailure({
    required this.code,
    required this.message,
    this.statusCode,
    this.retryAfterSeconds,
  });

  /// Codes for a used-up daily allowance: waiting a minute will not help, so the
  /// traveler is told what will (signing in, or coming back tomorrow).
  static const dailyLimitCodes = {
    'ai_user_daily_limit_exceeded',
    'ai_guest_daily_limit_exceeded',
    'ai_guest_capacity_reached',
  };

  bool get isDailyLimit => dailyLimitCodes.contains(code);

  String userFacingMessage() {
    if (isDailyLimit) {
      if (message.isNotEmpty) return message;
      return code == 'ai_user_daily_limit_exceeded'
          ? "You've reached today's AI limit. Please try again tomorrow."
          : "Guest chat is full for today. Sign in to keep chatting.";
    }
    if (code == 'groq_rate_limit_exceeded' ||
        code == 'groq_model_rate_limit_exceeded' ||
        code == 'ai_user_rate_limit_exceeded' ||
        statusCode == 429) {
      return retryAfterSeconds != null && retryAfterSeconds! > 0
          ? 'Lakbay AI is busy right now. Please wait ${retryAfterSeconds}s and try again.'
          : 'Lakbay AI is busy right now. Please try again in a moment.';
    }
    if (code == 'network_error') {
      return "I couldn't reach Lakbay AI just now. Check your connection and try again.";
    }
    if (statusCode != null && statusCode! >= 500) {
      return 'Lakbay AI ran into a temporary server issue. Please try again.';
    }
    return message.isNotEmpty
        ? message
        : 'Lakbay AI could not answer just now. Please try again.';
  }
}

sealed class AiItineraryResult {
  const AiItineraryResult();
}

class AiItinerarySuccess extends AiItineraryResult {
  final int? generationRunId;
  final List<Map<String, dynamic>> options;
  final Map<String, dynamic>? planningPreview;

  const AiItinerarySuccess({
    required this.generationRunId,
    required this.options,
    this.planningPreview,
  });
}

class AiItineraryFailure extends AiItineraryResult {
  final String code;
  final String message;
  final int? statusCode;
  final int? retryAfterSeconds;

  const AiItineraryFailure({
    required this.code,
    required this.message,
    this.statusCode,
    this.retryAfterSeconds,
  });

  String userFacingMessage() => switch (code) {
        'groq_rate_limit_exceeded' ||
        'groq_model_rate_limit_exceeded' =>
          retryAfterSeconds != null && retryAfterSeconds! > 0
              ? 'The AI is busy right now. Try again in ${retryAfterSeconds}s.'
              : 'The AI is busy right now. Please try again in a moment.',
        'planning_over_budget' =>
          'Your picks cost more than your budget. Raise the budget or remove a place.',
        'planning_selection_invalid' ||
        'planning_input_mismatch' =>
          message.isNotEmpty
              ? message
              : 'Please review your trip details and picks before generating.',
        'ai_user_rate_limit_exceeded' ||
        'ai_user_daily_limit_exceeded' =>
          message.isNotEmpty
              ? message
              : "You've reached today's AI limit. Please try again later.",
        'network_error' =>
          "Couldn't reach Lakbay AI. Check your connection and try again.",
        _ => "I couldn't draft that one. Try again.",
      };
}

class RouteTrafficInfo {
  final String status; // 'live' | 'limited_coverage' | 'unavailable_no_provider' | 'disabled'
  final String? provider;
  final int? delaySeconds;
  final List<String> congestionSegments;
  final String? advisory;

  const RouteTrafficInfo({
    required this.status,
    this.provider,
    this.delaySeconds,
    this.congestionSegments = const [],
    this.advisory,
  });

  bool get isLive => status == 'live';
  bool get hasCongestionData =>
      congestionSegments.any((c) => c != 'unknown' && c.isNotEmpty);
}

class RoadRouteSegment {
  final bool estimated;
  final String mode; // 'road' | 'ferry' | 'sea_link' | 'unrouted'
  final String? warning;
  final String? reason;
  final List<GeoPoint> points;
  final String fromName;
  final String toName;
  final List<String> congestionSegments;

  const RoadRouteSegment({
    required this.estimated,
    required this.mode,
    this.warning,
    this.reason,
    required this.points,
    this.fromName = '',
    this.toName = '',
    this.congestionSegments = const [],
  });

  bool get isSea => mode == 'ferry' || mode == 'sea_link';

  RouteSegmentGeometry? toGeometry() {
    if (points.length < 2) return null;
    return RouteSegmentGeometry(
      mode: isSea ? TransportMode.ferry : TransportMode.car,
      points: points,
      fromName: fromName,
      toName: toName,
      isEstimated: estimated,
    );
  }
}

class RoadRouteResult extends BackendRouteResult {
  final RouteTrafficInfo traffic;
  final List<RoadRouteSegment> detailSegments;
  final List<RoadRouteLeg> legs;
  final String? diagnosticReason;
  final List<int> skippedDestinationIds;

  const RoadRouteResult({
    required super.routeProvider,
    required super.isEstimated,
    required super.totalDistanceKm,
    required super.totalDurationMinutes,
    required super.geometryPoints,
    super.warnings = const [],
    super.orderedDestinationIds = const [],
    super.segments = const [],
    super.seaCrossings = const [],
    required this.traffic,
    this.detailSegments = const [],
    this.legs = const [],
    this.diagnosticReason,
    this.skippedDestinationIds = const [],
  });

  factory RoadRouteResult.fromBackendRoute(
    BackendRouteResult route, {
    RouteTrafficInfo? traffic,
    List<RoadRouteSegment>? detailSegments,
    String? diagnosticReason,
    List<int> skippedDestinationIds = const [],
  }) {
    if (route is RoadRouteResult &&
        traffic == null &&
        detailSegments == null &&
        diagnosticReason == null &&
        skippedDestinationIds.isEmpty) {
      return route;
    }
    return RoadRouteResult(
      routeProvider: route.routeProvider,
      isEstimated: route.isEstimated,
      totalDistanceKm: route.totalDistanceKm,
      totalDurationMinutes: route.totalDurationMinutes,
      geometryPoints: route.geometryPoints,
      warnings: route.warnings,
      orderedDestinationIds: route.orderedDestinationIds,
      segments: route.segments,
      seaCrossings: route.seaCrossings,
      traffic: traffic ??
          (route is RoadRouteResult
              ? route.traffic
              : const RouteTrafficInfo(status: 'disabled')),
      detailSegments: detailSegments ??
          (route is RoadRouteResult
              ? route.detailSegments
              : [
                  for (final s in route.segments)
                    RoadRouteSegment(
                      estimated: s.isEstimated,
                      mode: s.isSea ? 'sea_link' : (s.isEstimated ? 'unrouted' : 'road'),
                      points: s.points,
                      fromName: s.fromName,
                      toName: s.toName,
                    ),
                ]),
      legs: route is RoadRouteResult ? route.legs : const [],
      diagnosticReason: diagnosticReason ??
          (route is RoadRouteResult ? route.diagnosticReason : null),
      skippedDestinationIds: skippedDestinationIds.isNotEmpty
          ? skippedDestinationIds
          : (route is RoadRouteResult ? route.skippedDestinationIds : const []),
    );
  }

  RoadRouteResult copyWith({
    String? routeProvider,
    bool? isEstimated,
    double? totalDistanceKm,
    int? totalDurationMinutes,
    List<GeoPoint>? geometryPoints,
    List<String>? warnings,
    List<int>? orderedDestinationIds,
    List<RouteSegmentGeometry>? segments,
    List<SeaCrossingInfo>? seaCrossings,
    RouteTrafficInfo? traffic,
    List<RoadRouteSegment>? detailSegments,
    List<RoadRouteLeg>? legs,
    String? diagnosticReason,
    List<int>? skippedDestinationIds,
  }) {
    return RoadRouteResult(
      routeProvider: routeProvider ?? this.routeProvider,
      isEstimated: isEstimated ?? this.isEstimated,
      totalDistanceKm: totalDistanceKm ?? this.totalDistanceKm,
      totalDurationMinutes: totalDurationMinutes ?? this.totalDurationMinutes,
      geometryPoints: geometryPoints ?? this.geometryPoints,
      warnings: warnings ?? this.warnings,
      orderedDestinationIds: orderedDestinationIds ?? this.orderedDestinationIds,
      segments: segments ?? this.segments,
      seaCrossings: seaCrossings ?? this.seaCrossings,
      traffic: traffic ?? this.traffic,
      detailSegments: detailSegments ?? this.detailSegments,
      legs: legs ?? this.legs,
      diagnosticReason: diagnosticReason ?? this.diagnosticReason,
      skippedDestinationIds:
          skippedDestinationIds ?? this.skippedDestinationIds,
    );
  }
}

class RouteFetchAttempt {
  final RoadRouteResult? route;
  final String? errorCode;
  final int? statusCode;
  final String? errorMessage;
  final List<int> missingDestinationIds;

  const RouteFetchAttempt({
    this.route,
    this.errorCode,
    this.statusCode,
    this.errorMessage,
    this.missingDestinationIds = const [],
  });

  bool get isSuccess => route != null;
}

