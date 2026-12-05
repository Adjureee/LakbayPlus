import '../models/travel_models.dart';
import 'travel_repository.dart';

/// Where tapping a notification (in the app or a push) should take the traveler.
class NotificationTarget {
  /// A pending invitation: shown on the Trips tab, where it can be answered.
  final bool showInvitations;

  /// A friend alert: opens the Friends screen or requester's profile card.
  final bool openFriends;
  final int? profileUserId;

  /// An AI completion alert: switches to AI Chat and hydrates [aiRunId] if present.
  final bool openAiChat;
  final int? aiRunId;

  /// The trip to open, with the management sheet to open on it
  /// ('collaborate' for tasks and members, 'budget' for money), if any.
  final ItineraryTrip? trip;
  final String? sheet;

  const NotificationTarget({
    this.showInvitations = false,
    this.openFriends = false,
    this.profileUserId,
    this.openAiChat = false,
    this.aiRunId,
    this.trip,
    this.sheet,
  });
}

/// A push the traveler tapped: what happened and which trip/entity it was about.
class PushOpenRequest {
  final int? notificationId;
  final String eventType;
  final int? tripId;
  final int? actorUserId;
  final String? entityType;
  final int? entityId;

  const PushOpenRequest({
    this.notificationId,
    required this.eventType,
    this.tripId,
    this.actorUserId,
    this.entityType,
    this.entityId,
  });

  /// Reads the data a Lakbay push carries (`notification_id`, `event_type`,
  /// `trip_id`, `actor_user_id`, `entity_type`, `entity_id`, all text).
  static PushOpenRequest? fromPushData(Map<String, dynamic> data) {
    final type = (data['event_type'] ?? '').toString().trim();
    if (type.isEmpty) return null;
    final entityType = (data['entity_type'] ?? '').toString().trim();
    return PushOpenRequest(
      notificationId: int.tryParse('${data['notification_id']}'),
      eventType: type,
      tripId: int.tryParse('${data['trip_id']}'),
      actorUserId: int.tryParse('${data['actor_user_id']}'),
      entityType: entityType.isEmpty ? null : entityType,
      entityId: int.tryParse('${data['entity_id']}'),
    );
  }
}

/// The filter groups of the notification center.
enum NotificationGroup { invitations, friends, ai, tasks, money, trips }

NotificationGroup notificationGroupFor(String eventType) => switch (eventType) {
      'trip_invitation' ||
      'trip_invitation_accepted' ||
      'trip_invitation_declined' ||
      'trip_member_added' =>
        NotificationGroup.invitations,
      'friend_request' || 'friend_request_accepted' => NotificationGroup.friends,
      'ai_itinerary_ready' || 'ai_chat_ready' => NotificationGroup.ai,
      'task_assigned' || 'task_updated' => NotificationGroup.tasks,
      'expense_created' ||
      'expense_updated' ||
      'expense_voided' ||
      'budget_warning' ||
      'budget_exceeded' =>
        NotificationGroup.money,
      _ => NotificationGroup.trips,
    };

String? targetManagementSheetForNotification(String eventType) {
  return switch (eventType) {
    'task_assigned' ||
    'task_updated' ||
    'trip_member_added' ||
    'trip_invitation_accepted' ||
    'trip_invitation_declined' =>
      'collaborate',
    'expense_created' ||
    'expense_updated' ||
    'expense_voided' ||
    'budget_warning' ||
    'budget_exceeded' ||
    'trip_updated' =>
      'budget',
    _ => null,
  };
}

/// Works out where a notification leads, syncing trips once if the trip is not
/// on the phone yet. Returns null when there is nowhere to go.
Future<NotificationTarget?> resolveNotificationTarget(
  TravelRepository repo, {
  required String eventType,
  required int? tripId,
  int? actorUserId,
  String? entityType,
  int? entityId,
}) async {
  if (eventType == 'friend_request' || eventType == 'friend_request_accepted') {
    return NotificationTarget(openFriends: true, profileUserId: actorUserId);
  }
  if (eventType == 'ai_itinerary_ready' || eventType == 'ai_chat_ready') {
    final resolvedRunId = (entityType == null || entityType == 'ai_run')
        ? entityId
        : null;
    return NotificationTarget(openAiChat: true, aiRunId: resolvedRunId);
  }
  if (eventType == 'trip_invitation' && repo.hasPendingInvitation(tripId)) {
    return const NotificationTarget(showInvitations: true);
  }
  if (tripId == null) return null;

  Iterable<ItineraryTrip> matches() =>
      repo.savedTrips.where((t) => t.backendTripId == tripId);
  if (matches().isEmpty && repo.isSignedIn) {
    await repo.syncTripsFromBackend();
  }
  if (matches().isEmpty) return null;
  return NotificationTarget(
    trip: matches().first,
    sheet: targetManagementSheetForNotification(eventType),
  );
}
