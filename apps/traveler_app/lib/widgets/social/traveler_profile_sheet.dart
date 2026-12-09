import 'package:flutter/material.dart';

import '../../models/travel_models.dart';
import '../../services/travel_repository.dart';
import '../../theme/lakbay_theme.dart';
import '../user_avatar.dart';

Future<void> showTravelerProfileModal(
  BuildContext context, {
  required TravelRepository repo,
  required int userId,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => TravelerPublicProfileSheet(repo: repo, userId: userId),
  );
}

class TravelerPublicProfileSheet extends StatefulWidget {
  final TravelRepository repo;
  final int userId;

  const TravelerPublicProfileSheet({
    super.key,
    required this.repo,
    required this.userId,
  });

  @override
  State<TravelerPublicProfileSheet> createState() =>
      _TravelerPublicProfileSheetState();
}

class _TravelerPublicProfileSheetState
    extends State<TravelerPublicProfileSheet> {
  TravelerPublicProfile? _profile;
  List<FriendUserSummary> _mutuals = const [];
  bool _loading = true;
  bool _acting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = widget.repo.authSession?.accessToken ?? '';
    if (token.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final results = await Future.wait([
      widget.repo.apiCatalog.fetchTravelerProfile(token, widget.userId),
      widget.repo.apiCatalog.listMutualFriends(token, widget.userId),
    ]);
    if (!mounted) return;
    setState(() {
      _profile = results[0] as TravelerPublicProfile?;
      _mutuals = results[1] as List<FriendUserSummary>;
      _loading = false;
    });
  }

  Future<void> _addFriend() async {
    final p = _profile;
    if (p == null || _acting) return;
    setState(() => _acting = true);
    try {
      final res = await widget.repo.sendFriendRequest(targetUserId: p.userId);
      if (!mounted) return;
      if (res.friend != null) {
        setState(() {
          _profile = p.copyWith(
            friendshipStatus: 'friends',
            friendshipId: res.friend!.friendshipId,
            friendsCount: p.friendsCount + 1,
          );
        });
      } else if (res.request != null) {
        setState(() {
          _profile = p.copyWith(
            friendshipStatus: 'outgoing_pending',
            friendshipId: res.request!.friendshipId,
          );
        });
      }
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _accept() async {
    final p = _profile;
    final fid = p?.friendshipId;
    if (p == null || fid == null || _acting) return;
    setState(() => _acting = true);
    try {
      final friend = await widget.repo.acceptFriendRequest(fid);
      if (!mounted) return;
      if (friend != null) {
        setState(() {
          _profile = p.copyWith(
            friendshipStatus: 'friends',
            friendshipId: friend.friendshipId,
            friendsCount: p.friendsCount + 1,
          );
        });
      }
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _decline() async {
    final p = _profile;
    final fid = p?.friendshipId;
    if (p == null || fid == null || _acting) return;
    setState(() => _acting = true);
    try {
      final ok = await widget.repo.declineFriendRequest(fid);
      if (!mounted || !ok) return;
      setState(() {
        _profile = p.copyWith(
          friendshipStatus: 'none',
          clearFriendshipId: true,
        );
      });
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _cancelOutgoing() async {
    final p = _profile;
    final fid = p?.friendshipId;
    if (p == null || fid == null || _acting) return;
    setState(() => _acting = true);
    try {
      final ok = await widget.repo.cancelFriendRequest(fid);
      if (!mounted || !ok) return;
      setState(() {
        _profile = p.copyWith(
          friendshipStatus: 'none',
          clearFriendshipId: true,
        );
      });
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _unfriend() async {
    final p = _profile;
    if (p == null || _acting) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove friend?'),
        content: Text('Unfriend ${p.fullName}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Unfriend'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _acting = true);
    try {
      final ok = await widget.repo.unfriendTraveler(p.userId);
      if (!mounted || !ok) return;
      setState(() {
        _profile = p.copyWith(
          friendshipStatus: 'none',
          clearFriendshipId: true,
          friendsCount: p.friendsCount > 0 ? p.friendsCount - 1 : 0,
        );
      });
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      builder: (context, scrollCtrl) {
        if (_loading) {
          return const Center(child: CircularProgressIndicator());
        }
        final p = _profile;
        if (p == null) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'Traveler profile could not be loaded right now.',
                style: TextStyle(color: Colors.grey.shade600),
              ),
            ),
          );
        }
        return ListView(
          controller: scrollCtrl,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: LakbayColors.cardBorder,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  height: 124,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    gradient: LakbayColors.deepTealGradient,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: (p.coverUrl ?? '').isNotEmpty
                      ? Image.network(
                          p.coverUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        )
                      : null,
                ),
                Positioned(
                  left: 14,
                  bottom: -36,
                  child: UserAvatar(
                    imageUrl: p.avatarUrl ?? '',
                    initials: p.initials,
                    size: 76,
                    ringWidth: 4,
                    ringColor: Colors.white,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 44),
            Text(
              p.fullName,
              style: const TextStyle(
                fontFamily: 'FigGrotesk',
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: LakbayColors.tealDeep,
              ),
            ),
            if ((p.username ?? '').isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '@${p.username}',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: LakbayColors.primary,
                  ),
                ),
              ),
            if ((p.headline ?? '').isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  p.headline!,
                  style: const TextStyle(
                    fontSize: 14,
                    color: LakbayColors.textPrimary,
                  ),
                ),
              ),
            if ((p.location ?? '').isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    const Icon(
                      Icons.place_outlined,
                      size: 16,
                      color: LakbayColors.textSecondary,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        p.location!,
                        style: const TextStyle(
                          fontSize: 13,
                          color: LakbayColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: LakbayColors.canvasBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: LakbayColors.cardBorder),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _StatPill(value: '${p.friendsCount}', label: 'Friends'),
                  _StatPill(value: '${p.mutualFriendsCount}', label: 'Mutual'),
                  _StatPill(
                    value: '${p.sharedTripsCount}',
                    label: 'Shared trips',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _buildActions(p),
            if (_mutuals.isNotEmpty) ...[
              const SizedBox(height: 20),
              const Text(
                'Mutual friends',
                style: TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: LakbayColors.tealDeep,
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 74,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _mutuals.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, i) {
                    final m = _mutuals[i];
                    return SizedBox(
                      width: 60,
                      child: Column(
                        children: [
                          UserAvatar(
                            imageUrl: m.avatarUrl ?? '',
                            initials: m.initials,
                            size: 46,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            m.fullName.split(' ').first,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildActions(TravelerPublicProfile p) {
    return switch (p.friendshipStatus) {
      'friends' => Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                key: const ValueKey('profile-friends-badge'),
                onPressed: null,
                icon: const Icon(Icons.check_rounded, size: 18),
                label: const Text('Friends'),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton(
              key: const ValueKey('profile-unfriend-btn'),
              onPressed: _acting ? null : _unfriend,
              child: const Text('Unfriend'),
            ),
          ],
        ),
      'outgoing_pending' => OutlinedButton.icon(
          key: const ValueKey('profile-cancel-request-btn'),
          onPressed: _acting ? null : _cancelOutgoing,
          icon: const Icon(Icons.schedule_rounded, size: 18),
          label: const Text('Request Sent · Cancel'),
        ),
      'incoming_pending' => Row(
          children: [
            Expanded(
              child: FilledButton(
                key: const ValueKey('profile-accept-request-btn'),
                onPressed: _acting ? null : _accept,
                child: const Text('Confirm Request'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton(
                key: const ValueKey('profile-decline-request-btn'),
                onPressed: _acting ? null : _decline,
                child: const Text('Delete'),
              ),
            ),
          ],
        ),
      _ => FilledButton.icon(
          key: const ValueKey('profile-add-friend-btn'),
          onPressed: _acting ? null : _addFriend,
          icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
          label: const Text('Add Friend'),
        ),
    };
  }
}

class _StatPill extends StatelessWidget {
  final String value;
  final String label;

  const _StatPill({required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    // The stats share the row equally, so a long label wraps instead of overflowing.
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: const TextStyle(
              fontFamily: 'FigGrotesk',
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: LakbayColors.tealDeep,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 11.5,
              color: LakbayColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
