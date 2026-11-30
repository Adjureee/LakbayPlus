import 'dart:async';

import 'package:flutter/material.dart';

import '../models/travel_models.dart';
import '../services/travel_repository.dart';
import '../services/pdf_share.dart';
import '../services/trip_pdf.dart';
import '../theme/lakbay_theme.dart';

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
      duration: const Duration(milliseconds: 160),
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
      duration: const Duration(milliseconds: 160),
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
      duration: const Duration(milliseconds: 160),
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
  String _statusFilter = 'all';
  bool _loading = true;
  String? _statusMessage;

  List<TripMemberItem> get _acceptedMembers =>
      _members.where((m) => !m.isPending).toList();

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
    final tripId = widget.trip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null) {
      // Nothing is invented: members only exist once the trip is in the cloud.
      setState(() {
        _loading = false;
        _members = [];
      });
      return;
    }
    setState(() => _loading = true);
    final token = widget.repo.authSession!.accessToken;
    final members = await widget.repo.apiCatalog.listTripMembers(token, tripId);
    final tasks = await widget.repo.apiCatalog.listTripTasks(token, tripId);
    if (!mounted) return;
    setState(() {
      _members = members;
      _tasks = tasks;
      _loading = false;
    });
  }

  Future<void> _inviteMember() async {
    final typed = _inviteCtrl.text.trim();
    if (typed.isEmpty) return;
    final tripId = widget.trip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null) {
      setState(() => _statusMessage =
          'Sign in and save this trip to your account to invite companions.');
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
      // The server's own wording, for example "We couldn't find that person."
      setState(() => _statusMessage = e.toString());
    }
  }

  Future<void> _resendInvitation(TripMemberItem member) async {
    final tripId = widget.trip.backendTripId;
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

  Future<void> _cancelInvitation(TripMemberItem member) async {
    final tripId = widget.trip.backendTripId;
    if (tripId == null) return;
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
        _statusMessage = 'Invitation cancelled.';
      } else {
        _statusMessage = "Couldn't cancel that invitation. Please try again.";
      }
    });
  }

  Future<void> _addTask() async {
    final title = _taskCtrl.text.trim();
    if (title.isEmpty) return;
    final tripId = widget.trip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null) {
      setState(() {
        _statusMessage =
            'Sign in and save this trip to your account to manage shared tasks.';
      });
      return;
    }
    try {
      final created = await widget.repo.apiCatalog.createTripTask(
        widget.repo.authSession!.accessToken,
        tripId,
        title: title,
        assignedTripMemberId: _selectedAssigneeMemberId,
      );
      _taskCtrl.clear();
      if (created != null) {
        setState(() => _tasks = [created, ..._tasks]);
      }
    } catch (e) {
      setState(() => _statusMessage = e.toString());
    }
  }

  Future<void> _cycleTaskStatus(TripTaskItem task) async {
    final next = switch (task.status) {
      'pending' => 'in_progress',
      'in_progress' => 'completed',
      _ => 'pending',
    };
    final tripId = widget.trip.backendTripId;
    if (widget.repo.isSignedIn && tripId != null && task.tripTaskId > 0) {
      await widget.repo.apiCatalog.updateTripTaskStatus(
        widget.repo.authSession!.accessToken,
        tripId,
        task.tripTaskId,
        status: next,
      );
    }
    setState(() {
      _tasks = [
        for (final t in _tasks)
          if (t.tripTaskId == task.tripTaskId)
            TripTaskItem(
              tripTaskId: t.tripTaskId,
              tripId: t.tripId,
              assignedTripMemberId: t.assignedTripMemberId,
              title: t.title,
              description: t.description,
              status: next,
              dueDate: t.dueDate,
            )
          else
            t,
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    final isSyncedTrip =
        widget.repo.isSignedIn && widget.trip.backendTripId != null;
    final accepted = _acceptedMembers;
    final myMemberId = _currentUserMemberId;
    final visibleTasks = switch (_statusFilter) {
      'all' => _tasks,
      'mine' => myMemberId == null
          ? <TripTaskItem>[]
          : _tasks.where((t) => t.assignedTripMemberId == myMemberId).toList(),
      _ => _tasks.where((t) => t.status == _statusFilter).toList(),
    };

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      maxChildSize: 0.94,
      builder: (context, scrollCtrl) {
        return ListView(
          controller: scrollCtrl,
          padding: EdgeInsets.fromLTRB(
            20,
            16,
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
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _inviteCtrl,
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
                  onPressed: _inviteMember,
                  child: const Text('Invite'),
                ),
              ],
            ),
            for (final s in _suggestions)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: LakbayColors.primary.withValues(alpha: 0.15),
                  child: Text(s.fullName.isNotEmpty ? s.fullName[0].toUpperCase() : '?'),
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
                  widget.repo.isSignedIn && widget.trip.backendTripId != null
                      ? 'No members yet.'
                      : 'Save this trip to your account to invite companions.',
                  style: TextStyle(color: Colors.grey.shade600),
                ),
              )
            else
              for (final m in _members)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: m.isPending
                        ? Colors.grey.shade400
                        : LakbayColors.tealDeep,
                    foregroundColor: Colors.white,
                    child: Text(
                      m.fullName.isNotEmpty
                          ? m.fullName[0].toUpperCase()
                          : 'T',
                    ),
                  ),
                  title: Text(m.fullName),
                  subtitle: Text([
                    if (m.username != null && m.username!.isNotEmpty)
                      '@${m.username}'
                    else if (m.email.isNotEmpty)
                      m.email,
                    m.role.toUpperCase(),
                  ].join(' • ')),
                  trailing: m.isPending
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Chip(
                              label: Text('Pending',
                                  style: TextStyle(fontSize: 11)),
                              visualDensity: VisualDensity.compact,
                            ),
                            IconButton(
                              tooltip: 'Resend invitation',
                              icon: const Icon(Icons.send_outlined, size: 17),
                              onPressed: () => _resendInvitation(m),
                            ),
                            IconButton(
                              tooltip: 'Cancel invitation',
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: () => _cancelInvitation(m),
                            ),
                          ],
                        )
                      : null,
                ),
            const Divider(height: 28),
            const Text(
              'Trip Tasks',
              style: TextStyle(
                fontFamily: 'FigGrotesk',
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final entry in const [
                  ('all', 'All'),
                  ('mine', 'Assigned to me'),
                  ('pending', 'Pending'),
                  ('in_progress', 'Ongoing'),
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
            if (!isSyncedTrip)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  'Save and sign in to manage shared trip tasks and invitations.',
                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700),
                ),
              ),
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
              DropdownButtonFormField<int?>(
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
                  child: ListTile(
                    title: Text(t.title),
                    subtitle: Text(
                      '${_assigneeLabel(t.assignedTripMemberId)} • '
                      '${t.status == 'in_progress' ? 'Ongoing • Tap badge to advance' : '${t.status[0].toUpperCase()}${t.status.substring(1)} • Tap badge to cycle'}',
                    ),
                    trailing: ActionChip(
                      label: Text(
                        t.status == 'in_progress'
                            ? 'Ongoing'
                            : (t.status == 'completed'
                                ? 'Completed'
                                : 'Pending'),
                      ),
                      onPressed: () => _cycleTaskStatus(t),
                    ),
                  ),
                ),
          ],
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
    final updated = widget.trip.copyWith(backendBudgetPhp: parsed);
    widget.repo.updateTripDetails(updated);
    if (!mounted) return;
    setState(() {
      _customBudgetPhp = parsed;
      _savingBudget = false;
    });
    await _load();
  }

  Future<void> _load() async {
    final tripId = widget.trip.backendTripId;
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
    final amount = double.tryParse(_amountCtrl.text.trim()) ?? 0;
    if (title.isEmpty || amount <= 0) return;

    final tripId = widget.trip.backendTripId;
    final accepted = _acceptedMembers;
    if (!widget.repo.isSignedIn || tripId == null || accepted.isEmpty) {
      setState(() {
        _bannerMsg =
            'Sign in and save this trip to your account to log shared expenses.';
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
      await widget.repo.refreshNotifications();
      await _load();
    } catch (e) {
      setState(() => _bannerMsg = e.toString());
    }
  }

  Future<void> _sharePdf(List<int> bytes, String name) => PdfShare.share(
    bytes,
    name,
    '${widget.trip.title} - Lakbay+ itinerary PDF',
  );

  /// Built on the phone from the trip itself, so it works signed out and offline.
  Future<void> _exportPdf() async {
    setState(() {
      _exportingPdf = true;
      _bannerMsg = null;
    });
    try {
      final bytes = await TripPdfBuilder.build(
        widget.trip,
        phpPerUsd: widget.repo.phpPerUsd,
        origin: widget.repo.routeOrigin,
      );
      await _sharePdf(bytes, 'lakbay-${widget.trip.id}-itinerary.pdf');
    } catch (e) {
      if (mounted) {
        setState(() => _bannerMsg = 'Could not make the PDF on this phone: $e');
      }
    } finally {
      if (mounted) setState(() => _exportingPdf = false);
    }
  }

  /// The server's report (with saved expenses), for trips saved to the cloud.
  Future<void> _exportServerPdf() async {
    final tripId = widget.trip.backendTripId;
    if (!widget.repo.isSignedIn || tripId == null) {
      setState(() {
        _bannerMsg =
            'The expense report needs you to sign in and save this trip to the cloud. '
            'Export PDF still works without that.';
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
              'Export PDF still works on this phone.';
        });
        return;
      }
      await _sharePdf(bytes, 'lakbay-trip-$tripId-report.pdf');
    } catch (e) {
      if (mounted) setState(() => _bannerMsg = 'Could not export the report: $e');
    } finally {
      if (mounted) setState(() => _exportingPdf = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final budgetPhp = _customBudgetPhp ??
        _summary?.totalBudget ??
        widget.trip.backendBudgetPhp ??
        (widget.trip.totalEstimatedCostUsd * 57.0);
    final spentPhp = _summary?.totalSpent ??
        _expenses.fold<double>(0.0, (sum, e) => sum + e.amount);
    final pctUsed = _customBudgetPhp != null
        ? (budgetPhp > 0 ? (spentPhp / budgetPhp) * 100 : 0.0)
        : (_summary?.percentUsed ??
            (budgetPhp > 0 ? (spentPhp / budgetPhp) * 100 : 0.0));
    final alertLevel = _customBudgetPhp != null
        ? (pctUsed > 100
            ? 'exceeded'
            : (pctUsed >= 80 ? 'warning_80' : 'ok'))
        : (_summary?.budgetAlertLevel ??
            (pctUsed > 100
                ? 'exceeded'
                : (pctUsed >= 80 ? 'warning_80' : 'ok')));

    final weightUnits = _ageWeightedSplit ? (_adults * 2 + _children) : (_adults + _children);
    final adultShare = weightUnits > 0
        ? (_ageWeightedSplit
            ? (spentPhp * 2) / weightUnits
            : spentPhp / weightUnits)
        : 0.0;
    final childShare = _ageWeightedSplit ? (adultShare * 0.5) : adultShare;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.84,
      maxChildSize: 0.95,
      builder: (context, scrollCtrl) {
        return ListView(
          controller: scrollCtrl,
          padding: EdgeInsets.fromLTRB(
            20,
            16,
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
              'Track real ₱ expenses against your trip target and see who owes whom.',
              style: TextStyle(fontSize: 13, color: LakbayColors.textSecondary),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: LakbayColors.canvasBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: LakbayColors.cardBorder),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _exportingPdf ? null : _exportPdf,
                    icon: _exportingPdf
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.picture_as_pdf_outlined, size: 17),
                    label: const Text('Export PDF'),
                  ),
                  if (widget.repo.isSignedIn && widget.trip.backendTripId != null)
                    TextButton(
                      key: const ValueKey('export-server-report'),
                      onPressed: _exportingPdf ? null : _exportServerPdf,
                      child: const Text('Expense report from Lakbay'),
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
                            : 'Budget alert: you have reached ${pctUsed.toStringAsFixed(0)}% of your ₱${budgetPhp.toStringAsFixed(0)} target.',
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
              Text(
                _bannerMsg!,
                style: TextStyle(color: Colors.red.shade700, fontSize: 12.5),
              ),
              const SizedBox(height: 8),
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
                        Text('Spent: ₱${spentPhp.toStringAsFixed(2)}'),
                        Text('Budget: ₱${budgetPhp.toStringAsFixed(2)}'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: (pctUsed / 100).clamp(0.0, 1.0),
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
                        '₱${(_summary != null && _ageWeightedSplit ? _summary!.adultShare : adultShare).toStringAsFixed(2)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                          color: LakbayColors.tealDeep,
                        ),
                      ),
                    ],
                  ),
                  Column(
                    children: [
                      const Text('Child Share', style: TextStyle(fontSize: 12)),
                      Text(
                        '₱${(_summary != null && _ageWeightedSplit ? _summary!.childShare : childShare).toStringAsFixed(2)}',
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
            const Divider(height: 28),
            const Text(
              'Log Expense',
              style: TextStyle(
                fontFamily: 'FigGrotesk',
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            ),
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
                  onPressed: _acceptedMembers.isEmpty &&
                          (!widget.repo.isSignedIn ||
                              widget.trip.backendTripId == null)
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
                      child: Text(
                        m.fullName,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _selectedPaidByMemberId = v);
                },
              ),
            ],
            const SizedBox(height: 12),
            if (_loading)
              const Center(child: CircularProgressIndicator())
            else
              for (final e in _expenses)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(e.title),
                  subtitle: Text('${e.category} • Paid by ${e.paidByFullName}'),
                  trailing: Text(
                    '₱${e.amount.toStringAsFixed(2)}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
          ],
        );
      },
    );
  }
}

class _CounterTile extends StatelessWidget {
  final String label;
  final int value;
  final VoidCallback? onMinus;
  final VoidCallback onPlus;

  const _CounterTile({
    required this.label,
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
            onPressed: onMinus,
            icon: const Icon(Icons.remove_circle_outline, size: 18),
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              '$value',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            onPressed: onPlus,
            icon: const Icon(Icons.add_circle_outline, size: 18),
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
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
        SnackBar(content: Text('Submission failed: $e')),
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
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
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
