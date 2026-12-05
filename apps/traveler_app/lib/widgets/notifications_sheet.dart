import 'package:flutter/material.dart';

import '../models/travel_models.dart';
import '../screens/friends_screen.dart';
import '../screens/trip_detail_screen.dart';
import '../services/notification_routing.dart';
export '../services/notification_routing.dart'
    show targetManagementSheetForNotification;
import '../services/travel_repository.dart';
import '../theme/lakbay_theme.dart';
import 'permissions/permission_prompt_modal.dart';
import 'user_avatar.dart';

/// Shared notification bell for the Chat and Trips headers.
///
/// A plain icon with no circle, border or shadow, in a 48 dp tap area. Unread
/// shows as a small solid dot, or "9+" when there are more than nine.
class NotificationBellButton extends StatelessWidget {
  final TravelRepository repo;
  final Color? iconColor;

  const NotificationBellButton({
    super.key,
    required this.repo,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: repo,
      builder: (context, _) {
        final unread = repo.unreadNotificationCount;
        return SizedBox(
          width: 48,
          height: 48,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              IconButton(
                tooltip: 'Notifications',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () => showNotificationsSheet(context, repo),
                icon: Icon(
                  Icons.notifications_none_rounded,
                  size: 26,
                  color: iconColor ?? LakbayColors.tealDeep,
                ),
              ),
              if (unread > 0)
                Positioned(
                  right: unread > 9 ? 4 : 10,
                  top: unread > 9 ? 6 : 10,
                  child: IgnorePointer(
                    child: Container(
                      key: const ValueKey('unread-badge'),
                      constraints: BoxConstraints(
                        minWidth: unread > 9 ? 18 : 10,
                        minHeight: unread > 9 ? 18 : 10,
                      ),
                      padding: unread > 9
                          ? const EdgeInsets.symmetric(horizontal: 4)
                          : EdgeInsets.zero,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: LakbayColors.primary,
                        shape: unread > 9 ? BoxShape.rectangle : BoxShape.circle,
                        borderRadius:
                            unread > 9 ? BorderRadius.circular(9) : null,
                        border: Border.all(color: Colors.white, width: 1.5),
                      ),
                      child: unread > 9
                          ? const Text(
                              '9+',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                              ),
                            )
                          : null,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Opens the traveler's inbox with inline invite answers and event-type routing.
Future<void> showNotificationsSheet(
  BuildContext context,
  TravelRepository repo,
) async {
  repo.refreshNotifications();
  if (repo.isSignedIn) repo.refreshFriends();
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => ListenableBuilder(
      listenable: repo,
      builder: (_, _) => _NotificationInbox(repo: repo, sheetContext: ctx),
    ),
  );
}

/// The inbox list with Unread and type filters.
class _NotificationInbox extends StatefulWidget {
  final TravelRepository repo;
  final BuildContext sheetContext;

  const _NotificationInbox({required this.repo, required this.sheetContext});

  @override
  State<_NotificationInbox> createState() => _NotificationInboxState();
}

class _NotificationInboxState extends State<_NotificationInbox> {
  bool _unreadOnly = false;
  NotificationGroup? _group;
  bool? _deviceAlertsEnabled;

  @override
  void initState() {
    super.initState();
    _syncDeviceAlertStatus();
  }

  Future<void> _syncDeviceAlertStatus() async {
    final enabled = await widget.repo.checkDeviceNotificationPermission();
    if (!mounted) return;
    setState(() => _deviceAlertsEnabled = enabled);
    if (enabled == false && widget.repo.canPromptNotificationPermission) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final action = await showNotificationPermissionModal(
          context,
          repo: widget.repo,
        );
        if (!mounted) return;
        if (action == PermissionPromptAction.enabled ||
            action == PermissionPromptAction.alreadyGranted) {
          setState(() => _deviceAlertsEnabled = true);
        }
      });
    }
  }

  static const _groupLabels = {
    NotificationGroup.invitations: 'Invitations',
    NotificationGroup.friends: 'Friends',
    NotificationGroup.ai: 'AI Plans',
    NotificationGroup.tasks: 'Tasks',
    NotificationGroup.money: 'Money',
    NotificationGroup.trips: 'Trips',
  };

  @override
  Widget build(BuildContext context) {
    final repo = widget.repo;
    final all = repo.notifications;
    final items = [
      for (final n in all)
        if ((!_unreadOnly || !n.isRead) &&
            (_group == null || notificationGroupFor(n.eventType) == _group))
          n,
    ];
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.65,
      maxChildSize: 0.9,
      builder: (_, scrollCtrl) => ListView(
        controller: scrollCtrl,
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Notifications',
                  style: TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: LakbayColors.tealDeep,
                  ),
                ),
              ),
              if (repo.unreadNotificationCount > 0)
                TextButton(
                  onPressed: repo.markAllNotificationsRead,
                  child: const Text('Mark all read'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              FilterChip(
                key: const ValueKey('notif-filter-unread'),
                label: const Text('Unread'),
                selected: _unreadOnly,
                onSelected: (v) => setState(() => _unreadOnly = v),
              ),
              for (final entry in _groupLabels.entries)
                ChoiceChip(
                  key: ValueKey('notif-filter-${entry.key.name}'),
                  label: Text(entry.value),
                  selected: _group == entry.key,
                  onSelected: (v) =>
                      setState(() => _group = v ? entry.key : null),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (_deviceAlertsEnabled == false) ...[
            Container(
              key: const ValueKey('notifications-permission-banner'),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: LakbayColors.primaryLight.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: LakbayColors.cardBorder),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.notifications_off_outlined,
                    size: 18,
                    color: LakbayColors.tealDeep,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Device alerts are off — turn on notifications for instant updates.',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      final action = await showNotificationPermissionModal(
                        context,
                        repo: repo,
                        force: true,
                      );
                      if (mounted &&
                          (action == PermissionPromptAction.enabled ||
                              action == PermissionPromptAction.alreadyGranted)) {
                        setState(() => _deviceAlertsEnabled = true);
                      }
                    },
                    child: const Text('Turn on'),
                  ),
                ],
              ),
            ),
          ],
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  all.isNotEmpty
                      ? 'Nothing matches this filter.'
                      : repo.isSignedIn
                          ? 'No notifications yet. Group updates and 80% budget alerts appear here.'
                          : 'Sign in to receive group invites, task updates, and 80% budget alerts.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey.shade600),
                ),
              ),
            )
          else
            for (final n in items)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: (n.eventType == 'friend_request' ||
                        n.eventType == 'friend_request_accepted')
                    ? UserAvatar(
                        imageUrl: '',
                        initials: _actorInitials(n.actorFullName ?? n.title),
                        size: 40,
                      )
                    : CircleAvatar(
                        backgroundColor: n.isRead
                            ? Colors.grey.shade200
                            : LakbayColors.primary.withValues(alpha: 0.16),
                        child: Icon(
                          _iconForNotificationEvent(n.eventType),
                          color: n.isRead
                              ? Colors.grey.shade600
                              : LakbayColors.primary,
                          size: 20,
                        ),
                      ),
                title: Text(
                  n.title,
                  style: TextStyle(
                    fontWeight: n.isRead ? FontWeight.w500 : FontWeight.w700,
                  ),
                ),
                subtitle: _NotificationBody(repo: repo, notification: n),
                trailing: n.isRead
                    ? null
                    : const Icon(
                        Icons.circle,
                        size: 9,
                        color: LakbayColors.primary,
                      ),
                onTap: () =>
                    handleNotificationTap(widget.sheetContext, repo, n),
              ),
        ],
      ),
    );
  }
}

String _actorInitials(String name) {
  final parts = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return 'L';
  return parts.take(2).map((p) => p[0].toUpperCase()).join();
}

IconData _iconForNotificationEvent(String eventType) {
  return switch (eventType) {
    'trip_invitation' ||
    'trip_invitation_accepted' ||
    'trip_invitation_declined' ||
    'trip_member_added' =>
      Icons.group_add_outlined,
    'friend_request' => Icons.person_add_outlined,
    'friend_request_accepted' => Icons.people_alt_rounded,
    'ai_itinerary_ready' || 'ai_chat_ready' => Icons.auto_awesome_rounded,
    'task_assigned' || 'task_updated' => Icons.check_circle_outline,
    'expense_created' ||
    'expense_updated' ||
    'expense_voided' ||
    'trip_updated' =>
      Icons.pie_chart_outline_rounded,
    'trip_route_updated' => Icons.route_outlined,
    _ => Icons.notifications_active_outlined,
  };
}

/// Marks [notification] read and navigates according to `eventType`.
Future<void> handleNotificationTap(
  BuildContext sheetContext,
  TravelRepository repo,
  AppNotificationItem notification,
) async {
  repo.markNotificationRead(notification.notificationId);
  final navigator = Navigator.of(sheetContext);
  final target = await resolveNotificationTarget(
    repo,
    eventType: notification.eventType,
    tripId: notification.tripId,
    actorUserId: notification.actorUserId,
    entityType: notification.entityType,
    entityId: notification.entityId,
  );
  if (target == null) return;
  if (target.openAiChat) {
    if (target.aiRunId != null) {
      await repo.hydrateAiRunById(target.aiRunId!);
    }
    repo.setActiveNavIndex(2);
    navigator.pop();
    return;
  }
  if (target.openFriends) {
    navigator.pop();
    navigator.push(
      MaterialPageRoute(
        builder: (_) => FriendsScreen(
          repo: repo,
          initialTab: notification.eventType == 'friend_request' ? 1 : 0,
          initialProfileUserId: target.profileUserId,
        ),
      ),
    );
    return;
  }
  if (target.showInvitations || target.trip == null) {
    repo.setActiveNavIndex(0);
    navigator.pop();
    return;
  }
  navigator.pop();
  navigator.push(
    MaterialPageRoute(
      builder: (_) => TripDetailScreen(
        trip: target.trip!,
        repo: repo,
        initialManagementSheet: target.sheet,
      ),
    ),
  );
}

class _NotificationBody extends StatelessWidget {
  final TravelRepository repo;
  final AppNotificationItem notification;

  const _NotificationBody({
    required this.repo,
    required this.notification,
  });

  Future<void> _answerTripInvite(
    BuildContext context, {
    required bool accept,
  }) async {
    final tripId = notification.tripId;
    if (tripId == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final ok = await repo.answerInvitation(tripId, accept: accept);
    if (!notification.isRead) {
      repo.markNotificationRead(notification.notificationId);
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          !ok
              ? "That didn't go through. Please try again."
              : accept
                  ? 'You joined ${notification.tripTitle ?? 'the trip'}.'
                  : 'Invitation declined.',
        ),
      ),
    );
  }

  Future<void> _answerFriendRequest(
    BuildContext context, {
    required bool accept,
  }) async {
    final fid = notification.resolvedFriendshipId;
    if (fid == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final ok = accept
        ? (await repo.acceptFriendRequest(fid)) != null
        : await repo.declineFriendRequest(fid);
    if (!notification.isRead) {
      repo.markNotificationRead(notification.notificationId);
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          !ok
              ? "That didn't go through. Please try again."
              : accept
                  ? 'You and ${notification.actorFullName ?? 'this traveler'} are now friends.'
                  : 'Friend request removed.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final openTripInvite = notification.eventType == 'trip_invitation' &&
        repo.hasPendingInvitation(notification.tripId);
    final friendFid = notification.resolvedFriendshipId;
    final openFriendRequest = notification.eventType == 'friend_request' &&
        repo.isIncomingFriendRequestPending(friendFid);
    if (!openTripInvite && !openFriendRequest) {
      return Text(notification.message);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(notification.message),
        const SizedBox(height: 6),
        Row(
          children: [
            ElevatedButton(
              key: openFriendRequest
                  ? ValueKey('notif-friend-accept-$friendFid')
                  : null,
              onPressed: () => openFriendRequest
                  ? _answerFriendRequest(context, accept: true)
                  : _answerTripInvite(context, accept: true),
              style: ElevatedButton.styleFrom(
                minimumSize: Size.zero,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
              ),
              child: const Text('Accept'),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              key: openFriendRequest
                  ? ValueKey('notif-friend-decline-$friendFid')
                  : null,
              onPressed: () => openFriendRequest
                  ? _answerFriendRequest(context, accept: false)
                  : _answerTripInvite(context, accept: false),
              style: OutlinedButton.styleFrom(
                minimumSize: Size.zero,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
              ),
              child: const Text('Decline'),
            ),
          ],
        ),
      ],
    );
  }
}
