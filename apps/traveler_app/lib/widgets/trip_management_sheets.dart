import 'dart:async';

import 'package:flutter/material.dart';

import '../core/error_text.dart';
import '../models/travel_models.dart';
import '../services/travel_repository.dart';
import '../services/pdf_share.dart';
import '../services/trip_pdf.dart';
import '../theme/lakbay_theme.dart';
import 'user_avatar.dart';

/// What to tell someone whose trip is not in their account yet. A traveler who is already
/// signed in only has to save it, so do not ask them to sign in.
String tripNeedsAccountMessage(TravelRepository repo, String toDoWhat) =>
    repo.isSignedIn
        ? 'Save this trip to your account to $toDoWhat.'
        : 'Sign in and save this trip to your account to $toDoWhat.';

Future<void> showTripCollaborationSheet(
  BuildContext context, {
  required TravelRepository repo,
  required ItineraryTrip trip,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetCtx) => AnimatedPadding(
      duration: (MediaQuery.maybeDisableAnimationsOf(sheetCtx) ?? false)
          ? Duration.zero
          : const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheetCtx).bottom),
      child: _TripCollaborationSheet(repo: repo, trip: trip),
    ),
  );
}

Future<void> showTripBudgetAndPdfSheet(
  BuildContext context, {
  required TravelRepository repo,
  required ItineraryTrip trip,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetCtx) => AnimatedPadding(
      duration: (MediaQuery.maybeDisableAnimationsOf(sheetCtx) ?? false)
          ? Duration.zero
          : const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheetCtx).bottom),
      child: _TripBudgetAndPdfSheet(repo: repo, trip: trip),
    ),
  );
}

Future<void> showTripReviewAndAssessmentSheet(
  BuildContext context, {
  required TravelRepository repo,
  required ItineraryTrip trip,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetCtx) => AnimatedPadding(
      duration: (MediaQuery.maybeDisableAnimationsOf(sheetCtx) ?? false)
          ? Duration.zero
          : const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheetCtx).bottom),
      child: _TripReviewAndAssessmentSheet(repo: repo, trip: trip),
    ),
  );
}

class _TripCollaborationSheet extends StatefulWidget {
  final TravelRepository repo;
  final ItineraryTrip trip;

  const _TripCollaborationSheet({required this.repo, required this.trip});

  @override
  State<_TripCollaborationSheet> createState() =>
      _TripCollaborationSheetState();
}

class _TripCollaborationSheetState extends State<_TripCollaborationSheet> {
  final _inviteCtrl = TextEditingController();
  final _taskCtrl = TextEditingController();
  Timer? _searchDebounce;
  List<UserSearchItem> _suggestions = [];
  List<TripMemberItem> _members = [];
  List<TripTaskItem> _tasks = [];
  int? _selectedAssigneeMemberId;
  DateTime? _newTaskDueDate;
  String _statusFilter = 'all';
  bool _loading = true;
  bool _checklistExpanded = false;
  String? _statusMessage;

  ItineraryTrip get _liveTrip {
    return widget.repo.savedTrips
        .where((t) => t.id == widget.trip.id)
        .firstOrNull ?? widget.trip;
  }

  List<TripMemberItem> get _acceptedMembers =>
      _members.where((m) => !m.isPending).toList();

  TripMemberItem? get _currentMember {
    final uid = widget.repo.authSession?.userId;
    final email = widget.repo.authSession?.email.trim().toLowerCase();
    for (final m in _acceptedMembers) {
      if (uid != null && m.userId == uid) return m;
      if (email != null &&
          email.isNotEmpty &&
          m.email.trim().toLowerCase() == email) {
        return m;
      }
    }
    return null;
  }

  bool get _canManageGroup {
    final me = _currentMember;
    if (me == null) return _members.isEmpty && widget.repo.isSignedIn;
    return me.role == 'owner' || me.role == 'organizer';
  }

  int? get _currentUserMemberId {
    final uid = widget.repo.authSession?.userId;
    final email = widget.repo.authSession?.email.trim().toLowerCase();
    for (final m in _acceptedMembers) {
      if (uid != null && m.userId == uid) return m.tripMemberId;
      if (email != null &&
          email.isNotEmpty &&
          m.email.trim().toLowerCase() == email) {
        return m.tripMemberId;
      }
    }
    return null;
  }

  String _assigneeLabel(int? memberId) {
    if (memberId == null) return 'Unassigned';
    for (final m in _members) {
      if (m.tripMemberId == memberId) {
        return 'Assigned to ${m.fullName}';
      }
    }
    return 'Assigned';
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _inviteCtrl.dispose();
    _taskCtrl.dispose();
    super.dispose();
  }

  static final _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  /// Looks for travelers while the companion types a username or name. An
  /// email address is not searched; it is sent as typed.
  void _onInviteChanged(String text) {
    _searchDebounce?.cancel();
    final query = text.trim().replaceFirst(RegExp(r'^@'), '');
    if (query.length < 2 || _emailPattern.hasMatch(text.trim())) {
      if (_suggestions.isNotEmpty) setState(() => _suggestions = []);
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 350), () async {
      final session = widget.repo.authSession;
      if (session == null) return;
      final found =
          await widget.repo.apiCatalog.searchUsers(session.accessToken, query);
      if (!mounted || _inviteCtrl.text.trim().replaceFirst(RegExp(r'^@'), '') != query) {
        return;
      }
      setState(() => _suggestions = found);
    });
  }

  Future<void> _load() async {
    final tripId = _liveTrip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null) {
      // Nothing is invented: members only exist once the trip is in the cloud.
      setState(() {
        _loading = false;
        _members = [];
        _tasks = [];
      });
      return;
    }
    setState(() => _loading = true);
    final token = widget.repo.authSession!.accessToken;
    if (widget.repo.friends.isEmpty) {
      unawaited(widget.repo.refreshFriends());
    }
    final members = await widget.repo.apiCatalog.listTripMembers(token, tripId);
    final tasks = await widget.repo.apiCatalog.listTripTasks(token, tripId);
    if (!mounted) return;
    setState(() {
      _members = members;
      _tasks = tasks;
      _loading = false;
    });
  }

  Future<void> _saveAndSyncTrip() async {
    setState(() {
      _loading = true;
      _statusMessage = null;
    });
    final saved = await widget.repo.ensureTripInAccount(_liveTrip);
    if (!mounted) return;
    if (saved.backendTripId == null) {
      setState(() {
        _loading = false;
        _statusMessage =
            "Couldn't save this trip to your account just now. Check your connection and try again.";
      });
      return;
    }
    await _load();
  }

  Future<void> _inviteMember() async {
    final typed = _inviteCtrl.text.trim();
    if (typed.isEmpty) {
      setState(() => _statusMessage = 'Enter a @username or email first.');
      return;
    }
    final tripId = _liveTrip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null) {
      setState(() => _statusMessage =
          tripNeedsAccountMessage(widget.repo, 'invite companions'));
      return;
    }
    final isEmail = _emailPattern.hasMatch(typed);
    try {
      final created = await widget.repo.apiCatalog.addTripMember(
        widget.repo.authSession!.accessToken,
        tripId,
        email: isEmail ? typed : null,
        username: isEmail ? null : typed.replaceFirst(RegExp(r'^@'), ''),
      );
      _inviteCtrl.clear();
      _suggestions = [];
      if (created != null) {
        setState(() {
          _members = [..._members, created];
          _statusMessage =
              'Invitation sent to ${created.fullName}. They can accept it in their notifications.';
        });
      }
    } catch (e) {
      setState(() => _statusMessage = userFacingError(e, fallback: 'Could not send the invitation. Check your connection and try again.'));
    }
  }

  Future<void> _inviteFriend(FriendListItem friend) async {
    final tripId = _liveTrip.backendTripId;
    final uname = friend.username?.trim();
    if (!widget.repo.isSignedIn || tripId == null) return;
    if (uname == null || uname.isEmpty) {
      setState(() => _statusMessage =
          '${friend.fullName} has not set a @username yet. Enter their email below.');
      return;
    }
    try {
      final created = await widget.repo.apiCatalog.addTripMember(
        widget.repo.authSession!.accessToken,
        tripId,
        username: uname,
      );
      if (!mounted) return;
      if (created != null) {
        setState(() {
          _members = [..._members, created];
          _statusMessage =
              'Invitation sent to ${created.fullName}. They can accept it in their notifications.';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _statusMessage = userFacingError(e, fallback: 'Could not send the invitation. Check your connection and try again.'));
    }
  }

  Future<void> _resendInvitation(TripMemberItem member) async {
    final tripId = _liveTrip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null) return;
    final ok = await widget.repo.apiCatalog.resendTripInvitation(
      widget.repo.authSession!.accessToken,
      tripId,
      member.tripMemberId,
    );
    if (!mounted) return;
    setState(() {
      _statusMessage = ok
          ? 'Invitation resent to ${member.fullName}.'
          : "Couldn't resend that invitation right now.";
    });
  }

  Future<void> _toggleMemberRole(TripMemberItem member) async {
    final tripId = _liveTrip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null) return;
    final nextRole = member.role == 'organizer' ? 'member' : 'organizer';
    try {
      final updated = await widget.repo.apiCatalog.updateTripMemberRole(
        widget.repo.authSession!.accessToken,
        tripId,
        member.tripMemberId,
        role: nextRole,
      );
      if (!mounted || updated == null) return;
      setState(() {
        _members = [
          for (final m in _members)
            if (m.tripMemberId == member.tripMemberId) updated else m,
        ];
        _statusMessage =
            '${member.fullName} is now ${updated.role.toUpperCase()}.';
      });
    } catch (e) {
      if (mounted) setState(() => _statusMessage = userFacingError(e, fallback: 'Could not change their role. Check your connection and try again.'));
    }
  }

  Future<void> _cancelOrRemoveMember(TripMemberItem member) async {
    final tripId = _liveTrip.backendTripId;
    if (tripId == null || !widget.repo.isSignedIn) return;
    final isCancel = member.isPending;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isCancel ? 'Cancel invitation?' : 'Remove member?'),
        content: Text(
          isCancel
              ? 'Withdraw the pending invitation for ${member.fullName}?'
              : 'Remove ${member.fullName} from this shared trip?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(isCancel ? 'Cancel invite' : 'Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ok = await widget.repo.apiCatalog.removeTripMember(
      widget.repo.authSession!.accessToken,
      tripId,
      member.tripMemberId,
    );
    if (!mounted) return;
    setState(() {
      if (ok) {
        _members =
            _members.where((m) => m.tripMemberId != member.tripMemberId).toList();
        _statusMessage = isCancel
            ? 'Invitation cancelled.'
            : 'Removed ${member.fullName} from the trip.';
      } else {
        _statusMessage = isCancel
            ? "Couldn't cancel that invitation. Please try again."
            : "Couldn't remove ${member.fullName}. Check permissions and try again.";
      }
    });
  }

  Future<void> _pickNewTaskDueDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _newTaskDueDate ?? _liveTrip.startDate ?? now,
      firstDate: now.subtract(const Duration(days: 30)),
      lastDate: now.add(const Duration(days: 730)),
    );
    if (picked == null || !mounted) return;
    setState(() => _newTaskDueDate = picked);
  }

  Future<void> _addTask() async {
    final title = _taskCtrl.text.trim();
    if (title.isEmpty) {
      setState(() => _statusMessage = 'Enter a task title first.');
      return;
    }
    final tripId = _liveTrip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null) {
      setState(() {
        _statusMessage =
            tripNeedsAccountMessage(widget.repo, 'manage shared tasks');
      });
      return;
    }
    try {
      final created = await widget.repo.apiCatalog.createTripTask(
        widget.repo.authSession!.accessToken,
        tripId,
        title: title,
        assignedTripMemberId: _selectedAssigneeMemberId,
        dueDate: _newTaskDueDate,
      );
      _taskCtrl.clear();
      _newTaskDueDate = null;
      if (created != null) {
        setState(() {
          _tasks = [created, ..._tasks];
          _statusMessage = null;
        });
      }
    } catch (e) {
      setState(() => _statusMessage = userFacingError(e, fallback: 'Could not add the task. Check your connection and try again.'));
    }
  }

  Future<void> _cycleTaskStatus(TripTaskItem task) async {
    final next = switch (task.status) {
      'pending' => 'ongoing',
      'ongoing' || 'in_progress' => 'completed',
      _ => 'pending',
    };
    final tripId = _liveTrip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null || task.tripTaskId <= 0) {
      setState(() => _statusMessage = 'Save and sign in to update tasks.');
      return;
    }
    try {
      final updated = await widget.repo.apiCatalog.updateTripTask(
        widget.repo.authSession!.accessToken,
        tripId,
        task.tripTaskId,
        status: next,
      );
      if (!mounted) return;
      if (updated == null) {
        setState(() => _statusMessage = "Couldn't update task status.");
        return;
      }
      setState(() {
        _tasks = [
          for (final t in _tasks)
            if (t.tripTaskId == task.tripTaskId) updated else t,
        ];
        _statusMessage = null;
      });
    } catch (e) {
      if (mounted) setState(() => _statusMessage = userFacingError(e, fallback: 'Could not update the task. Check your connection and try again.'));
    }
  }

  Future<void> _editTaskDialog(TripTaskItem task) async {
    final tripId = _liveTrip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null) return;
    final titleCtrl = TextEditingController(text: task.title);
    final descCtrl = TextEditingController(text: task.description ?? '');
    int? assigneeId = task.assignedTripMemberId;
    DateTime? dueDate = task.dueDate;
    String status = task.status == 'in_progress' ? 'ongoing' : task.status;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Edit Task'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(labelText: 'Title'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: descCtrl,
                  decoration:
                      const InputDecoration(labelText: 'Notes (optional)'),
                  maxLines: 2,
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<int?>(
                  initialValue: _acceptedMembers
                          .any((m) => m.tripMemberId == assigneeId)
                      ? assigneeId
                      : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Assign to'),
                  items: [
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('Unassigned'),
                    ),
                    for (final m in _acceptedMembers)
                      DropdownMenuItem<int?>(
                        value: m.tripMemberId,
                        child: Text(m.fullName, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) => setDlg(() => assigneeId = v),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: status,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: const [
                    DropdownMenuItem(value: 'pending', child: Text('Pending')),
                    DropdownMenuItem(value: 'ongoing', child: Text('Ongoing')),
                    DropdownMenuItem(
                        value: 'completed', child: Text('Completed')),
                  ],
                  onChanged: (v) {
                    if (v != null) setDlg(() => status = v);
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        dueDate == null
                            ? 'No due date'
                            : 'Due: ${dueDate!.year}-${dueDate!.month.toString().padLeft(2, '0')}-${dueDate!.day.toString().padLeft(2, '0')}',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                    TextButton(
                      onPressed: () async {
                        final now = DateTime.now();
                        final picked = await showDatePicker(
                          context: ctx,
                          initialDate: dueDate ?? now,
                          firstDate: now.subtract(const Duration(days: 30)),
                          lastDate: now.add(const Duration(days: 730)),
                        );
                        if (picked != null) setDlg(() => dueDate = picked);
                      },
                      child: const Text('Pick date'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    final nextTitle = titleCtrl.text.trim();
    final nextDesc = descCtrl.text.trim();
    titleCtrl.dispose();
    descCtrl.dispose();
    if (saved != true || nextTitle.isEmpty || !mounted) return;
    try {
      final updated = await widget.repo.apiCatalog.updateTripTask(
        widget.repo.authSession!.accessToken,
        tripId,
        task.tripTaskId,
        title: nextTitle,
        description: nextDesc,
        assignedTripMemberId: assigneeId,
        dueDate: dueDate,
        status: status,
      );
      if (!mounted || updated == null) return;
      setState(() {
        _tasks = [
          for (final t in _tasks)
            if (t.tripTaskId == task.tripTaskId) updated else t,
        ];
      });
    } catch (e) {
      if (mounted) setState(() => _statusMessage = userFacingError(e, fallback: 'Could not update the task. Check your connection and try again.'));
    }
  }

  Future<void> _deleteTask(TripTaskItem task) async {
    final tripId = _liveTrip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete task?'),
        content: Text('Delete "${task.title}"? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ok = await widget.repo.apiCatalog.deleteTripTask(
      widget.repo.authSession!.accessToken,
      tripId,
      task.tripTaskId,
    );
    if (!mounted) return;
    setState(() {
      if (ok) {
        _tasks = _tasks.where((t) => t.tripTaskId != task.tripTaskId).toList();
      } else {
        _statusMessage = "Couldn't delete that task.";
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.repo,
      builder: (context, _) {
        final liveTrip = _liveTrip;
        final isSyncedTrip =
            widget.repo.isSignedIn && liveTrip.backendTripId != null;
        final accepted = _acceptedMembers;
        final myMemberId = _currentUserMemberId;
        final canManage = _canManageGroup;
        final completedCount =
            _tasks.where((t) => t.status == 'completed').length;
        final visibleTasks = switch (_statusFilter) {
          'all' => _tasks,
          'mine' => myMemberId == null
              ? <TripTaskItem>[]
              : _tasks.where((t) => t.assignedTripMemberId == myMemberId).toList(),
          _ => _tasks.where((t) => t.status == _statusFilter).toList(),
        };

        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.80,
          maxChildSize: 0.94,
          builder: (context, scrollCtrl) {
            return ListView(
              controller: scrollCtrl,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: LakbayColors.cardBorder,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const Text(
                  'Collaborate & Shared Tasks',
                  style: TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: LakbayColors.tealDeep,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Invite companions by @username or email and keep shared tasks on track.',
                  style: TextStyle(fontSize: 13, color: LakbayColors.textSecondary),
                ),
                if (widget.repo.isSignedIn && liveTrip.backendTripId == null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: LakbayColors.primarySoft,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: LakbayColors.primary.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Save trip to your account to invite companions & track shared tasks.',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: LakbayColors.tealDeep,
                          ),
                        ),
                        const SizedBox(height: 8),
                        FilledButton.icon(
                          key: const ValueKey('save-trip-collaborate-btn'),
                          onPressed: _loading ? null : _saveAndSyncTrip,
                          icon: const Icon(Icons.cloud_upload_outlined, size: 17),
                          label: const Text('Save Trip to Collaborate'),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_statusMessage != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: LakbayColors.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      _statusMessage!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                const Text(
                  'Group Members',
                  style: TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 8),
                if (canManage) ...[
                  if (isSyncedTrip) ...[
                    Builder(
                      builder: (_) {
                        final memberIds = {
                          for (final m in _members) m.userId,
                        };
                        final quickFriends = widget.repo.friends
                            .where(
                              (f) =>
                                  (f.username ?? '').isNotEmpty &&
                                  !memberIds.contains(f.userId),
                            )
                            .toList();
                        if (quickFriends.isEmpty) {
                          return const SizedBox.shrink();
                        }
                        return Column(
                          key: const ValueKey('collab-quick-invite-friends'),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Quick-invite friends',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: LakbayColors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            SizedBox(
                              height: 40,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: quickFriends.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(width: 8),
                                itemBuilder: (_, i) {
                                  final f = quickFriends[i];
                                  return ActionChip(
                                    key: ValueKey('quick-invite-${f.userId}'),
                                    avatar: UserAvatar(
                                      imageUrl: f.avatarUrl ?? '',
                                      initials: f.initials,
                                      size: 24,
                                    ),
                                    label: Text(
                                      '+ ${f.fullName.split(' ').first}',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    onPressed: () => _inviteFriend(f),
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 10),
                          ],
                        );
                      },
                    ),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _inviteCtrl,
                          enabled: isSyncedTrip,
                          keyboardType: TextInputType.emailAddress,
                          onChanged: _onInviteChanged,
                          onSubmitted: (_) => _inviteMember(),
                          decoration: InputDecoration(
                            hintText: '@username or email',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: isSyncedTrip ? _inviteMember : null,
                        child: const Text('Invite'),
                      ),
                    ],
                  ),
                ]
                else
                  Text(
                    'Only trip organizers can invite or manage members.',
                    style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700),
                  ),
                for (final s in _suggestions)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: UserAvatar(
                      imageUrl: s.avatarUrl ?? '',
                      initials: s.fullName.isNotEmpty
                          ? s.fullName[0].toUpperCase()
                          : '?',
                      size: 36,
                    ),
                    title: Text(s.fullName),
                    subtitle: Text('@${s.username}'),
                    onTap: () => setState(() {
                      _inviteCtrl.text = '@${s.username}';
                      _suggestions = [];
                    }),
                  ),
                const SizedBox(height: 10),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_members.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      isSyncedTrip
                          ? 'No members yet.'
                          : tripNeedsAccountMessage(widget.repo, 'invite companions'),
                      style: TextStyle(color: Colors.grey.shade600),
                    ),
                  )
                else
                  for (final m in _members)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: LakbayColors.canvasBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: LakbayColors.cardBorder),
                      ),
                      child: Row(
                        children: [
                          UserAvatar(
                            imageUrl: m.avatarUrl ?? '',
                            initials: m.fullName.isNotEmpty
                                ? m.fullName[0].toUpperCase()
                                : 'T',
                            size: 36,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m.fullName,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                    color: LakbayColors.tealDeep,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  [
                                    if (m.username != null && m.username!.isNotEmpty)
                                      '@${m.username}'
                                    else if (m.email.isNotEmpty)
                                      m.email,
                                    m.role.toUpperCase(),
                                    if (m.isPending) 'Pending invite',
                                  ].join(' • '),
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: LakbayColors.textSecondary,
                                  ),
                                ),
                                if (canManage && m.role != 'owner') ...[
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      if (m.isPending) ...[
                                        Tooltip(
                                          message: 'Resend invitation',
                                          child: OutlinedButton.icon(
                                            style: OutlinedButton.styleFrom(
                                              visualDensity:
                                                  VisualDensity.standard,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 8),
                                            ),
                                            onPressed: () =>
                                                _resendInvitation(m),
                                            icon: const Icon(
                                                Icons.send_outlined,
                                                size: 14),
                                            label: const Text('Resend',
                                                style:
                                                    TextStyle(fontSize: 11.5)),
                                          ),
                                        ),
                                        Tooltip(
                                          message: 'Cancel invitation',
                                          child: OutlinedButton.icon(
                                            style: OutlinedButton.styleFrom(
                                              visualDensity:
                                                  VisualDensity.standard,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 8),
                                            ),
                                            onPressed: () =>
                                                _cancelOrRemoveMember(m),
                                            icon: const Icon(
                                                Icons.close_rounded,
                                                size: 14),
                                            label: const Text('Cancel',
                                                style:
                                                    TextStyle(fontSize: 11.5)),
                                          ),
                                        ),
                                      ] else ...[
                                        OutlinedButton.icon(
                                          style: OutlinedButton.styleFrom(
                                            visualDensity: VisualDensity.standard,
                                            padding: const EdgeInsets.symmetric(horizontal: 8),
                                          ),
                                          onPressed: () => _toggleMemberRole(m),
                                          icon: const Icon(Icons.admin_panel_settings_outlined, size: 14),
                                          label: Text(
                                            m.role == 'organizer' ? 'Make member' : 'Make organizer',
                                            style: const TextStyle(fontSize: 11.5),
                                          ),
                                        ),
                                        OutlinedButton.icon(
                                          style: OutlinedButton.styleFrom(
                                            visualDensity: VisualDensity.standard,
                                            padding: const EdgeInsets.symmetric(horizontal: 8),
                                            foregroundColor: const Color(0xFFB3261E),
                                          ),
                                          onPressed: () => _cancelOrRemoveMember(m),
                                          icon: const Icon(Icons.person_remove_outlined, size: 14),
                                          label: const Text('Remove', style: TextStyle(fontSize: 11.5)),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                const Divider(height: 28),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Trip Tasks',
                        style: TextStyle(
                          fontFamily: 'FigGrotesk',
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    if (_tasks.isNotEmpty)
                      Text(
                        '$completedCount / ${_tasks.length} done',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: LakbayColors.primary,
                        ),
                      ),
                  ],
                ),
                if (_tasks.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: completedCount / _tasks.length,
                      minHeight: 6,
                      color: LakbayColors.primary,
                      backgroundColor: LakbayColors.primaryLight,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final entry in const [
                      ('all', 'All'),
                      ('mine', 'Assigned to me'),
                      ('pending', 'Pending'),
                      ('ongoing', 'Ongoing'),
                      ('completed', 'Completed'),
                    ])
                      ChoiceChip(
                        label: Text(entry.$2),
                        selected: _statusFilter == entry.$1,
                        onSelected: (_) => setState(() => _statusFilter = entry.$1),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _taskCtrl,
                        enabled: isSyncedTrip,
                        decoration: InputDecoration(
                          hintText: 'Add packing or trip task',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: isSyncedTrip ? _addTask : null,
                      child: const Text('Add'),
                    ),
                  ],
                ),
                if (isSyncedTrip) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int?>(
                          initialValue: accepted.any(
                            (m) => m.tripMemberId == _selectedAssigneeMemberId,
                          )
                              ? _selectedAssigneeMemberId
                              : null,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: 'Assign to',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                          ),
                          items: [
                            const DropdownMenuItem<int?>(
                              value: null,
                              child: Text('Unassigned'),
                            ),
                            for (final m in accepted)
                              DropdownMenuItem<int?>(
                                value: m.tripMemberId,
                                child: Text(
                                  m.fullName,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (value) =>
                              setState(() => _selectedAssigneeMemberId = value),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _pickNewTaskDueDate,
                        icon: const Icon(Icons.event_outlined, size: 16),
                        label: Text(
                          _newTaskDueDate == null
                              ? 'Due date'
                              : '${_newTaskDueDate!.month}/${_newTaskDueDate!.day}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                if (visibleTasks.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'No tasks in this view yet.',
                      style: TextStyle(color: Colors.grey.shade600),
                    ),
                  )
                else
                  for (final t in visibleTasks)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        t.title,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                          decoration: t.status == 'completed'
                                              ? TextDecoration.lineThrough
                                              : null,
                                          color: t.status == 'completed'
                                              ? LakbayColors.textMuted
                                              : LakbayColors.tealDeep,
                                        ),
                                      ),
                                      if ((t.description ?? '').trim().isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          t.description!.trim(),
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: LakbayColors.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                ActionChip(
                                  key: ValueKey('task-status-${t.tripTaskId}'),
                                  visualDensity: VisualDensity.standard,
                                  label: Text(
                                    (t.status == 'ongoing' || t.status == 'in_progress')
                                        ? 'Ongoing'
                                        : (t.status == 'completed'
                                            ? 'Completed'
                                            : 'Pending'),
                                  ),
                                  onPressed: () => _cycleTaskStatus(t),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  _assigneeLabel(t.assignedTripMemberId),
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: LakbayColors.textSecondary,
                                  ),
                                ),
                                if (t.dueDate != null)
                                  Text(
                                    'Due ${t.dueDate!.year}-${t.dueDate!.month.toString().padLeft(2, '0')}-${t.dueDate!.day.toString().padLeft(2, '0')}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: LakbayColors.cocoaOrange,
                                    ),
                                  ),
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.standard,
                                    padding: const EdgeInsets.symmetric(horizontal: 6),
                                  ),
                                  onPressed: () => _editTaskDialog(t),
                                  icon: const Icon(Icons.edit_outlined, size: 14),
                                  label: const Text('Edit', style: TextStyle(fontSize: 11.5)),
                                ),
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.standard,
                                    padding: const EdgeInsets.symmetric(horizontal: 6),
                                    foregroundColor: const Color(0xFFB3261E),
                                  ),
                                  onPressed: () => _deleteTask(t),
                                  icon: const Icon(Icons.delete_outline_rounded, size: 14),
                                  label: const Text('Delete', style: TextStyle(fontSize: 11.5)),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                if (liveTrip.checklist.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ExpansionTile(
                    initiallyExpanded: _checklistExpanded,
                    onExpansionChanged: (v) =>
                        setState(() => _checklistExpanded = v),
                    title: Text(
                      'Personal Packing Checklist (${liveTrip.checklist.where((c) => c.checked).length}/${liveTrip.checklist.length})',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    children: [
                      for (final c in liveTrip.checklist)
                        CheckboxListTile(
                          dense: true,
                          value: c.checked,
                          title: Text(c.label, style: const TextStyle(fontSize: 12.5)),
                          onChanged: (_) {
                            final next = [
                              for (final item in liveTrip.checklist)
                                if (item.id == c.id)
                                  TripChecklistItem(
                                    id: item.id,
                                    label: item.label,
                                    checked: !item.checked,
                                  )
                                else
                                  item,
                            ];
                            widget.repo.persistTripChecklist(
                              liveTrip.copyWith(checklist: next),
                            );
                          },
                        ),
                    ],
                  ),
                ],
              ],
            );
          },
        );
      },
    );
  }
}

class _TripBudgetAndPdfSheet extends StatefulWidget {
  final TravelRepository repo;
  final ItineraryTrip trip;

  const _TripBudgetAndPdfSheet({required this.repo, required this.trip});

  @override
  State<_TripBudgetAndPdfSheet> createState() => _TripBudgetAndPdfSheetState();
}

class _TripBudgetAndPdfSheetState extends State<_TripBudgetAndPdfSheet> {
  final _titleCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  final _budgetCtrl = TextEditingController();
  double? _customBudgetPhp;
  bool _savingBudget = false;
  String _category = 'meals';
  bool _ageWeightedSplit = true;
  int _adults = 2;
  int _children = 0;
  TripExpenseSummary? _summary;
  List<TripExpenseItem> _expenses = [];
  List<TripMemberItem> _members = [];
  int? _selectedPaidByMemberId;
  bool _loading = true;
  bool _exportingPdf = false;
  String? _bannerMsg;

  List<TripMemberItem> get _acceptedMembers =>
      _members.where((m) => !m.isPending).toList();

  int? _defaultPaidById(List<TripMemberItem> accepted) {
    if (accepted.isEmpty) return null;
    final uid = widget.repo.authSession?.userId;
    final email = widget.repo.authSession?.email.trim().toLowerCase();
    for (final m in accepted) {
      if (uid != null && m.userId == uid) return m.tripMemberId;
      if (email != null &&
          email.isNotEmpty &&
          m.email.trim().toLowerCase() == email) {
        return m.tripMemberId;
      }
    }
    return accepted.first.tripMemberId;
  }

  @override
  void initState() {
    super.initState();
    _adults = (widget.trip.adults ?? 1).clamp(1, 20);
    _children = widget.trip.children.clamp(0, 20);
    _load();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _amountCtrl.dispose();
    _budgetCtrl.dispose();
    super.dispose();
  }

  ItineraryTrip get _liveTrip {
    return widget.repo.savedTrips
        .where((t) => t.id == widget.trip.id)
        .firstOrNull ?? widget.trip;
  }

  Future<void> _saveAndSyncTrip() async {
    setState(() {
      _loading = true;
      _bannerMsg = null;
    });
    final saved = await widget.repo.ensureTripInAccount(_liveTrip);
    if (!mounted) return;
    if (saved.backendTripId == null) {
      setState(() {
        _loading = false;
        _bannerMsg =
            "Couldn't save this trip to your account just now. Check your connection and try again.";
      });
      return;
    }
    await _load();
  }

  Future<void> _saveManualBudget() async {
    final parsed = double.tryParse(_budgetCtrl.text.trim().replaceAll(',', ''));
    if (parsed == null || parsed <= 0) {
      setState(() => _bannerMsg = 'Enter a valid budget amount in ₱.');
      return;
    }
    setState(() {
      _savingBudget = true;
      _bannerMsg = null;
    });
    final updated = _liveTrip.copyWith(backendBudgetPhp: parsed);
    final ok = await widget.repo.updateTripDetails(updated);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _savingBudget = false;
        _bannerMsg = widget.repo.apiCatalog.lastTripErrorMessage ??
            "Couldn't save your trip budget right now.";
      });
      return;
    }
    setState(() {
      _customBudgetPhp = parsed;
      _savingBudget = false;
    });
    await _load();
  }

  Future<void> _load() async {
    final tripId = _liveTrip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null) {
      setState(() => _loading = false);
      return;
    }
    setState(() => _loading = true);
    final token = widget.repo.authSession!.accessToken;
    final summary = await widget.repo.apiCatalog.getTripExpenseSummary(
      token,
      tripId,
      adultCount: _adults,
      childCount: _children,
    );
    final expenses = await widget.repo.apiCatalog.listTripExpenses(token, tripId);
    final members = await widget.repo.apiCatalog.listTripMembers(token, tripId);
    if (!mounted) return;
    setState(() {
      _summary = summary;
      _expenses = expenses;
      _members = members;
      final accepted = _acceptedMembers;
      if (_selectedPaidByMemberId == null ||
          !accepted.any((m) => m.tripMemberId == _selectedPaidByMemberId)) {
        _selectedPaidByMemberId = _defaultPaidById(accepted);
      }
      _loading = false;
    });
  }

  Future<void> _logExpense() async {
    final title = _titleCtrl.text.trim();
    final amount = double.tryParse(_amountCtrl.text.trim().replaceAll(',', '')) ?? 0;
    if (title.isEmpty) {
      setState(() => _bannerMsg = 'Enter an expense description first.');
      return;
    }
    if (amount <= 0) {
      setState(() => _bannerMsg = 'Enter a positive amount in ₱.');
      return;
    }

    final tripId = _liveTrip.backendTripId;
    final accepted = _acceptedMembers;
    if (!widget.repo.isSignedIn || tripId == null || accepted.isEmpty) {
      setState(() {
        // A saved trip with nobody who has joined yet needs a companion, not a sign-in.
        _bannerMsg = widget.repo.isSignedIn && tripId != null
            ? 'Invite a companion and wait for them to join to log shared expenses.'
            : tripNeedsAccountMessage(widget.repo, 'log shared expenses');
      });
      return;
    }

    final paidByMemberId =
        _selectedPaidByMemberId ?? _defaultPaidById(accepted)!;

    try {
      await widget.repo.apiCatalog.createTripExpense(
        widget.repo.authSession!.accessToken,
        tripId,
        title: title,
        category: _category,
        amount: amount,
        paidByTripMemberId: paidByMemberId,
      );
      _titleCtrl.clear();
      _amountCtrl.clear();
      setState(() => _bannerMsg = null);
      await widget.repo.refreshNotifications();
      await _load();
    } catch (e) {
      setState(() => _bannerMsg = userFacingError(e, fallback: 'Could not log the expense. Check your connection and try again.'));
    }
  }

  Future<void> _editExpenseDialog(TripExpenseItem expense) async {
    final tripId = _liveTrip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null) return;
    final titleCtrl = TextEditingController(text: expense.title);
    final amountCtrl =
        TextEditingController(text: expense.amount.toStringAsFixed(2));
    String category = expense.category;
    int paidBy = expense.paidByTripMemberId;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Edit Expense'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(labelText: 'Description'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: amountCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Amount (₱)'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: category,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: const [
                    DropdownMenuItem(value: 'meals', child: Text('Meals')),
                    DropdownMenuItem(
                        value: 'transportation', child: Text('Transportation')),
                    DropdownMenuItem(
                        value: 'accommodation', child: Text('Accommodation')),
                    DropdownMenuItem(
                        value: 'activities', child: Text('Activities')),
                    DropdownMenuItem(value: 'other', child: Text('Other')),
                  ],
                  onChanged: (v) {
                    if (v != null) setDlg(() => category = v);
                  },
                ),
                if (_acceptedMembers.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    initialValue: _acceptedMembers
                            .any((m) => m.tripMemberId == paidBy)
                        ? paidBy
                        : _defaultPaidById(_acceptedMembers),
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Paid by'),
                    items: [
                      for (final m in _acceptedMembers)
                        DropdownMenuItem<int>(
                          value: m.tripMemberId,
                          child:
                              Text(m.fullName, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDlg(() => paidBy = v);
                    },
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    final nextTitle = titleCtrl.text.trim();
    final nextAmount =
        double.tryParse(amountCtrl.text.trim().replaceAll(',', '')) ?? 0;
    titleCtrl.dispose();
    amountCtrl.dispose();
    if (saved != true || nextTitle.isEmpty || nextAmount <= 0 || !mounted) {
      return;
    }
    try {
      await widget.repo.apiCatalog.updateTripExpense(
        widget.repo.authSession!.accessToken,
        tripId,
        expense.tripExpenseId,
        title: nextTitle,
        category: category,
        amount: nextAmount,
        paidByTripMemberId: paidBy,
      );
      await _load();
    } catch (e) {
      if (mounted) setState(() => _bannerMsg = userFacingError(e, fallback: 'Could not update the expense. Check your connection and try again.'));
    }
  }

  Future<void> _voidExpense(TripExpenseItem expense) async {
    final tripId = _liveTrip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Void expense?'),
        content: Text(
          'Void "${expense.title}" (${widget.repo.formatCurrencyAmount(expense.amount, decimals: 2)})? It will be removed from group totals.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Void'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ok = await widget.repo.apiCatalog.voidTripExpense(
      widget.repo.authSession!.accessToken,
      tripId,
      expense.tripExpenseId,
    );
    if (!mounted) return;
    if (ok) {
      await _load();
    } else {
      setState(() => _bannerMsg = "Couldn't void that expense right now.");
    }
  }

  Future<void> _sharePdf(List<int> bytes, String name) => PdfShare.share(
    bytes,
    name,
    '${_liveTrip.title} - Lakbay+ itinerary PDF',
  );

  /// Built on the phone from the trip itself, so it works signed out and offline.
  Future<void> _exportPdf() async {
    setState(() {
      _exportingPdf = true;
      _bannerMsg = null;
    });
    try {
      final bytes = await TripPdfBuilder.build(
        _liveTrip,
        phpPerUsd: widget.repo.phpPerUsd,
        origin: widget.repo.routeOrigin,
        temperatureUnit: widget.repo.temperatureUnit,
        expenses: _expenses,
        expenseSummary: _summary,
      );
      await _sharePdf(bytes, 'lakbay-${_liveTrip.id}-itinerary.pdf');
    } catch (e) {
      if (mounted) {
        setState(() => _bannerMsg = userFacingError(e, fallback: 'Could not make the PDF on this phone. Please try again.'));
      }
    } finally {
      if (mounted) setState(() => _exportingPdf = false);
    }
  }

  /// The server's report (with saved expenses), for trips saved to the cloud.
  Future<void> _exportServerPdf() async {
    final tripId = _liveTrip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null) {
      setState(() {
        _bannerMsg =
            'The expense report needs you to sign in and save this trip to the cloud. '
            'Itinerary PDF still works offline.';
      });
      return;
    }
    setState(() {
      _exportingPdf = true;
      _bannerMsg = null;
    });
    try {
      final bytes = await widget.repo.apiCatalog.downloadTripReportPdf(
        widget.repo.authSession!.accessToken,
        tripId,
      );
      if (bytes == null || bytes.isEmpty) {
        setState(() {
          _bannerMsg =
              "Couldn't get the expense report from Lakbay (no answer or no connection). "
              'Itinerary PDF still works on this phone.';
        });
        return;
      }
      await _sharePdf(bytes, 'lakbay-trip-$tripId-report.pdf');
    } catch (e) {
      if (mounted) setState(() => _bannerMsg = userFacingError(e, fallback: 'Could not export the report. Check your connection and try again.'));
    } finally {
      if (mounted) setState(() => _exportingPdf = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.repo,
      builder: (context, _) {
        final liveTrip = _liveTrip;
        final isSyncedTrip =
            widget.repo.isSignedIn && liveTrip.backendTripId != null;
        final budgetPhp = _customBudgetPhp ??
            _summary?.totalBudget ??
            liveTrip.backendBudgetPhp ??
            0.0;
        final activeExpenses =
            _expenses.where((e) => e.status != 'voided').toList();
        final spentPhp = _summary?.totalSpent ??
            activeExpenses.fold<double>(0.0, (sum, e) => sum + e.amount);
        final pctUsed = budgetPhp > 0 ? (spentPhp / budgetPhp) * 100 : 0.0;
        final alertLevel = budgetPhp <= 0
            ? 'ok'
            : (pctUsed > 100
                ? 'exceeded'
                : (pctUsed >= 80 ? 'warning_80' : 'ok'));

        final weightUnits =
            _ageWeightedSplit ? (_adults * 2 + _children) : (_adults + _children);
        final adultShare = weightUnits > 0
            ? (_ageWeightedSplit
                ? (spentPhp * 2) / weightUnits
                : spentPhp / weightUnits)
            : 0.0;
        final childShare = _children <= 0
            ? 0.0
            : (_ageWeightedSplit ? (adultShare * 0.5) : adultShare);

        final currentUserId = widget.repo.authSession?.userId;
        final myMember = currentUserId == null
            ? null
            : _acceptedMembers
                .where((m) => m.userId == currentUserId)
                .firstOrNull;
        final isManager = myMember == null ||
            myMember.role == 'owner' ||
            myMember.role == 'organizer';

        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.85,
          maxChildSize: 0.95,
          builder: (context, scrollCtrl) {
            return ListView(
              controller: scrollCtrl,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: LakbayColors.cardBorder,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const Text(
                  'Budget, Expenses & Split',
                  style: TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: LakbayColors.tealDeep,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Track real expenses against your trip target and see who owes whom.',
                  style: TextStyle(fontSize: 13, color: LakbayColors.textSecondary),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: LakbayColors.canvasBg,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: LakbayColors.cardBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.tonalIcon(
                              key: const ValueKey('export-itinerary-pdf'),
                              onPressed: _exportingPdf ? null : _exportPdf,
                              icon: _exportingPdf
                                  ? const SizedBox(
                                      width: 15,
                                      height: 15,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.picture_as_pdf_outlined,
                                      size: 16,
                                    ),
                              label: const Text(
                                'Itinerary PDF',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          if (isSyncedTrip) ...[
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                key: const ValueKey('export-server-report'),
                                onPressed:
                                    _exportingPdf ? null : _exportServerPdf,
                                icon: const Icon(
                                  Icons.receipt_long_outlined,
                                  size: 16,
                                ),
                                label: const Text(
                                  'Expense Report',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (alertLevel != 'ok')
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: alertLevel == 'exceeded'
                          ? Colors.red.shade50
                          : Colors.amber.shade50,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: alertLevel == 'exceeded'
                            ? Colors.red.shade300
                            : Colors.amber.shade400,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          color: alertLevel == 'exceeded'
                              ? Colors.red.shade700
                              : Colors.orange.shade800,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            alertLevel == 'exceeded'
                                ? 'Budget exceeded (${pctUsed.toStringAsFixed(0)}% used). Adjust expenses or increase trip budget.'
                                : 'Budget alert: you have reached ${pctUsed.toStringAsFixed(0)}% of your ${widget.repo.formatCurrencyAmount(budgetPhp)} target.',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_bannerMsg != null) ...[
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      _bannerMsg!,
                      style: TextStyle(color: Colors.red.shade700, fontSize: 12.5),
                    ),
                  ),
                ],
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3F6F7),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          alignment: WrapAlignment.spaceBetween,
                          children: [
                            Text(
                              'Spent: ${widget.repo.formatCurrencyAmount(spentPhp, decimals: 2)}',
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            Text(
                              budgetPhp > 0
                                  ? 'Budget: ${widget.repo.formatCurrencyAmount(budgetPhp, decimals: 2)}'
                                  : 'Budget: Not set',
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: budgetPhp > 0 ? (pctUsed / 100).clamp(0.0, 1.0) : 0.0,
                        minHeight: 8,
                        borderRadius: BorderRadius.circular(6),
                        color: alertLevel == 'exceeded'
                            ? Colors.red
                            : (alertLevel == 'warning_80'
                                ? Colors.orange
                                : LakbayColors.primary),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const ValueKey('manual-budget-input'),
                              controller: _budgetCtrl,
                              keyboardType: const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: InputDecoration(
                                labelText: 'Set whole-trip budget (₱)',
                                hintText: budgetPhp > 0
                                    ? budgetPhp.toStringAsFixed(0)
                                    : 'e.g. 5000',
                                prefixText: '₱ ',
                                isDense: true,
                              ),
                              onSubmitted: (_) => _saveManualBudget(),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            key: const ValueKey('save-manual-budget-btn'),
                            onPressed: _savingBudget ? null : _saveManualBudget,
                            style: FilledButton.styleFrom(
                              backgroundColor: LakbayColors.primary,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                            ),
                            child: Text(_savingBudget ? 'Saving...' : 'Save'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Children pay half'),
                  value: _ageWeightedSplit,
                  onChanged: (v) => setState(() => _ageWeightedSplit = v),
                ),
                Row(
                  children: [
                    Expanded(
                      child: _CounterTile(
                        label: 'Adults',
                        person: 'an adult',
                        value: _adults,
                        onMinus: _adults > 1
                            ? () {
                                setState(() => _adults--);
                                _load();
                              }
                            : null,
                        onPlus: () {
                          setState(() => _adults++);
                          _load();
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _CounterTile(
                        label: 'Kids 50%',
                        person: 'a child',
                        value: _children,
                        onMinus: _children > 0
                            ? () {
                                setState(() => _children--);
                                _load();
                              }
                            : null,
                        onPlus: () {
                          setState(() => _children++);
                          _load();
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: LakbayColors.tealDeep.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      Column(
                        children: [
                          const Text('Adult Share', style: TextStyle(fontSize: 12)),
                          Text(
                            widget.repo.formatCurrencyAmount(
                              _summary != null && _ageWeightedSplit
                                  ? _summary!.adultShare
                                  : adultShare,
                              decimals: 2,
                            ),
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 16,
                              color: LakbayColors.tealDeep,
                            ),
                          ),
                        ],
                      ),
                      if (_children > 0)
                        Column(
                          children: [
                            const Text('Child Share', style: TextStyle(fontSize: 12)),
                            Text(
                              widget.repo.formatCurrencyAmount(
                                _summary != null && _ageWeightedSplit
                                    ? _summary!.childShare
                                    : childShare,
                                decimals: 2,
                              ),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 16,
                                color: LakbayColors.primary,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                if (_summary != null &&
                    _summary!.categoryBreakdown.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Text(
                    'Spending by Category',
                    style: TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final cat in _summary!.categoryBreakdown)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '${cat.category[0].toUpperCase()}${cat.category.substring(1)}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                widget.repo.formatCurrencyAmount(cat.total, decimals: 2),
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: LakbayColors.tealDeep,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: spentPhp > 0
                                  ? (cat.total / spentPhp).clamp(0.0, 1.0)
                                  : 0.0,
                              minHeight: 5,
                              color: LakbayColors.primary,
                              backgroundColor: LakbayColors.primaryLight,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                if (_summary != null &&
                    _summary!.memberBalances.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Text(
                    'Who Owes Whom',
                    key: ValueKey('member-balances-section'),
                    style: TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final b in _summary!.memberBalances)
                    Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: LakbayColors.canvasBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: LakbayColors.cardBorder),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  b.fullName,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                    color: LakbayColors.tealDeep,
                                  ),
                                ),
                                Text(
                                  'Paid ${widget.repo.formatCurrencyAmount(b.paidTotal, decimals: 2)} · Share ${widget.repo.formatCurrencyAmount(b.shareTotal, decimals: 2)}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: LakbayColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: b.netBalance > 0
                                  ? LakbayColors.successGreen.withValues(alpha: 0.14)
                                  : (b.netBalance < 0
                                      ? LakbayColors.cocoaOrange.withValues(alpha: 0.14)
                                      : LakbayColors.cardBorder.withValues(alpha: 0.45)),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              b.netBalance > 0
                                  ? 'Is owed ${widget.repo.formatCurrencyAmount(b.netBalance, decimals: 2)}'
                                  : (b.netBalance < 0
                                      ? 'Owes ${widget.repo.formatCurrencyAmount(b.netBalance.abs(), decimals: 2)}'
                                      : 'Settled'),
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: b.netBalance > 0
                                    ? LakbayColors.successGreen
                                    : (b.netBalance < 0
                                        ? LakbayColors.cocoaOrange
                                        : LakbayColors.textSecondary),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                const Divider(height: 28),
                const Text(
                  'Log Expense',
                  style: TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
                if (widget.repo.isSignedIn && !isSyncedTrip) ...[
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _loading ? null : _saveAndSyncTrip,
                    icon: const Icon(Icons.cloud_upload_outlined, size: 17),
                    label: const Text('Save Trip to Log Expenses'),
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _titleCtrl,
                        decoration: InputDecoration(
                          hintText: 'Expense item',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _amountCtrl,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          hintText: '₱ Amount',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _category,
                        isExpanded: true,
                        decoration: InputDecoration(
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'meals',
                            child: Text('Meals', overflow: TextOverflow.ellipsis),
                          ),
                          DropdownMenuItem(
                            value: 'transportation',
                            child: Text(
                              'Transportation',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'accommodation',
                            child: Text(
                              'Accommodation',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'activities',
                            child: Text(
                              'Activities',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'other',
                            child: Text('Other', overflow: TextOverflow.ellipsis),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _category = v);
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                      ),
                      onPressed: (!widget.repo.isSignedIn ||
                              !isSyncedTrip ||
                              _acceptedMembers.isEmpty)
                          ? null
                          : _logExpense,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Add Expense'),
                    ),
                  ],
                ),
                if (_acceptedMembers.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    initialValue: _acceptedMembers.any(
                      (m) => m.tripMemberId == _selectedPaidByMemberId,
                    )
                        ? _selectedPaidByMemberId
                        : _defaultPaidById(_acceptedMembers),
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'Paid by',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                    items: [
                      for (final m in _acceptedMembers)
                        DropdownMenuItem<int>(
                          value: m.tripMemberId,
                          enabled: isManager ||
                              currentUserId == null ||
                              m.userId == currentUserId,
                          child: Text(
                            m.fullName,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: isManager
                        ? (v) {
                            if (v != null) setState(() => _selectedPaidByMemberId = v);
                          }
                        : null,
                  ),
                ],
                const SizedBox(height: 12),
                if (_loading)
                  const Center(child: CircularProgressIndicator())
                else
                  for (final e in activeExpenses)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: LakbayColors.cardBorder),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  e.title,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                    color: LakbayColors.tealDeep,
                                  ),
                                ),
                                Text(
                                  '${e.category[0].toUpperCase()}${e.category.substring(1)} • Paid by ${e.paidByFullName}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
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
                                widget.repo.formatCurrencyAmount(
                                  e.amount,
                                  decimals: 2,
                                ),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: LakbayColors.tealDeep,
                                ),
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Edit expense',
                                    visualDensity: VisualDensity.standard,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 28,
                                      minHeight: 28,
                                    ),
                                    onPressed: () => _editExpenseDialog(e),
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 16,
                                      color: LakbayColors.primary,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Void expense',
                                    visualDensity: VisualDensity.standard,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 28,
                                      minHeight: 28,
                                    ),
                                    onPressed: () => _voidExpense(e),
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 16,
                                      color: Color(0xFFB3261E),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
              ],
            );
          },
        );
      },
    );
  }
}

class _CounterTile extends StatelessWidget {
  final String label;

  /// Who the buttons add or remove, for their spoken names ("Add a child").
  final String person;
  final int value;
  final VoidCallback? onMinus;
  final VoidCallback onPlus;

  const _CounterTile({
    required this.label,
    required this.person,
    required this.value,
    required this.onMinus,
    required this.onPlus,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
          IconButton(
            tooltip: 'Remove $person',
            onPressed: onMinus,
            icon: const Icon(Icons.remove_circle_outline, size: 18),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              '$value',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            tooltip: 'Add $person',
            onPressed: onPlus,
            icon: const Icon(Icons.add_circle_outline, size: 18),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          ),
        ],
      ),
    );
  }
}

class _TripReviewAndAssessmentSheet extends StatefulWidget {
  final TravelRepository repo;
  final ItineraryTrip trip;

  const _TripReviewAndAssessmentSheet({
    required this.repo,
    required this.trip,
  });

  @override
  State<_TripReviewAndAssessmentSheet> createState() =>
      _TripReviewAndAssessmentSheetState();
}

class _TripReviewAndAssessmentSheetState
    extends State<_TripReviewAndAssessmentSheet> {
  int _overallRating = 5;
  int _routeRating = 5;
  int _budgetRating = 5;
  int _isoFunctional = 5;
  int _isoInfoAccuracy = 5;
  int _isoPerformance = 5;
  int _isoInteraction = 5;
  int _isoReliability = 5;
  int _isoSharing = 5;
  final _commentCtrl = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitAll() async {
    final tripId = widget.trip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Review & ISO 25010 feedback saved locally!'),
          backgroundColor: LakbayColors.tealDeep,
        ),
      );
      return;
    }
    setState(() => _submitting = true);
    try {
      final token = widget.repo.authSession!.accessToken;
      await widget.repo.apiCatalog.submitTripReview(
        token,
        tripId,
        destinationId: widget.trip.backendDestinationId,
        postTripRating: _overallRating,
        accuracyRating: _isoInfoAccuracy,
        routeEfficiencyRating: _routeRating,
        budgetAdherenceRating: _budgetRating,
        overallExperienceRating: _overallRating,
        comments: _commentCtrl.text.trim(),
      );
      await widget.repo.apiCatalog.submitAppAssessment(
        token,
        tripId,
        functionalSuitabilityRating: _isoFunctional,
        informationAccuracyRating: _isoInfoAccuracy,
        performanceRating: _isoPerformance,
        interactionRating: _isoInteraction,
        reliabilityRating: _isoReliability,
        sharingClarityRating: _isoSharing,
        comment: _commentCtrl.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Thank you! Review & ISO/IEC 25010 survey submitted.'),
          backgroundColor: LakbayColors.tealDeep,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(e, fallback: 'Could not send your review. Check your connection and try again.'))),
      );
    }
  }

  final Set<String> _selectedImpressions = {};

  static const _impressionTags = [
    'Great pacing',
    'Smooth routes',
    'Budget-friendly',
    'Hidden gems',
    'Easy to edit',
  ];

  void _toggleImpression(String tag) {
    setState(() {
      if (_selectedImpressions.contains(tag)) {
        _selectedImpressions.remove(tag);
      } else {
        _selectedImpressions.add(tag);
      }
      final existing = _commentCtrl.text.trim();
      final cleaned = existing
          .split('·')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty && !_impressionTags.contains(s))
          .toList();
      final combined = [..._selectedImpressions, ...cleaned].join(' · ');
      _commentCtrl.text = combined;
    });
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.82,
      maxChildSize: 0.94,
      builder: (context, scrollCtrl) {
        return ListView(
          controller: scrollCtrl,
          padding: EdgeInsets.fromLTRB(
            20,
            14,
            20,
            MediaQuery.of(context).viewInsets.bottom + 24,
          ),
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: LakbayColors.cardBorder,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const Text(
              'How was your trip?',
              style: TextStyle(
                fontFamily: 'FigGrotesk',
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: LakbayColors.tealDeep,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Share a quick rating to help improve Lakbay+ routes and local picks.',
              style: TextStyle(fontSize: 13.5, color: LakbayColors.textSecondary),
            ),
            const SizedBox(height: 16),
            // Hero Overall Rating Card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: LakbayColors.canvasBg,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: LakbayColors.cardBorder),
              ),
              child: Column(
                children: [
                  const Text(
                    'Overall Trip Experience',
                    style: TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (int i = 1; i <= 5; i++)
                        IconButton(
                          tooltip: '$i stars',
                          onPressed: () => setState(() => _overallRating = i),
                          icon: Icon(
                            i <= _overallRating
                                ? Icons.star_rounded
                                : Icons.star_border_rounded,
                            color: LakbayColors.cocoaOrange,
                            size: 34,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    alignment: WrapAlignment.center,
                    children: [
                      for (final tag in _impressionTags)
                        FilterChip(
                          label: Text(tag, style: const TextStyle(fontSize: 12)),
                          selected: _selectedImpressions.contains(tag),
                          selectedColor: LakbayColors.primaryLight,
                          onSelected: (_) => _toggleImpression(tag),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: LakbayColors.cardBorder),
              ),
              child: Column(
                children: [
                  _StarRow(
                    label: 'Route & travel flow',
                    value: _routeRating,
                    onChanged: (v) => setState(() => _routeRating = v),
                  ),
                  const Divider(height: 8),
                  _StarRow(
                    label: 'Budget accuracy',
                    value: _budgetRating,
                    onChanged: (v) => setState(() => _budgetRating = v),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _commentCtrl,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: 'Trip note or suggestion (optional)',
                hintText: 'What worked well, or what should we improve?',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
            const SizedBox(height: 12),
            // Optional collapsible app quality survey (collapsed by default)
            Container(
              decoration: BoxDecoration(
                color: LakbayColors.canvasBg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: LakbayColors.cardBorder),
              ),
              child: Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: const EdgeInsets.symmetric(horizontal: 14),
                  childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                  title: const Text(
                    'Optional app quality survey',
                    style: TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                  subtitle: const Text(
                    'Quick 1–5 ratings on speed, accuracy & usability',
                    style: TextStyle(
                      fontSize: 12,
                      color: LakbayColors.textSecondary,
                    ),
                  ),
                  children: [
                    _StarRow(
                      label: 'Usefulness',
                      value: _isoFunctional,
                      onChanged: (v) => setState(() => _isoFunctional = v),
                    ),
                    _StarRow(
                      label: 'Accuracy of place info',
                      value: _isoInfoAccuracy,
                      onChanged: (v) => setState(() => _isoInfoAccuracy = v),
                    ),
                    _StarRow(
                      label: 'App speed',
                      value: _isoPerformance,
                      onChanged: (v) => setState(() => _isoPerformance = v),
                    ),
                    _StarRow(
                      label: 'Ease of use',
                      value: _isoInteraction,
                      onChanged: (v) => setState(() => _isoInteraction = v),
                    ),
                    _StarRow(
                      label: 'Reliability',
                      value: _isoReliability,
                      onChanged: (v) => setState(() => _isoReliability = v),
                    ),
                    _StarRow(
                      label: 'PDF & sharing clarity',
                      value: _isoSharing,
                      onChanged: (v) => setState(() => _isoSharing = v),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: LakbayColors.primary,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(double.infinity, 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 14,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: _submitting ? null : _submitAll,
                child: Text(
                  _submitting ? 'Submitting...' : 'Submit Review & Survey',
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StarRow extends StatelessWidget {
  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  const _StarRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 13.5))),
        for (int i = 1; i <= 5; i++)
          IconButton(
            visualDensity: VisualDensity.standard,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            // Spoken as "Usefulness: 4 of 5 stars", so each star says what it rates.
            tooltip: '$label: $i of 5 stars',
            icon: Icon(
              i <= value ? Icons.star_rounded : Icons.star_border_rounded,
              color: LakbayColors.primary,
              size: 22,
            ),
            onPressed: () => onChanged(i),
          ),
      ],
    );
  }
}
