import 'dart:async';

import 'package:flutter/material.dart';

import '../models/travel_models.dart';
import '../services/travel_repository.dart';
import '../theme/lakbay_theme.dart';
import '../widgets/notifications_sheet.dart';
import '../widgets/social/traveler_profile_sheet.dart';
import '../widgets/user_avatar.dart';
import '../core/error_text.dart';

class FriendsScreen extends StatefulWidget {
  final TravelRepository repo;
  final int initialTab;
  final int? initialProfileUserId;

  const FriendsScreen({
    super.key,
    required this.repo,
    this.initialTab = 0,
    this.initialProfileUserId,
  });

  @override
  State<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends State<FriendsScreen> {
  late int _tab = widget.initialTab.clamp(0, 2);
  final _searchCtrl = TextEditingController();
  Timer? _searchDebounce;
  List<FriendSearchResult> _searchResults = const [];
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    if (widget.repo.isSignedIn) {
      unawaited(widget.repo.refreshFriends());
      unawaited(_runFindSearch(''));
    }
    if (widget.initialProfileUserId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        showTravelerProfileModal(
          context,
          repo: widget.repo,
          userId: widget.initialProfileUserId!,
        );
      });
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged(String raw) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 280), () {
      _runFindSearch(raw.trim());
    });
  }

  Future<void> _runFindSearch(String query) async {
    final token = widget.repo.authSession?.accessToken ?? '';
    if (token.isEmpty) return;
    if (mounted) setState(() => _searching = true);
    final found = await widget.repo.apiCatalog.searchTravelersWithFriendState(
      token,
      query,
    );
    if (!mounted) return;
    setState(() {
      _searchResults = found;
      _searching = false;
    });
  }

  Future<void> _sendRequestFromSearch(FriendSearchResult user) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final res =
          await widget.repo.sendFriendRequest(targetUserId: user.userId);
      if (!mounted) return;
      setState(() {
        _searchResults = [
          for (final item in _searchResults)
            if (item.userId == user.userId)
              item.copyWith(
                friendshipStatus:
                    res.friend != null ? 'friends' : 'outgoing_pending',
                friendshipId:
                    res.friend?.friendshipId ?? res.request?.friendshipId,
              )
            else
              item,
        ];
      });
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            res.friend != null
                ? 'You are now friends with ${user.fullName}.'
                : 'Friend request sent to ${user.fullName}.',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              userFacingError(
                e,
                fallback: 'Could not send the friend request. Check your connection and try again.',
              ),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.repo,
      builder: (context, _) {
        final friends = widget.repo.friends;
        final incoming = widget.repo.incomingFriendRequests;
        final outgoing = widget.repo.outgoingFriendRequests;
        final query = _searchCtrl.text.trim().toLowerCase();
        final filteredFriends = query.isEmpty
            ? friends
            : friends
                .where(
                  (f) =>
                      f.fullName.toLowerCase().contains(query) ||
                      (f.username ?? '').toLowerCase().contains(query),
                )
                .toList();

        return Scaffold(
          backgroundColor: LakbayColors.canvasBg,
          appBar: AppBar(
            backgroundColor: LakbayColors.canvasBg,
            elevation: 0,
            title: const Text(
              'Friends',
              style: TextStyle(
                fontFamily: 'FigGrotesk',
                fontWeight: FontWeight.w800,
                color: LakbayColors.tealDeep,
              ),
            ),
            actions: [NotificationBellButton(repo: widget.repo)],
          ),
          body: !widget.repo.isSignedIn
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Sign in to connect with travel friends and invite companions in one tap.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey.shade600),
                    ),
                  ),
                )
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      // Wraps instead of scrolling sideways, so every tab is visible.
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            ChoiceChip(
                              key: const ValueKey('friends-tab-all'),
                              label: Text('Your Friends (${friends.length})'),
                              selected: _tab == 0,
                              onSelected: (_) => setState(() => _tab = 0),
                            ),
                            ChoiceChip(
                              key: const ValueKey('friends-tab-requests'),
                              label: Text(
                                incoming.isNotEmpty
                                    ? 'Requests · ${incoming.length}'
                                    : 'Requests',
                              ),
                              selected: _tab == 1,
                              onSelected: (_) => setState(() => _tab = 1),
                            ),
                            ChoiceChip(
                              key: const ValueKey('friends-tab-find'),
                              label: const Text('Find Friends'),
                              selected: _tab == 2,
                              onSelected: (_) {
                                setState(() => _tab = 2);
                                _runFindSearch(_searchCtrl.text.trim());
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_tab == 0 || _tab == 2)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                        child: TextField(
                          key: const ValueKey('friends-search-input'),
                          controller: _searchCtrl,
                          onChanged: _tab == 2
                              ? _onSearchChanged
                              : (_) => setState(() {}),
                          decoration: InputDecoration(
                            hintText: _tab == 2
                                ? 'Search travelers by name or @username...'
                                : 'Filter your friends...',
                            prefixIcon: const Icon(Icons.search_rounded),
                            isDense: true,
                            filled: true,
                            fillColor: Colors.white,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: const BorderSide(
                                color: LakbayColors.cardBorder,
                              ),
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: () async {
                          await widget.repo.refreshFriends();
                          if (_tab == 2) {
                            await _runFindSearch(_searchCtrl.text.trim());
                          }
                        },
                        child: _tab == 0
                            ? _buildFriendsList(filteredFriends)
                            : _tab == 1
                                ? _buildRequestsList(incoming, outgoing)
                                : _buildFindList(),
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }

  Widget _buildFriendsList(List<FriendListItem> friends) {
    if (widget.repo.loadingFriends && friends.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (friends.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 36),
          const Icon(
            Icons.people_outline_rounded,
            size: 48,
            color: LakbayColors.textMuted,
          ),
          const SizedBox(height: 12),
          const Text(
            'No friends yet',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'FigGrotesk',
              fontWeight: FontWeight.w700,
              fontSize: 17,
              color: LakbayColors.tealDeep,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Find travelers in the Davao community and invite them to trips.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey.shade600),
          ),
          const SizedBox(height: 16),
          Center(
            child: FilledButton(
              onPressed: () {
                setState(() => _tab = 2);
                _runFindSearch('');
              },
              child: const Text('Find Friends'),
            ),
          ),
        ],
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      itemCount: friends.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final f = friends[i];
        return ListTile(
          key: ValueKey('friend-row-${f.userId}'),
          tileColor: Colors.white,
          // The row draws its own card, so its tap ripple shows on it.
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: LakbayColors.cardBorder),
          ),
          onTap: () => showTravelerProfileModal(
            context,
            repo: widget.repo,
            userId: f.userId,
          ),
          leading: UserAvatar(
            imageUrl: f.avatarUrl ?? '',
            initials: f.initials,
            size: 46,
          ),
          title: Text(
            f.fullName,
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              color: LakbayColors.tealDeep,
            ),
          ),
          subtitle: Text(
            [
              if ((f.username ?? '').isNotEmpty) '@${f.username}',
              if (f.mutualFriendsCount > 0)
                '${f.mutualFriendsCount} mutual',
              if (f.sharedTripsCount > 0) '${f.sharedTripsCount} shared trips',
            ].join(' • '),
            style: const TextStyle(fontSize: 12.5),
          ),
          trailing: PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'view') {
                showTravelerProfileModal(
                  context,
                  repo: widget.repo,
                  userId: f.userId,
                );
              } else if (v == 'unfriend') {
                await widget.repo.unfriendTraveler(f.userId);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'view', child: Text('View profile')),
              PopupMenuItem(value: 'unfriend', child: Text('Unfriend')),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRequestsList(
    List<FriendRequestItem> incoming,
    List<FriendRequestItem> outgoing,
  ) {
    if (incoming.isEmpty && outgoing.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(32),
        children: [
          Center(
            child: Text(
              'No pending friend requests right now.',
              style: TextStyle(color: Colors.grey.shade600),
            ),
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        if (incoming.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'Friend Requests',
              style: TextStyle(
                fontFamily: 'FigGrotesk',
                fontWeight: FontWeight.w700,
                fontSize: 16,
                color: LakbayColors.tealDeep,
              ),
            ),
          ),
          for (final req in incoming)
            Container(
              key: ValueKey('friend-request-${req.friendshipId}'),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: LakbayColors.cardBorder),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    onTap: () => showTravelerProfileModal(
                      context,
                      repo: widget.repo,
                      userId: req.otherUser.userId,
                    ),
                    child: UserAvatar(
                      imageUrl: req.otherUser.avatarUrl ?? '',
                      initials: req.otherUser.initials,
                      size: 48,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          req.otherUser.fullName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14.5,
                            color: LakbayColors.tealDeep,
                          ),
                        ),
                        if ((req.otherUser.username ?? '').isNotEmpty ||
                            req.mutualFriendsCount > 0)
                          Text(
                            [
                              if ((req.otherUser.username ?? '').isNotEmpty)
                                '@${req.otherUser.username}',
                              if (req.mutualFriendsCount > 0)
                                '${req.mutualFriendsCount} mutual friends',
                            ].join(' • '),
                            style: const TextStyle(
                              fontSize: 12,
                              color: LakbayColors.textSecondary,
                            ),
                          ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton(
                                key: ValueKey(
                                  'friend-accept-${req.friendshipId}',
                                ),
                                onPressed: () => widget.repo
                                    .acceptFriendRequest(req.friendshipId),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 48),
                                ),
                                child: const Text('Confirm'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton(
                                key: ValueKey(
                                  'friend-decline-${req.friendshipId}',
                                ),
                                onPressed: () => widget.repo
                                    .declineFriendRequest(req.friendshipId),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 48),
                                ),
                                child: const Text('Delete'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
        if (outgoing.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'Sent Requests',
              style: TextStyle(
                fontFamily: 'FigGrotesk',
                fontWeight: FontWeight.w700,
                fontSize: 15,
                color: LakbayColors.tealDeep,
              ),
            ),
          ),
          for (final req in outgoing)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                tileColor: Colors.white,
                // The row draws its own card, so its tap ripple shows on it.
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: LakbayColors.cardBorder),
                ),
                onTap: () => showTravelerProfileModal(
                  context,
                  repo: widget.repo,
                  userId: req.otherUser.userId,
                ),
                leading: UserAvatar(
                  imageUrl: req.otherUser.avatarUrl ?? '',
                  initials: req.otherUser.initials,
                  size: 42,
                ),
                title: Text(
                  req.otherUser.fullName,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text('@${req.otherUser.username ?? 'traveler'}'),
                trailing: TextButton(
                  onPressed: () =>
                      widget.repo.cancelFriendRequest(req.friendshipId),
                  child: const Text('Cancel'),
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildFindList() {
    if (_searching && _searchResults.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_searchResults.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(32),
        children: [
          Center(
            child: Text(
              'No travelers matched your search.',
              style: TextStyle(color: Colors.grey.shade600),
            ),
          ),
        ],
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      itemCount: _searchResults.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final u = _searchResults[i];
        Widget trailing;
        switch (u.friendshipStatus) {
          case 'friends':
            trailing = const Chip(label: Text('Friends'));
          case 'outgoing_pending':
            trailing = TextButton(
              onPressed: u.friendshipId == null
                  ? null
                  : () async {
                      await widget.repo.cancelFriendRequest(u.friendshipId!);
                      if (mounted) await _runFindSearch(_searchCtrl.text.trim());
                    },
              child: const Text('Requested'),
            );
          case 'incoming_pending':
            trailing = FilledButton(
              onPressed: u.friendshipId == null
                  ? null
                  : () async {
                      await widget.repo.acceptFriendRequest(u.friendshipId!);
                      if (mounted) await _runFindSearch(_searchCtrl.text.trim());
                    },
              child: const Text('Confirm'),
            );
          default:
            trailing = FilledButton.tonalIcon(
              key: ValueKey('add-friend-${u.userId}'),
              onPressed: () => _sendRequestFromSearch(u),
              icon: const Icon(Icons.person_add_alt_1_rounded, size: 16),
              label: const Text('Add'),
            );
        }
        return ListTile(
          tileColor: Colors.white,
          // The row draws its own card, so its tap ripple shows on it.
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: LakbayColors.cardBorder),
          ),
          onTap: () => showTravelerProfileModal(
            context,
            repo: widget.repo,
            userId: u.userId,
          ),
          leading: UserAvatar(
            imageUrl: u.avatarUrl ?? '',
            initials: u.initials,
            size: 44,
          ),
          title: Text(
            u.fullName,
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              color: LakbayColors.tealDeep,
            ),
          ),
          subtitle: Text(
            [
              '@${u.username}',
              if (u.mutualFriendsCount > 0) '${u.mutualFriendsCount} mutual',
              if ((u.location ?? '').isNotEmpty) u.location!,
            ].join(' • '),
            style: const TextStyle(fontSize: 12),
          ),
          trailing: trailing,
        );
      },
    );
  }
}
