import '../core/day_labels.dart';
import '../core/lakbay_motion.dart';
import '../core/trip_status.dart';
import 'package:flutter/material.dart';
import '../models/travel_models.dart';
import '../services/travel_repository.dart';
import '../theme/lakbay_theme.dart';
import '../widgets/explore/destination_overview_sheet.dart';
import '../widgets/lakbay_image.dart';
import 'trip_detail_screen.dart';
import '../widgets/min_tap_height.dart';

class MyTripsScreen extends StatefulWidget {
  final TravelRepository repo;
  final int initialTab;

  const MyTripsScreen({
    super.key,
    required this.repo,
    this.initialTab = 0,
  });

  @override
  State<MyTripsScreen> createState() => _MyTripsScreenState();
}

class _MyTripsScreenState extends State<MyTripsScreen> {
  final TextEditingController _searchController = TextEditingController();
  late int _activeTab;
  String _selectedFilter = 'All';
  bool _sortAlphabetical = false;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab.clamp(0, 1);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  int _suggestDaysForDestination(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return 1;
    if (widget.repo.hasUserLocation) {
      double? nearestKm;
      var hasOvernight = false;
      for (final place in widget.repo.allTrips) {
        final haystack =
            '${place.title} ${place.regionName} ${place.municipalityLabel}'
                .toLowerCase();
        if (!haystack.contains(q)) continue;
        final d = widget.repo.distanceKmFromUser(place.lat, place.lng);
        if (nearestKm == null || d < nearestKm) nearestKm = d;
        if (place.normalizedStayDurationType == 'overnight' ||
            place.normalizedStayDurationType == 'multi_day') {
          hasOvernight = true;
        }
      }
      if (hasOvernight || (nearestKm != null && nearestKm >= 105)) {
        return 2;
      }
    }
    const farTokens = [
      'mati',
      'dahican',
      'aliwagwag',
      'cateel',
      'sarangani',
      'governor generoso',
    ];
    if (farTokens.any(q.contains)) return 2;
    return 1;
  }

  void _showCreateTripDialog() {
    final destController = TextEditingController();
    int days = 1;
    bool daysManuallyEdited = false;
    String vibe = 'Island Hopping & Highlands';
    const quickDestinations = [
      'Samal',
      'Mati',
      'Marilog / Buda',
      'Davao City',
      'Sta. Cruz',
    ];
    const vibeOptions = [
      'Island Hopping & Highlands',
      'Beaches & Reefs',
      'Cool Mountain Air',
      'Food & Heritage',
      'Waterfalls & Nature',
    ];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.88,
              ),
              child: Padding(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.of(ctx).viewInsets.bottom,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Center(
                            child: Container(
                              width: 40,
                              height: 4,
                              margin: const EdgeInsets.only(bottom: 12),
                              decoration: BoxDecoration(
                                color: LakbayColors.cardBorder,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          const Text(
                            'Plan a trip with Lakbay AI',
                            style: TextStyle(
                              fontFamily: 'FigGrotesk',
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: LakbayColors.tealDeep,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              controller: destController,
                              onChanged: (value) => setSheetState(() {
                                if (!daysManuallyEdited) {
                                  days = _suggestDaysForDestination(value);
                                }
                              }),
                              decoration: InputDecoration(
                                labelText: 'Where in the Davao Region?',
                                hintText: 'e.g. Samal Island, Mati, or Mt. Apo',
                                isDense: true,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              height: 36,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: quickDestinations.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(width: 6),
                                itemBuilder: (_, i) {
                                  final place = quickDestinations[i];
                                  final selected =
                                      destController.text.trim() == place;
                                  return ChoiceChip(
                                    label: Text(place),
                                    visualDensity: VisualDensity.standard,
                                    selected: selected,
                                    onSelected: (_) {
                                      setSheetState(() {
                                        destController.text = place;
                                        destController.selection =
                                            TextSelection.collapsed(
                                          offset: place.length,
                                        );
                                        if (!daysManuallyEdited) {
                                          days =
                                              _suggestDaysForDestination(place);
                                        }
                                      });
                                    },
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Trip vibe',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                                color: LakbayColors.tealDeep,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: vibeOptions
                                  .map(
                                    (option) => ChoiceChip(
                                      label: Text(option),
                                      visualDensity: VisualDensity.standard,
                                      selected: vibe == option,
                                      onSelected: (_) =>
                                          setSheetState(() => vibe = option),
                                    ),
                                  )
                                  .toList(),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                const Text(
                                  'Duration:',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                                const Spacer(),
                                IconButton(
                                  onPressed: days > 1
                                      ? () => setSheetState(() {
                                            days--;
                                            daysManuallyEdited = true;
                                          })
                                      : null,
                                  icon: const Icon(Icons.remove_circle_outline),
                                ),
                                Text(
                                  DayLabels.count(days),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 16,
                                  ),
                                ),
                                IconButton(
                                  onPressed: days < 14
                                      ? () => setSheetState(() {
                                            days++;
                                            daysManuallyEdited = true;
                                          })
                                      : null,
                                  icon: const Icon(Icons.add_circle_outline),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        border: Border(
                          top: BorderSide(color: LakbayColors.cardBorder),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ElevatedButton(
                            onPressed: () {
                              // The AI drafts it from what the traveler typed;
                              // the trip is saved from the chat once they like it.
                              final where = destController.text.trim();
                              Navigator.of(ctx).pop();
                              widget.repo.planInChat(
                                'Plan a $days-day $vibe trip'
                                '${where.isEmpty ? '' : ' to $where'}.',
                              );
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: LakbayColors.primary,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24),
                              ),
                            ),
                            child: const Text(
                              'Plan with Lakbay AI',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          const SizedBox(height: 4),
                          TextButton.icon(
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              widget.repo.setActiveNavIndex(1);
                            },
                            icon: const Icon(Icons.explore_outlined, size: 17),
                            label: const Text(
                              'Or pick places manually in Discover →',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.repo,
      builder: (context, _) {
        final query = _searchController.text.trim().toLowerCase();
        final allTrips = widget.repo.savedTrips;
        final allSavedPlaces = widget.repo.savedPlaces;
        final filteredSavedPlaces = allSavedPlaces.where((p) {
          if (query.isEmpty) return true;
          return p.title.toLowerCase().contains(query) ||
              p.municipalityLabel.toLowerCase().contains(query) ||
              (p.tag ?? '').toLowerCase().contains(query);
        }).toList();

        final filtered = TripStatus.inListOrder(allTrips).where((t) {
          if (query.isNotEmpty &&
              !t.title.toLowerCase().contains(query) &&
              !t.destination.toLowerCase().contains(query)) {
            return false;
          }
          switch (_selectedFilter) {
            case 'Past':
              return TripStatus.bucketOf(t) == TripBucket.past;
            case 'Upcoming':
              return TripStatus.bucketOf(t) == TripBucket.upcoming;
            case 'Planning':
              return TripStatus.bucketOf(t) == TripBucket.planning;
          }
          return true;
        }).toList();

        if (_sortAlphabetical) {
          filtered.sort((a, b) => a.title.compareTo(b.title));
          filteredSavedPlaces.sort((a, b) => a.title.compareTo(b.title));
        }

        // The featured trip is the one under way, else the soonest to start, else the newest plan.
        final heroTrip = TripStatus.featured(allTrips);
        final showHero =
            _selectedFilter == 'All' && heroTrip != null && query.isEmpty;
        // The featured trip is not repeated in the list below it.
        final listTrips = showHero
            ? filtered.where((t) => t.id != heroTrip.id).toList()
            : filtered;

        return Scaffold(
      backgroundColor: LakbayColors.canvasBg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
          children: [
            // Editorial header
            Row(
              children: [
                if (Navigator.canPop(context)) ...[
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.chevron_left_rounded,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    _activeTab == 0 ? 'My Trips' : 'Saved Places',
                    style: const TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      color: LakbayColors.tealDeep,
                      letterSpacing: -0.4,
                    ),
                  ),
                ),
                Tooltip(
                  message: 'Plan a trip',
                  child: FilledButton.icon(
                    onPressed: _showCreateTripDialog,
                    style: FilledButton.styleFrom(
                      backgroundColor: LakbayColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text(
                      'Plan trip',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // Trips | Saved Places segmented switcher
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: LakbayColors.cardBorder),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _buildSegmentTabButton(
                      key: const ValueKey('my-trips-tab-btn'),
                      label: 'Trips (${allTrips.length})',
                      selected: _activeTab == 0,
                      onTap: () => setState(() => _activeTab = 0),
                    ),
                  ),
                  Expanded(
                    child: _buildSegmentTabButton(
                      key: const ValueKey('saved-places-tab-btn'),
                      label: 'Saved Places (${allSavedPlaces.length})',
                      selected: _activeTab == 1,
                      onTap: () => setState(() => _activeTab = 1),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Search Trips / Saved Places
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: LakbayColors.cardBorder),
              ),
              child: TextField(
                controller: _searchController,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  icon: const Icon(
                    Icons.search_rounded,
                    color: LakbayColors.textSecondary,
                  ),
                  hintText: _activeTab == 0
                      ? 'Search Trips...'
                      : 'Search Saved Places...',
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
              ),
            ),

            if (widget.repo.invitations.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (final inv in widget.repo.invitations)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: LakbayColors.primarySoft,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: LakbayColors.primary.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.group_add_outlined,
                        color: LakbayColors.tealDeep,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              inv.tripTitle,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                color: LakbayColors.tealDeep,
                              ),
                            ),
                            Text(
                              'Invited by ${inv.invitedByName} • ${inv.role}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: LakbayColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () => widget.repo.answerInvitation(
                          inv.tripId,
                          accept: false,
                        ),
                        child: const Text('Decline'),
                      ),
                      FilledButton(
                        onPressed: () => widget.repo.answerInvitation(
                          inv.tripId,
                          accept: true,
                        ),
                        child: const Text('Accept'),
                      ),
                    ],
                  ),
                ),
            ],

            const SizedBox(height: 16),

            AnimatedSwitcher(
              duration: LakbayMotion.of(context, LakbayMotion.standard),
              child: _activeTab == 1
                  ? KeyedSubtree(
                      key: const ValueKey('saved-places-body'),
                      child: _buildSavedPlacesSection(
                        filteredSavedPlaces,
                        query: query,
                      ),
                    )
                  : Column(
                      key: const ValueKey('trips-list-body'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
            // Featured "Starts tomorrow" Hero Card (Image 7)
            if (showHero) ...[
              LakbayTapScale(
                child: GestureDetector(
                onTap: () => Navigator.of(context).push(
                  LakbayMotion.route(
                    TripDetailScreen(repo: widget.repo, trip: heroTrip),
                    context: context,
                  ),
                ),
                child: Container(
                  height: 210,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.14),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      LakbayNetworkOrAssetImage(
                        networkUrl: heroTrip.remoteImageUrl,
                        assetPath: heroTrip.heroAsset,
 category: heroTrip.vibeTag,
                      ),
                      Container(
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Color(0x11000000),
                              Color(0xBB071E26),
                            ],
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                          ),
                        ),
                      ),
                      Positioned(
                        top: 14,
                        left: 14,
                        right: 14,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: heroTrip.isCompleted
                                    ? LakbayColors.successGreen
                                    : heroTrip.backendStatus == 'ongoing'
                                        ? LakbayColors.cocoaOrange
                                        : LakbayColors.primaryLight,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                heroTrip.isCompleted
                                    ? 'Completed'
                                    : heroTrip.backendStatus == 'ongoing'
                                        ? 'Ongoing'
                                        : DayLabels.startsLabel(heroTrip.startDate),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: (heroTrip.isCompleted ||
                                          heroTrip.backendStatus == 'ongoing')
                                      ? Colors.white
                                      : LakbayColors.primaryDark,
                                ),
                              ),
                            ),
                            ),
                            Material(
                              color: Colors.black.withValues(alpha: 0.42),
                              shape: const CircleBorder(),
                              child: PopupMenuButton<String>(
                                key: const ValueKey('hero-trip-menu'),
                                tooltip: 'Trip options',
                                icon: const Icon(
                                  Icons.more_horiz_rounded,
                                  color: Colors.white,
                                  size: 20,
                                ),
                                onSelected: (value) {
                                  if (value == 'delete') {
                                    _confirmAndDeleteTrip(heroTrip);
                                  }
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.delete_outline_rounded,
                                          size: 18,
                                          color: Colors.redAccent,
                                        ),
                                        SizedBox(width: 8),
                                        Text('Remove trip'),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        left: 16,
                        right: 16,
                        bottom: 16,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              heroTrip.title,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'FigGrotesk',
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                height: 1.15,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              DayLabels.joinDistinct([
                                DayLabels.countTitle(heroTrip.daysCount),
                                DayLabels.countOf(TripStatus.stopCount(heroTrip), 'stop'),
                                if (heroTrip.hasCostEstimate)
                                  widget.repo.formatTripTotal(heroTrip),
                                heroTrip.destination,
                              ]),
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Colors.white.withValues(alpha: 0.9),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              ),
              const SizedBox(height: 16),
            ],

            // Filter Chips + Sort Icon (Image 7)
            Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final f in ['All', 'Upcoming', 'Planning', 'Past']) ...[
                          ChoiceChip(
                            label: Text(f),
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            labelPadding:
                                const EdgeInsets.symmetric(horizontal: 6),
                            selected: _selectedFilter == f,
                            onSelected: (_) =>
                                setState(() => _selectedFilter = f),
                            selectedColor: LakbayColors.tealDeep,
                            checkmarkColor: Colors.white,
                            backgroundColor: Colors.white,
                            visualDensity: VisualDensity.standard,
                            labelStyle: TextStyle(
                              color: _selectedFilter == f
                                  ? Colors.white
                                  : LakbayColors.tealDeep,
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(22),
                              side: const BorderSide(
                                color: LakbayColors.cardBorder,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Material(
                  color: Colors.white,
                  shape: const CircleBorder(),
                  child: IconButton(
                    tooltip: _sortAlphabetical ? 'Sort: Default' : 'Sort: A-Z',
                    onPressed: () =>
                        setState(() => _sortAlphabetical = !_sortAlphabetical),
                    icon: Icon(
                      Icons.swap_vert_rounded,
                      color: _sortAlphabetical
                          ? LakbayColors.primary
                          : LakbayColors.tealDeep,
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 14),

            if (filtered.isEmpty)
              Container(
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: LakbayColors.cardBorder),
                ),
                child: Column(
                  children: [
                    const Icon(
                      Icons.map_outlined,
                      size: 40,
                      color: LakbayColors.textSecondary,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _selectedFilter == 'All'
                          ? 'No saved trips yet'
                          : 'No ${_selectedFilter.toLowerCase()} trips yet',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Ask Lakbay+ in Chat to generate a Davao Region itinerary.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: LakbayColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: () => widget.repo.setActiveNavIndex(2),
                      style: FilledButton.styleFrom(
                        backgroundColor: LakbayColors.primary,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(140, 48),
                      ),
                      icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                      label: const Text('Plan a trip'),
                    ),
                  ],
                ),
              )
            else
              for (var i = 0; i < listTrips.length; i++)
                Builder(
                  builder: (_) {
                    final trip = listTrips[i];
                    return LakbayEntrance(
                      child: Dismissible(
                        key: ValueKey('trip-dismiss-${trip.id}'),
                        direction: DismissDirection.endToStart,
                        background: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          alignment: Alignment.centerRight,
                          decoration: BoxDecoration(
                            color: Colors.red.shade600,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.delete_outline_rounded,
                                color: Colors.white,
                              ),
                              SizedBox(width: 6),
                              Text(
                                'Remove',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        confirmDismiss: (_) => _confirmAndDeleteTrip(trip),
                        child: LakbayTapScale(
                          child: _TripListTile(
                            trip: trip,
                            repo: widget.repo,
                            onTap: () => Navigator.of(context).push(
                              LakbayMotion.route(
                                TripDetailScreen(repo: widget.repo, trip: trip),
                                context: context,
                              ),
                            ),
                            onDelete: () => _stageTripRemovalWithUndo(trip),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
      },
    );
  }

  Widget _buildSegmentTabButton({
    Key? key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      child: AnimatedContainer(
        duration: LakbayMotion.of(context, LakbayMotion.quick),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: selected ? LakbayColors.tealDeep : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: MinTapHeight(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: selected ? Colors.white : LakbayColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSavedPlacesSection(
    List<ExploreTrip> places, {
    required String query,
  }) {
    if (places.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: LakbayColors.cardBorder),
        ),
        child: Column(
          children: [
            const Icon(
              Icons.favorite_border_rounded,
              size: 40,
              color: LakbayColors.cocoaOrange,
            ),
            const SizedBox(height: 10),
            Text(
              query.isEmpty
                  ? 'No saved places yet'
                  : 'No saved places match "$query"',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 16,
                color: LakbayColors.tealDeep,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Tap the heart icon on any place in Discover to keep it handy here.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: LakbayColors.textSecondary,
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () {
                if (Navigator.canPop(context)) Navigator.of(context).pop();
                widget.repo.setActiveNavIndex(1);
              },
              style: FilledButton.styleFrom(
                backgroundColor: LakbayColors.primary,
                foregroundColor: Colors.white,
                minimumSize: const Size(140, 48),
              ),
              icon: const Icon(Icons.explore_outlined, size: 18),
              label: const Text('Browse Discover'),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        for (var i = 0; i < places.length; i++)
          Builder(
            builder: (_) {
              final place = places[i];
              final inTray = widget.repo.isInTripBuilder(place.id);
              final feeText = (place.estimatedCostPhp ?? 0) > 0
                  ? widget.repo.formatCurrencyAmount(place.estimatedCostPhp!)
                  : ((place.entranceFee ?? '').trim().isNotEmpty
                      ? place.entranceFee!
                      : null);
              final meta = [
                place.municipalityLabel,
                if (place.typicalVisitLabel != null) place.typicalVisitLabel!,
                ?feeText,
              ].join(' · ');

              return LakbayEntrance(
                child: LakbayTapScale(
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: LakbayColors.cardBorder),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => showDestinationOverviewSheet(
                        context,
                        place: place,
                        repo: widget.repo,
                        onAddToTrip: () {
                          widget.repo.toggleTripBuilderStop(place);
                          ScaffoldMessenger.of(context)
                            ..clearSnackBars()
                            ..showSnackBar(
                              SnackBar(
                                content: Text(
                                  widget.repo.isInTripBuilder(place.id)
                                      ? 'Added "${place.title}" to your picks.'
                                      : 'Removed "${place.title}" from your picks.',
                                ),
                              ),
                            );
                        },
                        onPlanWithAi: () {
                          widget.repo.planInChat(
                            'Help me plan a Davao Region trip including ${place.title}.',
                          );
                          if (Navigator.canPop(context)) {
                            Navigator.of(context).pop();
                          }
                          widget.repo.setActiveNavIndex(2);
                        },
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: LakbayNetworkOrAssetImage(
                                networkUrl: place.hasRemoteThumbnail
                                    ? place.thumbnailUrl
                                    : null,
                                assetPath: place.localAssetPath,
                                category: place.tag,
                                width: 58,
                                height: 58,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    place.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: 'FigGrotesk',
                                      fontWeight: FontWeight.w700,
                                      fontSize: 15,
                                      color: LakbayColors.tealDeep,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    meta,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: LakbayColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip:
                                  inTray ? 'In your picks' : 'Add to your picks',
                              onPressed: () {
                                widget.repo.toggleTripBuilderStop(place);
                              },
                              icon: Icon(
                                inTray
                                    ? Icons.check_circle_rounded
                                    : Icons.add_circle_outline_rounded,
                                color: inTray
                                    ? LakbayColors.primary
                                    : LakbayColors.tealDeep,
                              ),
                            ),
                            IconButton(
                              key: ValueKey('saved-place-heart-${place.id}'),
                              tooltip: 'Remove from Saved Places',
                              onPressed: () =>
                                  widget.repo.toggleBucketListTrip(place.id),
                              icon: const Icon(
                                Icons.favorite_rounded,
                                color: LakbayColors.cocoaOrange,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  void _stageTripRemovalWithUndo(ItineraryTrip trip) {
    widget.repo.removeSavedTripWithUndo(trip.id);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Removed "${trip.title}"'),
          backgroundColor: LakbayColors.tealDeep,
          duration: TravelRepository.undoWindow,
          action: SnackBarAction(
            label: 'Undo',
            textColor: LakbayColors.primaryLight,
            onPressed: () {
              widget.repo.undoRemoveSavedTrip(trip.id);
              if (mounted) setState(() {});
            },
          ),
        ),
      );
  }

  Future<bool> _confirmAndDeleteTrip(ItineraryTrip trip) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Remove trip?',
          style: TextStyle(
            fontFamily: 'FigGrotesk',
            fontWeight: FontWeight.w800,
            color: LakbayColors.tealDeep,
          ),
        ),
        content: Text(
          'Remove "${trip.title}" from your saved trips? This cannot be undone once synced.',
          style: const TextStyle(fontSize: 14, color: LakbayColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade600),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return false;
    final ok = await widget.repo.deleteSavedTrip(trip.id);
    if (!mounted) return false;
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'Removed "${trip.title}"'
                : 'Could not remove "${trip.title}". Please try again.',
          ),
          backgroundColor: ok ? LakbayColors.tealDeep : Colors.red.shade700,
        ),
      );
    return ok;
  }
}

/// A saved trip as a clean, borderless row: a 48x48 photo, the title, and one
/// line of "Status · Dates · Stops · Est. price". Only what the trip records is
/// shown: no dates reads "No dates", and no estimate leaves the price out.
class _TripListTile extends StatelessWidget {
  final ItineraryTrip trip;
  final TravelRepository repo;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  const _TripListTile({
    required this.trip,
    required this.repo,
    required this.onTap,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final status = TripStatus.labelOf(trip);
    final statusColor = switch (status) {
      'Completed' => LakbayColors.successGreen,
      'Ongoing' => LakbayColors.cocoaOrange,
      'Ended' || 'Archived' => LakbayColors.textMuted,
      _ => LakbayColors.primary,
    };
    final estimate = trip.hasCostEstimate ? repo.formatTripTotal(trip) : null;
    final stops = TripStatus.stopCount(trip);
    final rest = [
      TripStatus.datesLabel(trip.startDate, trip.endDate) ?? 'No dates',
      '$stops ${stops == 1 ? 'stop' : 'stops'}',
      if (estimate != null) 'Est. $estimate',
    ].join(' · ');

    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: LakbayColors.cardBorder.withValues(alpha: 0.6)),
          ),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: LakbayNetworkOrAssetImage(
                networkUrl: trip.remoteImageUrl,
                assetPath: trip.heroAsset,
                category: trip.vibeTag,
                width: 48,
                height: 48,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    trip.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      color: LakbayColors.tealDeep,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: status,
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: statusColor,
                          ),
                        ),
                        TextSpan(text: ' · $rest'),
                      ],
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: LakbayColors.textSecondary,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
            if (onDelete != null)
              IconButton(
                tooltip: 'Remove trip',
                visualDensity: VisualDensity.standard,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                onPressed: onDelete,
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  color: LakbayColors.textMuted,
                  size: 20,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
