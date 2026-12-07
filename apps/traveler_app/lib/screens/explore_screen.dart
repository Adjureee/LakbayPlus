import 'dart:async';
import 'package:flutter/material.dart';
import '../core/lakbay_motion.dart';
import '../core/plain_words.dart';
import '../models/travel_models.dart';
import '../services/location_service.dart';
import '../services/mapbox_service.dart';
import '../services/route_optimizer.dart';
import '../services/travel_repository.dart';
import '../theme/lakbay_theme.dart';
import '../widgets/explore/destination_overview_sheet.dart';
import '../widgets/explore/explore_map_split_view.dart';
import '../widgets/lakbay_destination_media.dart';
import '../widgets/lakbay_image.dart';
import '../widgets/notifications_sheet.dart';
import '../widgets/permissions/permission_prompt_modal.dart';
import 'trip_detail_screen.dart';
import '../widgets/min_tap_height.dart';
import '../core/day_labels.dart';

class ExploreScreen extends StatefulWidget {
  final TravelRepository repo;

  const ExploreScreen({super.key, required this.repo});

  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends State<ExploreScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _selectedFilter = 'All';
  bool _isMapView = false;
  ExploreTrip? _selectedMapTrip;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  static const List<String> _filters = [
    'All',
    'Top 5 for you',
    'Saved',
    'Davao City',
    'Samal',
    'Davao Oriental',
    'Davao del Norte',
    'Davao del Sur',
    'Davao de Oro',
    'Davao Occidental',
    'City Guides',
  ];

  List<int> _serverTop5DestIds = const [];
  String? _serverTop5Signature;
  int _serverTop5Seq = 0;
  // The signature of the request in flight. A request for other vibes must not
  // block a new one: its reply is discarded as stale, so nothing would refetch.
  String? _loadingTop5Signature;

  String _currentTop5Signature() {
    final vibes = widget.repo.selectedVibes.toList()..sort();
    final lat = widget.repo.originLat?.toStringAsFixed(3) ?? 'none';
    final lng = widget.repo.originLng?.toStringAsFixed(3) ?? 'none';
    return '${vibes.join(',')}|$lat,$lng|${widget.repo.preferredTravelMode}';
  }

  Future<void> _ensureServerTop5Loaded() async {
    final sig = _currentTop5Signature();
    if (_serverTop5Signature != sig) {
      _serverTop5DestIds = const [];
      _serverTop5Signature = sig;
    }
    if (_loadingTop5Signature == sig ||
        _serverTop5DestIds.isNotEmpty ||
        !widget.repo.isSignedIn ||
        widget.repo.authSession == null ||
        !widget.repo.apiCatalog.isConfigured) {
      return;
    }
    final seq = ++_serverTop5Seq;
    _loadingTop5Signature = sig;
    try {
      final res = await widget.repo.apiCatalog.fetchTopPlaces(
        widget.repo.authSession!.accessToken,
        interests: widget.repo.selectedVibes.toList(),
        originLat: widget.repo.originLat,
        originLng: widget.repo.originLng,
        travelMode: widget.repo.preferredTravelMode,
        limit: 5,
      );
      if (!mounted || seq != _serverTop5Seq || sig != _currentTop5Signature()) {
        return;
      }
      if (res != null && res.items.isNotEmpty) {
        setState(() {
          _serverTop5Signature = sig;
          _serverTop5DestIds = [
            for (final item in res.items) item.destinationId,
          ];
        });
      }
    } finally {
      if (seq == _serverTop5Seq) {
        _loadingTop5Signature = null;
      }
    }
  }

  void _toggleBucketListWithFeedback(ExploreTrip trip) {
    widget.repo.toggleBucketListTrip(trip.id);
    final saved = widget.repo.isTripInBucketList(trip.id);
    setState(() {});
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: LakbayColors.tealDeep,
          content: Text(
            saved
                ? 'Saved "${trip.title}" to Saved destinations'
                : 'Removed "${trip.title}" from Saved destinations',
          ),
          action: saved && _selectedFilter != 'Saved'
              ? SnackBarAction(
                  label: 'View',
                  textColor: LakbayColors.cocoaOrange,
                  onPressed: () {
                    if (mounted) {
                      setState(() {
                        _isMapView = false;
                        _selectedFilter = 'Saved';
                      });
                    }
                  },
                )
              : null,
        ),
      );
  }

  void _openExploreTrip(ExploreTrip explore) {
    showDestinationOverviewSheet(
      context,
      place: explore,
      repo: widget.repo,
      onAddToTrip: () {
        widget.repo.toggleTripBuilderStop(explore);
        setState(() {});
      },
      onPlanWithAi: () {
        widget.repo.planInChat(
          'Help me plan a Davao Region trip including ${explore.title}.',
        );
      },
      onOpenFullTrip: () {
        final detailedTrip = widget.repo.buildDetailedItineraryFromExplore(
          explore,
        );
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) =>
                TripDetailScreen(trip: detailedTrip, repo: widget.repo),
          ),
        );
      },
    );
  }

  void _openCityPlanSheet(String cityOrQuery) {
    final added = widget.repo.seedTripBuilderForPlace(cityOrQuery);
    if (added > 0) {
      setState(() {});
      _openMultiStopBuilderSheet(
        aiFallbackPrompt: 'Help me plan a trip to $cityOrQuery.',
      );
      return;
    }
    widget.repo.planInChat('Help me plan a trip to $cityOrQuery.');
  }

  void _setMapView(bool value) {
    if (!value && widget.repo.discoverMapFullScreen) {
      widget.repo.setDiscoverMapFullScreen(false);
    }
    setState(() {
      _isMapView = value;
      if (_isMapView &&
          _selectedMapTrip == null &&
          !widget.repo.hasUserLocation) {
        final list = _filteredMapTrips();
        if (list.isNotEmpty) _selectedMapTrip = list.first;
      }
    });
  }

  /// Row 1: the title and a List | Map toggle. Row 2: the search pill and one
  /// Filters chip. Everything else lives in the "All Filters" sheet, so the map
  /// keeps most of the screen.
  Widget _buildMobileHeader() {
    final filtered = _selectedFilter != 'All';
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Discover',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontWeight: FontWeight.w800,
                    fontSize: 26,
                    color: LakbayColors.tealDeep,
                  ),
                ),
              ),
              NotificationBellButton(repo: widget.repo),
              const SizedBox(width: 4),
              _ViewToggle(isMap: _isMapView, onChanged: _setMapView),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  onChanged: (v) => setState(() => _searchQuery = v.trim()),
                  decoration: InputDecoration(
                    hintText: 'Search Davao places...',
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      color: LakbayColors.primary,
                      size: 20,
                    ),
                    filled: true,
                    fillColor: Colors.white,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: const BorderSide(color: LakbayColors.cardBorder),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: const BorderSide(color: LakbayColors.cardBorder),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ActionChip(
                key: const ValueKey('filters-chip'),
                avatar: Icon(
                  Icons.tune_rounded,
                  size: 16,
                  color: filtered ? Colors.white : LakbayColors.tealDeep,
                ),
                label: Text(
                  filtered ? 'Filters · 1' : 'Filters',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                    color: filtered ? Colors.white : LakbayColors.tealDeep,
                  ),
                ),
                backgroundColor: filtered ? LakbayColors.tealDeep : Colors.white,
                side: const BorderSide(color: LakbayColors.cardBorder),
                materialTapTargetSize: MaterialTapTargetSize.padded,
                onPressed: _openAllFiltersSheet,
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// The one place the region and collection filters live.
  void _openAllFiltersSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'All Filters',
                      style: TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontWeight: FontWeight.w800,
                        fontSize: 18,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                  ),
                  if (_selectedFilter != 'All')
                    TextButton(
                      onPressed: () {
                        setState(() => _selectedFilter = 'All');
                        Navigator.of(ctx).pop();
                      },
                      child: const Text('Clear'),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final f in _filters)
                    ChoiceChip(
                      label: Text(f),
                      selected: _selectedFilter == f,
                      selectedColor: LakbayColors.primary,
                      backgroundColor: Colors.white,
                      labelStyle: TextStyle(
                        color: _selectedFilter == f
                            ? Colors.white
                            : LakbayColors.textPrimary,
                        fontWeight: FontWeight.w600,
                        fontSize: 12.5,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      onSelected: (_) {
                        setState(() => _selectedFilter = f);
                        if (f == 'Top 5 for you') {
                          unawaited(_ensureServerTop5Loaded());
                        }
                        Navigator.of(ctx).pop();
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The list view's intro line and the Top 5 shortcut, kept out of the header.
  Widget _buildListIntro() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
      child: Row(
        children: [
          const Expanded(
            child: Text(
              'Places across the Davao Region, with maps and local guides',
              style: TextStyle(fontSize: 12.5, color: LakbayColors.textSecondary),
            ),
          ),
          const SizedBox(width: 8),
          ActionChip(
            avatar: const Icon(
              Icons.auto_graph_rounded,
              size: 15,
              color: LakbayColors.primary,
            ),
            materialTapTargetSize: MaterialTapTargetSize.padded,
            label: const Text(
              'Top 5 for you',
              style: TextStyle(
                fontFamily: 'FigGrotesk',
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
            ),
            onPressed: _openTopPlacesSheet,
          ),
        ],
      ),
    );
  }

  void _openMultiStopBuilderSheet({String? aiFallbackPrompt}) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => _MultiStopPlanSheet(
        repo: widget.repo,
        aiFallbackPrompt: aiFallbackPrompt,
        onStopsChanged: () {
          if (mounted) setState(() {});
        },
        onTripBuilt: (built) {
          if (!mounted) return;
          setState(() {});
          final headline = built.optimizationSummary?.savingsHeadline;
          if (headline != null && headline.isNotEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  '$headline · ${built.optimizationSummary!.methodLabel}',
                ),
                backgroundColor: LakbayColors.tealDeep,
              ),
            );
          }
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => TripDetailScreen(
                trip: built,
                repo: widget.repo,
              ),
            ),
          );
        },
      ),
    );
  }

  /// Pull-to-refresh: reload the live catalog (and rates) in one smooth gesture.
  Future<void> _refreshCatalog() async {
    try {
      await widget.repo.syncCatalogWithApi();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Couldn't refresh. Showing the places already on your phone."),
        ),
      );
      return;
    }
    if (mounted) setState(() {});
  }

  void _openCityEncyclopediaSheet(CityDescription cityObj) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        maxChildSize: 0.92,
        minChildSize: 0.45,
        builder: (_, scrollCtrl) => ListView(
          controller: scrollCtrl,
          padding: const EdgeInsets.all(22),
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: LakbayColors.primaryLight,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.place_rounded,
                      color: LakbayColors.primary, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        cityObj.city,
                        style: const TextStyle(
                          fontFamily: 'FigGrotesk',
                          fontWeight: FontWeight.w700,
                          fontSize: 21,
                        ),
                      ),
                      Text(
                        cityObj.country,
                        style: const TextStyle(
                          fontSize: 13,
                          color: LakbayColors.tealAccent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                if (cityObj.wmoWeatherCode != null)
                  Image.asset(
                  'assets/png/weather/${cityObj.wmoWeatherCode}.png',
                  width: 32,
                  height: 32,
                  errorBuilder: (_, _, _) => const Icon(
                    Icons.wb_sunny_rounded,
                    color: LakbayColors.cocoaOrange,
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const Divider(height: 24),
            Text(
              cityObj.longDescription ?? cityObj.description,
              style: const TextStyle(
                fontSize: 14.5,
                height: 1.55,
                color: LakbayColors.textPrimary,
              ),
            ),
            const SizedBox(height: 22),
            ElevatedButton.icon(
              onPressed: () {
                Navigator.of(ctx).pop();
                _openCityPlanSheet(cityObj.city);
              },
              icon: const Icon(Icons.route_rounded),
              label: Text('Plan Trip · ${cityObj.city}'),
            ),
          ],
        ),
      ),
    );
  }

  static String _titleCaseTag(String? raw, {String fallback = 'Place'}) {
    final cleaned = (raw ?? '').trim();
    if (cleaned.isEmpty) return fallback;
    return cleaned
        .split(RegExp(r'[_\s-]+'))
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.length > 1 ? w.substring(1).toLowerCase() : ''}')
        .join(' ');
  }

  static bool _hasVisualPhoto(ExploreTrip trip) =>
      trip.hasRemoteThumbnail || trip.localAssetPath.trim().isNotEmpty;

  List<ExploreTrip> _filteredMapTrips() {
    if (_selectedFilter == 'Top 5 for you') {
      final currentSig = _currentTop5Signature();
      final hasFreshServer =
          _serverTop5DestIds.isNotEmpty && _serverTop5Signature == currentSig;
      List<ExploreTrip> top5;
      if (hasFreshServer) {
        final byApiId = {
          for (final t in widget.repo.allTrips)
            if (t.apiDestinationId != null) t.apiDestinationId!: t,
        };
        final ranked = [
          for (final id in _serverTop5DestIds)
            if (byApiId.containsKey(id)) byApiId[id]!,
        ];
        top5 = ranked.isNotEmpty ? ranked : widget.repo.localTop5ExploreTrips();
      } else {
        top5 = widget.repo.localTop5ExploreTrips();
      }
      if (_searchQuery.isEmpty) return top5;
      final q = _searchQuery.toLowerCase();
      return top5
          .where(
            (t) =>
                t.title.toLowerCase().contains(q) ||
                t.regionName.toLowerCase().contains(q),
          )
          .toList();
    }
    final filtered = widget.repo.allTrips.where((t) {
      if (_searchQuery.isNotEmpty &&
          !t.title.toLowerCase().contains(_searchQuery.toLowerCase()) &&
          !t.regionName.toLowerCase().contains(_searchQuery.toLowerCase())) {
        return false;
      }
      if (_selectedFilter == 'Saved') {
        if (!widget.repo.isTripInBucketList(t.id)) return false;
      } else if (_selectedFilter != 'All' && _selectedFilter != 'City Guides') {
        return t.regionName
                .toLowerCase()
                .contains(_selectedFilter.toLowerCase()) ||
            t.title.toLowerCase().contains(_selectedFilter.toLowerCase());
      }
      return true;
    }).toList();
    if (widget.repo.hasUserLocation) {
      filtered.sort(
        (a, b) => widget.repo
            .distanceKmFromUser(a.lat, a.lng)
            .compareTo(widget.repo.distanceKmFromUser(b.lat, b.lng)),
      );
    } else if (_selectedFilter == 'All' && _searchQuery.isEmpty) {
      filtered.sort(
        (a, b) => (_hasVisualPhoto(a) ? 0 : 1)
            .compareTo(_hasVisualPhoto(b) ? 0 : 1),
      );
    }
    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    final heroTrip = widget.repo.heroTrip;
    final sections = widget.repo.discoverySections;

    return ListenableBuilder(
      listenable: widget.repo,
      builder: (context, _) {
        final top5Sig = _currentTop5Signature();
        if (_selectedFilter == 'Top 5 for you' &&
            _serverTop5Signature != top5Sig) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_ensureServerTop5Loaded());
          });
        }
        final isMobileViewport = MediaQuery.sizeOf(context).width < 960;
        final isMobileMap = _isMapView && isMobileViewport;
        final fullScreenMap =
            _isMapView && widget.repo.discoverMapFullScreen;
        return Scaffold(
          backgroundColor: LakbayColors.canvasBg,
          body: SafeArea(
            top: !isMobileMap,
            bottom: !isMobileMap,
            child: Column(
              children: [
                // Header + Search Bar + Region Pills + Mapbox Toggle.
                // In mobile Map View, collapse the static 2-row header into the
                // map's single floating frosted search bar so the map starts edge-to-edge.
                if (!fullScreenMap && !isMobileMap)
                  Builder(
              builder: (context) {
                // Phones in list view: compact two-row header.
                if (isMobileViewport) {
                  return _buildMobileHeader();
                }
                final compactMapHeader =
                    _isMapView && MediaQuery.sizeOf(context).width < 960;
                return Padding(
                  padding: EdgeInsets.fromLTRB(
                    compactMapHeader ? 14 : 20,
                    compactMapHeader ? 8 : 14,
                    compactMapHeader ? 14 : 20,
                    compactMapHeader ? 6 : 8,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!compactMapHeader) ...[
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'Discover',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: 'FigGrotesk',
                                  fontWeight: FontWeight.w800,
                                  fontSize: 28,
                                  color: LakbayColors.tealDeep,
                                ),
                              ),
                            ),
                            NotificationBellButton(repo: widget.repo),
                            const SizedBox(width: 6),
                            FilledButton.tonalIcon(
                              onPressed: () {
                                setState(() {
                                  _isMapView = !_isMapView;
                                  if (_isMapView &&
                                      _selectedMapTrip == null &&
                                      !widget.repo.hasUserLocation) {
                                    final list = _filteredMapTrips();
                                    if (list.isNotEmpty) {
                                      _selectedMapTrip = list.first;
                                    }
                                  }
                                });
                              },
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                visualDensity: VisualDensity.standard,
                                backgroundColor: _isMapView
                                    ? LakbayColors.tealDeep
                                    : LakbayColors.primaryLight,
                                foregroundColor: _isMapView
                                    ? Colors.white
                                    : LakbayColors.primaryDark,
                              ),
                              icon: Icon(
                                _isMapView
                                    ? Icons.view_agenda_rounded
                                    : Icons.map_rounded,
                                size: 16,
                              ),
                              label: Text(
                                _isMapView ? 'List View' : PlainWords.map,
                                style: const TextStyle(
                                  fontFamily: 'FigGrotesk',
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'Places across the Davao Region, with maps and local guides',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: LakbayColors.textSecondary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            ActionChip(
                              avatar: const Icon(
                                Icons.auto_graph_rounded,
                                size: 15,
                                color: LakbayColors.primary,
                              ),
                              visualDensity: VisualDensity.standard,
                              label: const Text(
                                'Top 5 for you',
                                style: TextStyle(
                                  fontFamily: 'FigGrotesk',
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                              onPressed: _openTopPlacesSheet,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                      ],
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _searchController,
                              onChanged: (v) =>
                                  setState(() => _searchQuery = v.trim()),
                              decoration: InputDecoration(
                                hintText: compactMapHeader
                                    ? 'Search Davao places...'
                                    : 'Search Samal, Mati, Buda, Tagum, Mt. Apo, or falls...',
                                prefixIcon: const Icon(
                                  Icons.search_rounded,
                                  color: LakbayColors.primary,
                                  size: 20,
                                ),
                                filled: true,
                                fillColor: Colors.white,
                                isDense: compactMapHeader,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: compactMapHeader ? 9 : 11,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(24),
                                  borderSide: const BorderSide(
                                    color: LakbayColors.cardBorder,
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(24),
                                  borderSide: const BorderSide(
                                    color: LakbayColors.cardBorder,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (compactMapHeader) ...[
                            const SizedBox(width: 8),
                            FilledButton.tonalIcon(
                              onPressed: () =>
                                  setState(() => _isMapView = false),
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 8,
                                ),
                                visualDensity: VisualDensity.standard,
                                backgroundColor: LakbayColors.tealDeep,
                                foregroundColor: Colors.white,
                              ),
                              icon: const Icon(
                                Icons.view_agenda_rounded,
                                size: 15,
                              ),
                              label: const Text(
                                'List View',
                                style: TextStyle(
                                  fontFamily: 'FigGrotesk',
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      SizedBox(height: compactMapHeader ? 6 : 10),
                      SizedBox(
                        height: 36,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _filters.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (context, index) {
                            final f = _filters[index];
                            final selected = _selectedFilter == f;
                            return ChoiceChip(
                              label: Text(f),
                              selected: selected,
                              selectedColor: LakbayColors.primary,
                              backgroundColor: Colors.white,
                              labelStyle: TextStyle(
                                color: selected
                                    ? Colors.white
                                    : LakbayColors.textPrimary,
                                fontWeight: FontWeight.w600,
                                fontSize: 12.5,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                              ),
                              onSelected: (_) {
                                setState(() => _selectedFilter = f);
                                if (f == 'Top 5 for you') {
                                  unawaited(_ensureServerTop5Loaded());
                                }
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),

            Expanded(
              child: AnimatedSwitcher(
                duration: LakbayMotion.of(context, LakbayMotion.standard),
                child: _isMapView
                    ? KeyedSubtree(
                        key: const ValueKey('discover-map'),
                        child: _buildInteractiveMapboxExplorer(),
                      )
                    : RefreshIndicator(
                        key: const ValueKey('discover-list'),
                        onRefresh: _refreshCatalog,
                      color: LakbayColors.primary,
                      backgroundColor: Colors.white,
                      displacement: 48,
                      child: CustomScrollView(
                      // Always scrollable, so a short list can still be pulled down to refresh.
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      slivers: [
                        if (MediaQuery.sizeOf(context).width < 960)
                          SliverToBoxAdapter(child: _buildListIntro()),
                        if (_searchQuery.isEmpty &&
                            _selectedFilter == 'All' &&
                            heroTrip != null)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 20, vertical: 10),
                              child: _buildHeroCard(heroTrip),
                            ),
                          ),
                        if (_searchQuery.isEmpty &&
                            _selectedFilter == 'All' &&
                            widget.repo.suggestedRoutes.isNotEmpty)
                          SliverToBoxAdapter(
                            child: _buildSuggestedRoutesShelf(),
                          ),
                        if (_searchQuery.isNotEmpty)
                          _buildSearchResultsSliver()
                        else if (_selectedFilter == 'City Guides')
                          _buildCityGuidesSliver()
                        else ...[
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                            sliver: SliverGrid(
                              gridDelegate:
                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                mainAxisSpacing: 12,
                                crossAxisSpacing: 12,
                                childAspectRatio: 0.74,
                              ),
                              delegate: SliverChildBuilderDelegate(
                                (context, idx) {
                                  final trip = _filteredMapTrips()[idx];
                                  final inTray =
                                      widget.repo.isInTripBuilder(trip.id);
                                  final isBucketed =
                                      widget.repo.isTripInBucketList(trip.id);
                                  return LakbayTapScale(
                                    child: GestureDetector(
                                      onTap: () => _openExploreTrip(trip),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(20),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black
                                                .withValues(alpha: 0.08),
                                            blurRadius: 10,
                                            offset: const Offset(0, 4),
                                          ),
                                        ],
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          LakbayDestinationMedia(
                                            posterUrl: trip.hasRemoteThumbnail
                                                ? trip.thumbnailUrl
                                                : null,
                                            assetPath: trip.localAssetPath,
                                            mediaUrl: trip.mediaUrl,
                                            mediaType: trip.mediaType,
                                            mediaDurationSeconds:
                                                trip.mediaDurationSeconds,
                                            category: trip.tag,
                                          ),
                                          Container(
                                            decoration: const BoxDecoration(
                                              gradient: LinearGradient(
                                                colors: [
                                                  Color(0x11000000),
                                                  Color(0xD9071E26),
                                                ],
                                                begin: Alignment.topCenter,
                                                end: Alignment.bottomCenter,
                                              ),
                                            ),
                                          ),
                                          Positioned(
                                            top: 10,
                                            left: 10,
                                            right: 10,
                                            child: Row(
                                              mainAxisAlignment:
                                                  MainAxisAlignment
                                                      .spaceBetween,
                                              children: [
                                                Flexible(
                                                  child: Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 9,
                                                      vertical: 4,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: LakbayColors
                                                          .primaryLight,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              14),
                                                    ),
                                                    child: Text(
                                                      _titleCaseTag(trip.tag),
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: LakbayColors
                                                            .primaryDark,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Material(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.42),
                                                  shape: const CircleBorder(),
                                                  clipBehavior: Clip.antiAlias,
                                                  child: InkWell(
                                                    key: ValueKey(
                                                      'discover-grid-heart-${trip.id}',
                                                    ),
                                                    onTap: () =>
                                                        _toggleBucketListWithFeedback(
                                                            trip),
                                                    child: Padding(
                                                      padding:
                                                          const EdgeInsets.all(
                                                              6),
                                                      child: Icon(
                                                        isBucketed
                                                            ? Icons
                                                                .favorite_rounded
                                                            : Icons
                                                                .favorite_border_rounded,
                                                        size: 16,
                                                        color: isBucketed
                                                            ? LakbayColors
                                                                .cocoaOrange
                                                            : Colors.white,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          Positioned(
                                            left: 10,
                                            right: 10,
                                            bottom: 10,
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  trip.title,
                                                  maxLines: 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontFamily: 'FigGrotesk',
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.w700,
                                                    color: Colors.white,
                                                    height: 1.15,
                                                  ),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  trip.municipalityLabel,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    color: Colors.white70,
                                                  ),
                                                ),
                                                if (trip.typicalVisitLabel !=
                                                    null) ...[
                                                  const SizedBox(height: 2),
                                                  Row(
                                                    children: [
                                                      const Icon(
                                                        Icons.schedule_rounded,
                                                        size: 11.5,
                                                        color: Colors.white70,
                                                      ),
                                                      const SizedBox(width: 4),
                                                      Expanded(
                                                        child: Text(
                                                          trip
                                                              .typicalVisitLabel!,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 10.5,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                            color:
                                                                Colors.white70,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ],
                                                const SizedBox(height: 6),
                                                SizedBox(
                                                  width: double.infinity,
                                                  child: InkWell(
                                                    onTap: () => setState(
                                                      () => widget.repo
                                                          .toggleTripBuilderStop(
                                                              trip),
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            12),
                                                    child: Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                        horizontal: 8,
                                                        vertical: 5,
                                                      ),
                                                      decoration: BoxDecoration(
                                                        color: inTray
                                                            ? LakbayColors
                                                                .primary
                                                            : Colors.white
                                                                .withValues(
                                                                    alpha: 0.92),
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(12),
                                                      ),
                                                      child: Text(
                                                        inTray
                                                            ? '✓ In trip'
                                                            : '＋ Add to trip',
                                                        textAlign:
                                                            TextAlign.center,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          fontSize: 11.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color: inTray
                                                              ? Colors.white
                                                              : LakbayColors
                                                                  .tealDeep,
                                                        ),
                                                      ),
                                                    ),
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
                                childCount: (_selectedFilter == 'Saved' ||
                                        _selectedFilter == 'Top 5 for you')
                                    ? _filteredMapTrips().length
                                    : _filteredMapTrips().take(6).length,
                              ),
                            ),
                          ),
                          for (final section in sections)
                            if (_matchesSectionFilter(section))
                              SliverToBoxAdapter(
                                child: _buildDiscoverySectionCarousel(section),
                              ),
                          if (widget.repo.allTrips
                                  .any((p) => p.municipalityLabel.trim().isNotEmpty) ||
                              widget.repo.cityDescriptions.isNotEmpty) ...[
                            SliverToBoxAdapter(
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(20, 18, 20, 8),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Expanded(
                                      child: Text(
                                        'Davao Region Encyclopedia',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontFamily: 'FigGrotesk',
                                          fontWeight: FontWeight.w700,
                                          fontSize: 19,
                                          color: LakbayColors.tealDeep,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    TextButton(
                                      onPressed: () => setState(
                                          () => _selectedFilter = 'City Guides'),
                                      child: Text(
                                        'All ${widget.repo.cityDescriptions.isNotEmpty ? widget.repo.cityDescriptions.length : ''} →'
                                            .replaceAll('  ', ' '),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            _buildCityGuidesSliver(limit: 8),
                          ],
                        ],
                      ],
                    ),
                    ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar:
          (fullScreenMap || widget.repo.tripBuilderStops.isEmpty)
              ? null
              : SafeArea(
              child: Container(
                margin: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: BoxDecoration(
                  color: LakbayColors.tealDeep,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: LakbayColors.tealDeep.withValues(alpha: 0.28),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: LakbayColors.primary,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            '${widget.repo.tripBuilderStops.length}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '${widget.repo.tripBuilderStops.length} ${widget.repo.tripBuilderStops.length == 1 ? 'place' : 'places'} selected · Plan trip',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () =>
                              setState(() => widget.repo.clearTripBuilder()),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, 48),
                          ),
                          child: const Text(
                            'Clear',
                            style: TextStyle(color: Colors.white70),
                          ),
                        ),
                        ElevatedButton(
                          onPressed: _openMultiStopBuilderSheet,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: LakbayColors.primary,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                          ),
                          child: const Text('Plan trip'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 30,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: widget.repo.tripBuilderStops.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 6),
                        itemBuilder: (_, i) {
                          final stop = widget.repo.tripBuilderStops[i];
                          final shortName = stop.title.split('—').first.trim();
                          return Container(
                            padding: const EdgeInsets.fromLTRB(4, 3, 6, 3),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.16),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: LakbayNetworkOrAssetImage(
                                    networkUrl: stop.hasRemoteThumbnail
                                        ? stop.thumbnailUrl
                                        : null,
                                    assetPath: stop.localAssetPath,
                                    category: stop.tag,
                                    width: 22,
                                    height: 22,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 130,
                                  ),
                                  child: Text(
                                    '${i + 1}. $shortName',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Tooltip(
                                  message: 'Remove $shortName from tray',
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(8),
                                    onTap: () => setState(
                                      () => widget.repo
                                          .removeTripBuilderStop(stop.id),
                                    ),
                                    child: const Padding(
                                      padding: EdgeInsets.all(2),
                                      child: Icon(
                                        Icons.close_rounded,
                                        size: 13,
                                        color: Colors.white70,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
        );
      },
    );
  }

  Widget _buildInteractiveMapboxExplorer() {
    final trips = _filteredMapTrips();
    return ExploreMapSplitView(
      repo: widget.repo,
      places: trips,
      selectedPlace: _selectedMapTrip,
      onSelectPlace: (place) => setState(() => _selectedMapTrip = place),
      onOpenPlace: _openExploreTrip,
      onToggleSavePlace: _toggleBucketListWithFeedback,
      showTop5Active: _selectedFilter == 'Top 5 for you',
      onToggleTop5: () {
        final next =
            _selectedFilter == 'Top 5 for you' ? 'All' : 'Top 5 for you';
        setState(() {
          _selectedFilter = next;
          _selectedMapTrip = null;
        });
        if (next == 'Top 5 for you') {
          unawaited(_ensureServerTop5Loaded());
        }
      },
      savedOnlyActive: _selectedFilter == 'Saved',
      onToggleSavedOnly: () {
        setState(() {
          _selectedFilter = _selectedFilter == 'Saved' ? 'All' : 'Saved';
          _selectedMapTrip = null;
        });
      },
      isFullScreen: widget.repo.discoverMapFullScreen,
      onToggleFullScreen: () => widget.repo
          .setDiscoverMapFullScreen(!widget.repo.discoverMapFullScreen),
      searchController: _searchController,
      onSearchChanged: (q) => setState(() => _searchQuery = q.trim()),
      onSwitchToList: () => _setMapView(false),
      onOpenFilters: _openAllFiltersSheet,
      activeFilterCount: _selectedFilter == 'All' ? 0 : 1,
    );
  }

  bool _matchesSectionFilter(DiscoverySection section) {
    if (_selectedFilter == 'Top 5 for you') return false;
    if (_selectedFilter == 'All') return true;
    if (_selectedFilter == 'Saved') {
      return widget.repo
          .tripsForSection(section)
          .any((t) => widget.repo.isTripInBucketList(t.id));
    }
    final lowerFilter = _selectedFilter.toLowerCase();
    return section.id.toLowerCase().contains(lowerFilter) ||
        section.title.toLowerCase().contains(lowerFilter);
  }

  bool _matchesActiveSuggestedRoute(List<ExploreTrip> places) {
    final activeStops = widget.repo.tripBuilderStops;
    if (places.isEmpty || activeStops.length != places.length) return false;
    for (var i = 0; i < places.length; i++) {
      if (activeStops[i].id != places[i].id) return false;
    }
    return true;
  }

  Widget _buildSuggestedRouteCollage(List<ExploreTrip> places) {
    final thumbs = places.take(3).toList();
    if (thumbs.isEmpty) {
      return Container(
        color: LakbayColors.tealWash,
        alignment: Alignment.center,
        child: const Icon(
          Icons.route_rounded,
          color: LakbayColors.primary,
          size: 28,
        ),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < thumbs.length; i++) ...[
          if (i > 0) const SizedBox(width: 2),
          Expanded(
            child: LakbayNetworkOrAssetImage(
              networkUrl:
                  thumbs[i].hasRemoteThumbnail ? thumbs[i].thumbnailUrl : null,
              assetPath: thumbs[i].localAssetPath,
              category: thumbs[i].tag,
              fit: BoxFit.cover,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSuggestedRoutesShelf() {
    // Only routes whose places are in the catalog right now; a route that
    // loads nothing would be a dead card.
    final routes = widget.repo.suggestedRoutes
        .where(
          (r) => r.destinationIds.any((id) => widget.repo.getTripById(id) != null),
        )
        .toList();
    if (routes.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Suggested routes',
                  style: TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontWeight: FontWeight.w700,
                    fontSize: 20,
                    color: LakbayColors.tealDeep,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Curated Davao combos — tap to load stops, tap again to customize',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: LakbayColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            // About 70 px of each card is text; it grows with the phone's text size so
            // the card's bottom row is not cut off when the text is turned up.
            height: 214 + MediaQuery.textScalerOf(context).scale(70) - 70,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              scrollDirection: Axis.horizontal,
              itemCount: routes.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final route = routes[index];
                final places = route.destinationIds
                    .map(widget.repo.getTripById)
                    .whereType<ExploreTrip>()
                    .toList();
                final firstPlace = places.firstOrNull;
                final isActive = _matchesActiveSuggestedRoute(places);
                // Straight-line distance from where the traveler is starting;
                // road distances come with the real routing work.
                final awayKm = (firstPlace != null &&
                        widget.repo.originLat != null &&
                        widget.repo.originLng != null)
                    ? MapboxService.haversineKm(
                        widget.repo.originLat!,
                        widget.repo.originLng!,
                        firstPlace.lat,
                        firstPlace.lng,
                      )
                    : null;
                final chainPreview = places
                    .take(3)
                    .map((p) => p.title.split('—').first.trim())
                    .join(' → ');
                final overflowStops =
                    places.length > 3 ? ' +${places.length - 3}' : '';
                return Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  child: InkWell(
                    onTap: () {
                      if (isActive) {
                        _openMultiStopBuilderSheet();
                        return;
                      }
                      final loaded = widget.repo.applySuggestedRoute(route);
                      setState(() {});
                      final missing = route.destinationIds.length - loaded;
                      final messenger = ScaffoldMessenger.of(context);
                      messenger.hideCurrentSnackBar();
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(
                            missing > 0
                                ? 'Loaded $loaded of ${DayLabels.countOf(route.destinationIds.length, 'place')} from "${route.title}" ($missing not in the catalog right now).'
                                : 'Loaded ${DayLabels.countOf(loaded, 'place')} from "${route.title}".',
                          ),
                          backgroundColor: LakbayColors.tealDeep,
                          action: SnackBarAction(
                            label: 'Open planner',
                            textColor: LakbayColors.primaryLight,
                            onPressed: _openMultiStopBuilderSheet,
                          ),
                        ),
                      );
                    },
                    borderRadius: BorderRadius.circular(18),
                    child: Container(
                      width: 280,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: isActive
                              ? LakbayColors.primary
                              : LakbayColors.cardBorder,
                          width: isActive ? 1.8 : 1.0,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ClipRRect(
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(17),
                            ),
                            child: SizedBox(
                              height: 82,
                              width: double.infinity,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  _buildSuggestedRouteCollage(places),
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Colors.black.withValues(alpha: 0.25),
                                          Colors.transparent,
                                          Colors.black.withValues(alpha: 0.18),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: 8,
                                    left: 8,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color:
                                            Colors.white.withValues(alpha: 0.94),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        route.suggestedDays == null
                                            ? DayLabels.countOf(places.length, 'place')
                                            : '${DayLabels.countOf(places.length, 'place')} · ~${route.suggestedDays}d',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: LakbayColors.tealDeep,
                                        ),
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: 8,
                                    right: 8,
                                    child: isActive
                                        ? Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: LakbayColors.primary,
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                            ),
                                            child: const Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.check_rounded,
                                                  size: 12,
                                                  color: Colors.white,
                                                ),
                                                SizedBox(width: 3),
                                                Text(
                                                  'In tray',
                                                  style: TextStyle(
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: Colors.white,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          )
                                        : Container(
                                            padding: const EdgeInsets.all(5),
                                            decoration: BoxDecoration(
                                              color: Colors.white
                                                  .withValues(alpha: 0.92),
                                              shape: BoxShape.circle,
                                            ),
                                            child: const Icon(
                                              Icons.route_rounded,
                                              size: 14,
                                              color: LakbayColors.primary,
                                            ),
                                          ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    route.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: 'FigGrotesk',
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13.5,
                                      color: LakbayColors.tealDeep,
                                      height: 1.2,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      const Icon(
                                        Icons.place_outlined,
                                        size: 13,
                                        color: LakbayColors.textMuted,
                                      ),
                                      const SizedBox(width: 4),
                                      Expanded(
                                        child: Text(
                                          '$chainPreview$overflowStops',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            color: LakbayColors.textSecondary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const Spacer(),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          firstPlace == null
                                              ? 'Ready to customize'
                                              : awayKm == null
                                                  ? 'From ${firstPlace.municipalityLabel}'
                                                  : '~${awayKm.round()} km to 1st stop',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: LakbayColors.textSecondary,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 9,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isActive
                                              ? LakbayColors.primary
                                              : LakbayColors.primaryLight,
                                          borderRadius:
                                              BorderRadius.circular(10),
                                        ),
                                        child: Text(
                                          isActive
                                              ? 'Open planner →'
                                              : 'Use route',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                            color: isActive
                                                ? Colors.white
                                                : LakbayColors.primaryDark,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroCard(ExploreTrip trip) {
    final isBucketed = widget.repo.isTripInBucketList(trip.id);
    final inTray = widget.repo.isInTripBuilder(trip.id);
    return InkWell(
      onTap: () => _openExploreTrip(trip),
      borderRadius: BorderRadius.circular(24),
      child: Container(
        height: 235,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: LakbayColors.tealDeep.withValues(alpha: 0.16),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            LakbayDestinationMedia(
              posterUrl: trip.hasRemoteThumbnail ? trip.thumbnailUrl : null,
              assetPath: trip.localAssetPath,
              mediaUrl: trip.mediaUrl,
              mediaType: trip.mediaType,
              mediaDurationSeconds: trip.mediaDurationSeconds,
              category: trip.tag,
            ),
            Container(
              decoration: const BoxDecoration(
                gradient: LakbayColors.darkOverlayGradient,
              ),
            ),
            Positioned(
              top: 14,
              left: 14,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  gradient: LakbayColors.brandGradient,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '★ ${_titleCaseTag(trip.tag, fallback: "DAVAO SIGNATURE")}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
            ),
            Positioned(
              top: 10,
              right: 10,
              child: IconButton.filled(
                tooltip: isBucketed
                    ? 'Remove from Saved destinations'
                    : 'Save to Saved destinations',
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black.withValues(alpha: 0.35),
                ),
                onPressed: () => _toggleBucketListWithFeedback(trip),
                icon: Icon(
                  isBucketed
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  color: isBucketed ? LakbayColors.cocoaOrange : Colors.white,
                ),
              ),
            ),
            Positioned(
              left: 18,
              right: 18,
              bottom: 18,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    trip.title,
                    style: const TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontWeight: FontWeight.w700,
                      fontSize: 22,
                      color: Colors.white,
                      height: 1.15,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    [
                      trip.municipalityLabel,
                      if (trip.typicalVisitLabel != null)
                        trip.typicalVisitLabel!,
                    ].join(' • '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.9),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      InkWell(
                        onTap: () => setState(
                          () => widget.repo.toggleTripBuilderStop(trip),
                        ),
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: inTray ? LakbayColors.primary : Colors.white,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            inTray ? '✓ In trip' : '＋ Add to trip',
                            style: TextStyle(
                              fontFamily: 'FigGrotesk',
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                              color:
                                  inTray ? Colors.white : LakbayColors.tealDeep,
                            ),
                          ),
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
    );
  }

  Widget _buildDiscoverySectionCarousel(DiscoverySection section) {
    final allTrips = widget.repo.tripsForSection(section);
    final trips = _selectedFilter == 'Saved'
        ? allTrips.where((t) => widget.repo.isTripInBucketList(t.id)).toList()
        : allTrips;
    if (trips.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  section.title,
                  style: const TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontWeight: FontWeight.w700,
                    fontSize: 21,
                    color: LakbayColors.tealDeep,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  section.subtitle,
                  style: const TextStyle(
                    fontSize: 13,
                    color: LakbayColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 262,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              scrollDirection: Axis.horizontal,
              itemCount: trips.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) {
                final trip = trips[index];
                final isBucketed = widget.repo.isTripInBucketList(trip.id);
                return LakbayTapScale(
                  child: InkWell(
                    onTap: () => _openExploreTrip(trip),
                    borderRadius: BorderRadius.circular(20),
                  child: Container(
                    width: 210,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: LakbayColors.cardBorder),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              LakbayDestinationMedia(
                                posterUrl: trip.hasRemoteThumbnail
                                    ? trip.thumbnailUrl
                                    : null,
                                assetPath: trip.localAssetPath,
                                mediaUrl: trip.mediaUrl,
                                mediaType: trip.mediaType,
                                mediaDurationSeconds:
                                    trip.mediaDurationSeconds,
                                category: trip.tag,
                              ),
                              Positioned(
                                top: 8,
                                left: 8,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.6),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Text(
                                    _titleCaseTag(trip.tag),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                top: 4,
                                right: 4,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: widget.repo.isInTripBuilder(trip.id)
                                          ? 'Remove from your picks'
                                          : 'Add to your picks',
                                      style: IconButton.styleFrom(
                                        backgroundColor: widget.repo
                                                .isInTripBuilder(trip.id)
                                            ? LakbayColors.primary
                                            : Colors.black.withValues(alpha: 0.45),
                                        padding: EdgeInsets.zero,
                                        minimumSize: const Size(48, 48),
                                      ),
                                      onPressed: () {
                                        widget.repo.toggleTripBuilderStop(trip);
                                        setState(() {});
                                      },
                                      icon: Icon(
                                        widget.repo.isInTripBuilder(trip.id)
                                            ? Icons.check_rounded
                                            : Icons.add_rounded,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                                    ),
                                    const SizedBox(width: 2),
                                    IconButton(
                                      tooltip: isBucketed
                                          ? 'Remove from Saved destinations'
                                          : 'Save to Saved destinations',
                                      onPressed: () =>
                                          _toggleBucketListWithFeedback(trip),
                                      icon: Icon(
                                        isBucketed
                                            ? Icons.favorite_rounded
                                            : Icons.favorite_border_rounded,
                                        color: isBucketed
                                            ? LakbayColors.cocoaOrange
                                            : Colors.white,
                                        size: 20,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                trip.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontFamily: 'FigGrotesk',
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14.5,
                                  height: 1.2,
                                ),
                              ),
                              if (trip.typicalVisitLabel != null) ...[
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.schedule_rounded,
                                      size: 12,
                                      color: LakbayColors.textSecondary,
                                    ),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(
                                        trip.typicalVisitLabel!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: LakbayColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      trip.municipalityLabel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: LakbayColors.textSecondary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  InkWell(
                                    onTap: () => setState(
                                      () => widget.repo
                                          .toggleTripBuilderStop(trip),
                                    ),
                                    borderRadius: BorderRadius.circular(12),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: widget.repo
                                                .isInTripBuilder(trip.id)
                                            ? LakbayColors.primary
                                            : LakbayColors.primaryLight,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        widget.repo.isInTripBuilder(trip.id)
                                            ? '✓ Added'
                                            : '＋ Add',
                                        style: TextStyle(
                                          fontFamily: 'FigGrotesk',
                                          fontWeight: FontWeight.w700,
                                          fontSize: 11.5,
                                          color: widget.repo
                                                  .isInTripBuilder(trip.id)
                                              ? Colors.white
                                              : LakbayColors.primaryDark,
                                        ),
                                      ),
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
                ),
              );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchResultsSliver() {
    final lower = _searchQuery.toLowerCase();
    final matchedTrips = widget.repo.allTrips
        .where((t) =>
            t.title.toLowerCase().contains(lower) ||
            t.regionName.toLowerCase().contains(lower))
        .toList();

    final matchedCities = widget.repo.cityDescriptions
        .where((c) =>
            c.city.toLowerCase().contains(lower) ||
            c.country.toLowerCase().contains(lower))
        .toList();

    if (matchedTrips.isEmpty && matchedCities.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            children: [
              const Icon(Icons.travel_explore_rounded,
                  size: 48, color: LakbayColors.primary),
              const SizedBox(height: 12),
              Text(
                'Generate a custom "$_searchQuery" Davao trip?',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                ),
              ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                onPressed: () => _openCityPlanSheet(_searchQuery),
                icon: const Icon(Icons.route_rounded),
                label: Text('Plan a trip to $_searchQuery'),
              ),
            ],
          ),
        ),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      sliver: SliverList.separated(
        itemCount: matchedTrips.length + matchedCities.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          if (index < matchedTrips.length) {
            final trip = matchedTrips[index];
            return ListTile(
              onTap: () => _openExploreTrip(trip),
              tileColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: LakbayColors.cardBorder),
              ),
              contentPadding: const EdgeInsets.all(10),
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: LakbayNetworkOrAssetImage(
                  networkUrl: trip.hasRemoteThumbnail ? trip.thumbnailUrl : null,
                  assetPath: trip.localAssetPath,
 category: trip.tag,
                  width: 64,
                  height: 64,
                ),
              ),
              title: Text(
                trip.title,
                style: const TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
              ),
              subtitle: Text(
                [
                  trip.municipalityLabel,
                  _titleCaseTag(trip.tag),
                  if (trip.typicalVisitLabel != null) trip.typicalVisitLabel!,
                ].join(' • '),
                style: const TextStyle(fontSize: 12.5),
              ),
              trailing: TextButton(
                onPressed: () =>
                    setState(() => widget.repo.toggleTripBuilderStop(trip)),
                child: Text(
                  widget.repo.isInTripBuilder(trip.id)
                      ? '✓ Added'
                      : '＋ Add to trip',
                ),
              ),
            );
          } else {
            final city = matchedCities[index - matchedTrips.length];
            return ListTile(
              onTap: () => _openCityEncyclopediaSheet(city),
              tileColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: LakbayColors.cardBorder),
              ),
              leading: const CircleAvatar(
                backgroundColor: LakbayColors.primaryLight,
                child: Icon(Icons.place_rounded,
                    color: LakbayColors.primary),
              ),
              title: Text(
                city.city,
                style: const TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontWeight: FontWeight.w700,
                ),
              ),
              subtitle: Text(city.country),
              trailing: const Text(
                'Guide →',
                style: TextStyle(
                  color: LakbayColors.tealAccent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            );
          }
        },
      ),
    );
  }

  Widget _buildCityGuidesSliver({int? limit}) {
    // Dynamically group live catalog destinations by Davao Region city/municipality.
    final grouped = <String, List<ExploreTrip>>{};
    for (final place in widget.repo.allTrips) {
      final raw = place.municipalityLabel.trim();
      if (raw.isEmpty) continue;
      grouped.putIfAbsent(raw, () => []).add(place);
    }
    final descByCity = <String, CityDescription>{
      for (final c in widget.repo.cityDescriptions) c.city.toLowerCase(): c,
    };
    final sortedCities = grouped.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));
    final visibleEntries =
        limit != null ? sortedCities.take(limit).toList() : sortedCities;

    if (visibleEntries.isEmpty) {
      final fallbackCities = limit != null
          ? widget.repo.cityDescriptions.take(limit).toList()
          : widget.repo.cityDescriptions;
      if (fallbackCities.isEmpty) {
        return const SliverToBoxAdapter(child: SizedBox.shrink());
      }
      return SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        sliver: SliverList.separated(
          itemCount: fallbackCities.length,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (context, index) {
            final city = fallbackCities[index];
            final inBucket = widget.repo.isCityInBucketList(city.city);
            return InkWell(
              onTap: () => _openCityEncyclopediaSheet(city),
              borderRadius: BorderRadius.circular(20),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: LakbayColors.cardBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const CircleAvatar(
                          backgroundColor: LakbayColors.primaryLight,
                          child: Icon(
                            Icons.place_rounded,
                            color: LakbayColors.primary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                city.city,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontFamily: 'FigGrotesk',
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16.5,
                                  color: LakbayColors.tealDeep,
                                ),
                              ),
                              if (city.country.trim().isNotEmpty)
                                Text(
                                  city.country,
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
                          tooltip: 'Save to Saved destinations',
                          onPressed: () {
                            widget.repo.toggleBucketListCity(city.city);
                            setState(() {});
                          },
                          icon: Icon(
                            inBucket
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            size: 20,
                            color: inBucket
                                ? LakbayColors.primary
                                : LakbayColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                    if (city.description.trim().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        city.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          height: 1.4,
                          color: LakbayColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      sliver: SliverList.separated(
        itemCount: visibleEntries.length,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          final entry = visibleEntries[index];
          final cityName = entry.key;
          final cityPlaces = entry.value;
          final lead = cityPlaces.first;
          final cityObj = descByCity[cityName.toLowerCase()];
          final inBucket = widget.repo.isCityInBucketList(cityName);
          final knownFees = cityPlaces
              .map((p) => p.estimatedCostPhp)
              .whereType<double>()
              .where((v) => v > 0)
              .toList()
            ..sort();
          final feeSnapshot = knownFees.isEmpty
              ? null
              : knownFees.length == 1
                  ? 'Typical entry ~₱${knownFees.first.round()}'
                  : 'Entry ₱${knownFees.first.round()}–₱${knownFees.last.round()}';
          final highlights = cityPlaces.take(3).map((p) => p.title).join(' · ');

          return InkWell(
            onTap: () {
              if (cityObj != null) {
                _openCityEncyclopediaSheet(cityObj);
              } else {
                _openCityPlanSheet(cityName);
              }
            },
            borderRadius: BorderRadius.circular(20),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: LakbayColors.cardBorder),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.03),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: LakbayNetworkOrAssetImage(
                          networkUrl: lead.hasRemoteThumbnail
                              ? lead.thumbnailUrl
                              : null,
                          assetPath: lead.localAssetPath,
                          category: lead.tag,
                          width: 66,
                          height: 66,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    cityName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: 'FigGrotesk',
                                      fontWeight: FontWeight.w800,
                                      fontSize: 16.5,
                                      color: LakbayColors.tealDeep,
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: LakbayColors.primarySoft,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    '${cityPlaces.length} ${cityPlaces.length == 1 ? 'place' : 'places'}',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: LakbayColors.primaryDark,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              highlights,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                height: 1.35,
                                color: LakbayColors.textSecondary,
                              ),
                            ),
                            if (feeSnapshot != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                feeSnapshot,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: LakbayColors.tealAccent,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Save to Saved destinations',
                        visualDensity: VisualDensity.standard,
                        onPressed: () {
                          widget.repo.toggleBucketListCity(cityName);
                          setState(() {});
                        },
                        icon: Icon(
                          inBucket
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          size: 20,
                          color: inBucket
                              ? LakbayColors.primary
                              : LakbayColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                  if (cityObj != null && cityObj.description.trim().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      cityObj.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: LakbayColors.textSecondary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          cityObj != null
                              ? 'Davao Region · Tap for guide'
                              : 'Davao Region · Live catalog',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: LakbayColors.textMuted,
                          ),
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () => _openCityPlanSheet(cityName),
                        style: FilledButton.styleFrom(
                          backgroundColor: LakbayColors.primarySoft,
                          foregroundColor: LakbayColors.tealDeep,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          visualDensity: VisualDensity.standard,
                        ),
                        icon: const Icon(Icons.route_rounded, size: 15),
                        label: const Text(
                          'Start a trip here',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _openTopPlacesSheet() {
    final repo = widget.repo;
    // Start from the traveler's saved preferences; nothing is pre-selected.
    final selected = <String>{...repo.selectedVibes};
    final budgetCtrl = TextEditingController();
    Timer? budgetDebounce;
    int requestSeq = 0;
    bool initialized = false;
    bool loading = false;
    String? message;
    TopPlacesResult? result;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            Future<void> runMatch() async {
              final seq = ++requestSeq;
              if (!repo.isSignedIn ||
                  repo.authSession == null ||
                  !repo.apiCatalog.isConfigured) {
                final localItems = repo.computeGuestTop5Places(
                  interests: selected,
                  budgetPhp: double.tryParse(budgetCtrl.text.trim()),
                  limit: 5,
                );
                if (!sheetCtx.mounted || seq != requestSeq) return;
                setSheetState(() {
                  loading = false;
                  result = TopPlacesResult(
                    method: 'simple_additive_weighting',
                    items: localItems,
                  );
                  message = localItems.isEmpty
                      ? 'Catalog places are still loading. Try again in a moment.'
                      : 'Ranked locally from verified catalog data & your vibes (sign in for live route scoring).';
                });
                return;
              }
              setSheetState(() {
                loading = true;
                if (result == null) message = null;
              });
              final budgetVal = double.tryParse(budgetCtrl.text.trim());
              final live = await repo.apiCatalog.fetchTopPlaces(
                repo.authSession!.accessToken,
                interests: selected.toList(),
                travelMode: repo.preferredTravelMode,
                // Empty means no budget limit; no amount is assumed.
                totalBudgetPhp: budgetVal,
                originLat: repo.originLat,
                originLng: repo.originLng,
              );
              if (seq != requestSeq) return;
              if (live != null && live.items.isNotEmpty && mounted) {
                setState(() {
                  _serverTop5Signature = _currentTop5Signature();
                  _serverTop5DestIds = [
                    for (final item in live.items) item.destinationId,
                  ];
                });
              }
              if (!sheetCtx.mounted || seq != requestSeq) return;
              if (live == null) {
                final fallback = repo.computeGuestTop5Places(
                  interests: selected,
                  budgetPhp: budgetVal,
                  limit: 5,
                );
                setSheetState(() {
                  loading = false;
                  result = TopPlacesResult(
                    method: 'simple_additive_weighting',
                    items: fallback,
                  );
                  message = fallback.isEmpty
                      ? "Lakbay couldn't rank places right now. Please try again."
                      : 'Showing offline Top 5 match from cached places while server is busy.';
                });
                return;
              }
              setSheetState(() {
                result = live;
                message = null;
                loading = false;
              });
            }

            // Chip taps and budget typing wait briefly, so a run of quick taps sends
            // one request for the final choice instead of one per tap.
            void scheduleMatch() {
              budgetDebounce?.cancel();
              budgetDebounce = Timer(
                const Duration(milliseconds: 350),
                () {
                  if (sheetCtx.mounted) unawaited(runMatch());
                },
              );
            }

            if (!initialized) {
              initialized = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (sheetCtx.mounted) unawaited(runMatch());
              });
            }

            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.82,
              maxChildSize: 0.94,
              builder: (_, scrollCtrl) => ListView(
                controller: scrollCtrl,
                padding: EdgeInsets.fromLTRB(
                  20,
                  16,
                  20,
                  MediaQuery.of(sheetCtx).viewInsets.bottom + 24,
                ),
                children: [
                  const Text(
                    'Personalized Top 5',
                    style: TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'The places that best fit what you like, your budget and where you start.',
                    style: TextStyle(fontSize: 13, color: LakbayColors.textSecondary),
                  ),
                  const SizedBox(height: 10),
                  if (repo.preferenceGroups.isEmpty)
                    const Text(
                      'Preferences load from Lakbay when you are online.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: LakbayColors.textSecondary,
                      ),
                    )
                  else ...[
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final group in repo.preferenceGroups)
                          FilterChip(
                            label: Text(group.label),
                            selected: selected.contains(group.key),
                            onSelected: (sel) {
                              setSheetState(() {
                                if (sel) {
                                  selected.add(group.key);
                                } else {
                                  selected.remove(group.key);
                                  selected.removeAll(
                                    group.subtypes.map((s) => s.key),
                                  );
                                }
                              });
                              scheduleMatch();
                            },
                          ),
                      ],
                    ),
                    for (final group in repo.preferenceGroups)
                      if (selected.contains(group.key) &&
                          group.subtypes.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final sub in group.subtypes)
                              FilterChip(
                                label: Text(sub.label),
                                visualDensity: VisualDensity.standard,
                                selected: selected.contains(sub.key),
                                onSelected: (sel) {
                                  setSheetState(() {
                                    if (sel) {
                                      selected.add(sub.key);
                                    } else {
                                      selected.remove(sub.key);
                                    }
                                  });
                                  scheduleMatch();
                                },
                              ),
                          ],
                        ),
                      ],
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: budgetCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => scheduleMatch(),
                          decoration: InputDecoration(
                            labelText: 'Budget (₱, optional)',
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
                      const SizedBox(width: 10),
                      ElevatedButton.icon(
                        onPressed: loading ? null : runMatch,
                        icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                        label: const Text('Show my Top 5'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (loading && result != null)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 10),
                      child: LinearProgressIndicator(minHeight: 2),
                    ),
                  if (loading && result == null)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  else ...[
                    if (message != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          message!,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: LakbayColors.textSecondary,
                          ),
                        ),
                      ),
                    if (result != null) ...[
                      if (result!.items.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            'No places match yet. Try another preference.',
                            style: TextStyle(color: LakbayColors.textSecondary),
                          ),
                        ),
                      for (final item in result!.items)
                        Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: LakbayColors.tealDeep,
                              foregroundColor: Colors.white,
                              child: Text('#${item.rank}'),
                            ),
                            title: Text(item.name),
                            subtitle: Text(
                              [
                                [
                                  if (item.district != null) item.district!,
                                  'Match ${item.score.toStringAsFixed(1)}/100',
                                ].join(' • '),
                                ...item.reasons.take(2),
                              ].join('\n'),
                              style: TextStyle(
                                color: item.matchTier > 1
                                    ? const Color(0xFFB45309)
                                    : null,
                              ),
                            ),
                            isThreeLine: true,
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () {
                              Navigator.of(ctx).pop();
                              // The real place, not a generated template trip.
                              final place =
                                  repo.resolveExploreTripForRecommendation(item);
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => TripDetailScreen(
                                    trip: repo.buildDetailedItineraryFromExplore(
                                      place,
                                    ),
                                    repo: repo,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ],
                ],
              ),
            );
          },
        );
      },
    ).whenComplete(() {
      budgetDebounce?.cancel();
    });
  }
}

class _MultiStopPlanSheet extends StatefulWidget {
  final TravelRepository repo;
  final VoidCallback onStopsChanged;
  final ValueChanged<ItineraryTrip> onTripBuilt;
  final String? aiFallbackPrompt;

  const _MultiStopPlanSheet({
    required this.repo,
    required this.onStopsChanged,
    required this.onTripBuilt,
    this.aiFallbackPrompt,
  });

  @override
  State<_MultiStopPlanSheet> createState() => _MultiStopPlanSheetState();
}

class _MultiStopPlanSheetState extends State<_MultiStopPlanSheet> {
  late int _days;
  bool _daysManuallyEdited = false;
  int? _travelers;
  bool _pruneOptionalToFit = false;
  bool _isGenerating = false;
  late GeoPoint _selectedHotel;
  late RoutePlanResult _preview;
  Timer? _debounceTimer;

  @override
  void initState() {
    super.initState();
    _selectedHotel = widget.repo.builderHotelOrigin;
    _days = widget.repo.suggestedTripBuilderDays().clamp(1, 14);
    _preview = _computePreview();
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }

  RoutePlanResult _computePreview() {
    return widget.repo.previewTripBuilderPlan(
      days: _days,
      hotelOrigin: _selectedHotel,
      pruneOptionalToFit: _pruneOptionalToFit,
    );
  }

  void _scheduleRecalc({bool snapDaysToSuggested = false}) {
    if (snapDaysToSuggested && !_daysManuallyEdited) {
      _days = widget.repo.suggestedTripBuilderDays().clamp(1, 14);
    }
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      setState(() {
        _preview = _computePreview();
      });
    });
    // Also update preview synchronously when few stops (microseconds) so
    // immediate UI feedback stays responsive for both touch and widget tests.
    setState(() {
      _preview = _computePreview();
    });
  }

  String _formatHours(double hours) {
    final totalMin = (hours * 60).round();
    if (totalMin < 60) return '${totalMin}m';
    final h = totalMin ~/ 60;
    final m = totalMin % 60;
    return m == 0 ? '${h}h' : '${h}h ${m}m';
  }

  Widget _buildStopCard(
    int index,
    ExploreTrip stop, {
    required bool isLocked,
    required bool isMustVisit,
  }) {
    final cleanName = stop.title.split('—').first.trim();
    final metaParts = [
      stop.municipalityLabel,
      if (stop.typicalVisitLabel != null) stop.typicalVisitLabel!,
      if ((stop.estimatedCostPhp ?? 0) > 0)
        '~₱${stop.estimatedCostPhp!.round()} entry',
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(10, 10, 8, 8),
      decoration: BoxDecoration(
        color: isLocked
            ? LakbayColors.tealWash.withValues(alpha: 0.45)
            : LakbayColors.canvasBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isLocked ? LakbayColors.primary : LakbayColors.cardBorder,
          width: isLocked ? 1.4 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: LakbayNetworkOrAssetImage(
                      networkUrl:
                          stop.hasRemoteThumbnail ? stop.thumbnailUrl : null,
                      assetPath: stop.localAssetPath,
                      category: stop.tag,
                      width: 44,
                      height: 44,
                    ),
                  ),
                  Positioned(
                    top: -4,
                    left: -4,
                    child: Container(
                      width: 20,
                      height: 20,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isLocked
                            ? LakbayColors.primary
                            : LakbayColors.tealDeep,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: Colors.white, width: 1.5),
                      ),
                      child: Text(
                        isLocked ? '1' : '${index + 1}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 10,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      cleanName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      metaParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: LakbayColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: isLocked ? 'Unlock start stop' : 'Lock as first stop',
                visualDensity: VisualDensity.standard,
                onPressed: () {
                  widget.repo.toggleLockedFirstStop(stop.id);
                  _scheduleRecalc();
                },
                icon: Icon(
                  isLocked ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                  size: 18,
                  color: isLocked ? LakbayColors.primary : LakbayColors.textMuted,
                ),
              ),
              IconButton(
                tooltip: 'Remove place',
                visualDensity: VisualDensity.standard,
                onPressed: () {
                  widget.repo.removeTripBuilderStop(stop.id);
                  widget.onStopsChanged();
                  if (widget.repo.tripBuilderStops.isEmpty) {
                    Navigator.of(context).pop();
                    return;
                  }
                  _scheduleRecalc(snapDaysToSuggested: true);
                },
                icon: const Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: LakbayColors.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              const SizedBox(width: 54),
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: isLocked
                    ? null
                    : () {
                        widget.repo.toggleStopMustVisit(stop.id);
                        _scheduleRecalc();
                      },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: isMustVisit ? LakbayColors.tealDeep : Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isMustVisit
                          ? LakbayColors.tealDeep
                          : LakbayColors.cardBorder,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isMustVisit
                            ? Icons.star_rounded
                            : Icons.star_outline_rounded,
                        size: 13,
                        color: isMustVisit
                            ? Colors.white
                            : LakbayColors.textSecondary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        isMustVisit ? 'Must-visit' : 'Optional',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: isMustVisit
                              ? Colors.white
                              : LakbayColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (isLocked) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: LakbayColors.primaryLight,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    'Starts first',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: LakbayColors.primaryDark,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPreviewSection(
    List<ExploreTrip> stops, {
    required int suggestedDays,
    required double totalBudgetHrs,
    required double savedKm,
    required double savedPct,
    required List<PlannedDay> overloadedDays,
  }) {
    final entrySum = stops.fold<double>(
      0,
      (sum, s) => sum + ((s.estimatedCostPhp ?? 0) > 0 ? s.estimatedCostPhp! : 0),
    );
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: overloadedDays.isNotEmpty
            ? Colors.amber.shade50
            : LakbayColors.tealWash.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: overloadedDays.isNotEmpty
              ? Colors.amber.shade300
              : LakbayColors.cardBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.timeline_rounded,
                size: 16,
                color: LakbayColors.primaryDark,
              ),
              const SizedBox(width: 6),
              const Text(
                'Route Summary',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13.5,
                  color: LakbayColors.tealDeep,
                ),
              ),
              const Spacer(),
              Text(
                'Suggested: $suggestedDays ${suggestedDays == 1 ? 'day' : 'days'}',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: LakbayColors.primaryDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _previewStatPill(
                Icons.alt_route_rounded,
                '${_preview.totalDistanceKm.toStringAsFixed(0)} km road',
              ),
              _previewStatPill(
                Icons.schedule_rounded,
                '${_formatHours(totalBudgetHrs)} active',
              ),
              if (entrySum > 0)
                _previewStatPill(
                  Icons.confirmation_number_outlined,
                  '~₱${entrySum.round()} entry',
                ),
              if (_preview.seaPathsUsed.isNotEmpty)
                _previewStatPill(
                  Icons.directions_boat_outlined,
                  'Sea transfer included',
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            savedKm >= 0.5 && savedPct >= 1.0
                ? 'Visit order optimized: ${_preview.savingsVsInput.baselineDistanceKm.toStringAsFixed(0)} km → ${_preview.savingsVsInput.optimizedDistanceKm.toStringAsFixed(0)} km (−${savedPct.toStringAsFixed(0)}%) · ${RoutePlanOptimizationSummary.labelForMethod(_preview.orderMethod)}'
                : 'Order method: ${RoutePlanOptimizationSummary.labelForMethod(_preview.orderMethod)}',
            style: const TextStyle(
              fontSize: 11.5,
              color: LakbayColors.textSecondary,
            ),
          ),
          if (_preview.warnings.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.amber.shade300),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: Colors.deepOrange,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _preview.warnings.first,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.deepOrange,
                      ),
                    ),
                  ),
                  if (suggestedDays != _days) ...[
                    const SizedBox(width: 6),
                    TextButton(
                      onPressed: () {
                        _daysManuallyEdited = false;
                        _days = suggestedDays;
                        _scheduleRecalc();
                      },
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 48),
                      ),
                      child: Text('Use ${suggestedDays}d'),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (_preview.days.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final d in _preview.days)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: d.isOverloaded
                        ? Colors.amber.shade400
                        : LakbayColors.cardBorder,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: d.isOverloaded
                            ? Colors.amber.shade100
                            : LakbayColors.primaryLight,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'Day ${d.dayNumber}',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: d.isOverloaded
                              ? Colors.deepOrange.shade800
                              : LakbayColors.tealDeep,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        d.stops.isEmpty
                            ? 'Open day (${_formatHours(d.totalHours)})'
                            : '${d.stops.map((s) => s.name.split('—').first.trim()).join(' → ')} · ${_formatHours(d.totalHours)}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: LakbayColors.tealDeep,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _previewStatPill(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: LakbayColors.cardBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: LakbayColors.primary),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: LakbayColors.tealDeep,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final stops = widget.repo.tripBuilderStops;
    final startMode = widget.repo.builderStartMode;
    final pace = widget.repo.builderPace;
    final roundtrip = widget.repo.builderRoundtrip;
    final lockedId = widget.repo.builderLockedFirstStopId;
    final suggestedDays = _preview.suggestedDays.clamp(1, 14);
    final hasOptionalStops =
        stops.any((s) => !widget.repo.isStopMustVisit(s.id));
    final overloadedDays =
        _preview.days.where((d) => d.isOverloaded).toList();
    final totalBudgetHrs = _preview.days.fold<double>(
      0.0,
      (sum, d) => sum + (d.isContinuationDay ? 0.0 : d.totalHours),
    );
    final savedKm = _preview.savingsVsInput.distanceSavedKm;
    final savedPct = _preview.savingsVsInput.distanceSavedPercent;

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.9,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Pinned header + drag handle + Add/Clear controls.
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 14, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: LakbayColors.cardBorder,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: LakbayColors.primaryLight,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(
                          Icons.route_rounded,
                          color: LakbayColors.primary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Plan Your Route',
                              style: TextStyle(
                                fontFamily: 'FigGrotesk',
                                fontWeight: FontWeight.w800,
                                fontSize: 19,
                                color: LakbayColors.tealDeep,
                              ),
                            ),
                            Text(
                              '${stops.length} ${stops.length == 1 ? 'place' : 'places'} · $_days-day manual draft',
                              style: const TextStyle(
                                fontSize: 12,
                                color: LakbayColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.add_rounded, size: 15),
                        label: const Text('Add places'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          minimumSize: const Size(0, 48),
                          textStyle: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Clear',
                        onPressed: () {
                          widget.repo.clearTripBuilder();
                          Navigator.of(context).pop();
                          widget.onStopsChanged();
                        },
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 20,
                          color: LakbayColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: LakbayColors.cardBorder),

            // Scrollable stops, settings, and live preview.
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: 14,
                  bottom: MediaQuery.of(context).viewInsets.bottom + 14,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      '1. Your stops & priority',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (var i = 0; i < stops.length; i++)
                      _buildStopCard(
                        i,
                        stops[i],
                        isLocked: lockedId == stops[i].id,
                        isMustVisit: widget.repo.isStopMustVisit(stops[i].id),
                      ),
                    const SizedBox(height: 8),

                    // Section 2: Timing, Origin & Pace card.
                    const Text(
                      '2. Origin, days & pace',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Material(
                      color: LakbayColors.canvasBg,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: const BorderSide(color: LakbayColors.cardBorder),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Start from',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                                color: LakbayColors.tealDeep,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                ChoiceChip(
                                  avatar: const Icon(
                                    Icons.my_location_rounded,
                                    size: 15,
                                  ),
                                  label: const Text('My location'),
                                  selected: startMode == 'gps',
                                  onSelected: (_) async {
                                    widget.repo.setBuilderStartMode('gps');
                                    _scheduleRecalc();
                                    if (!widget.repo.hasUserLocation) {
                                      final outcome = await widget.repo.locationService
                                          .checkPermissionOutcome();
                                      if (!context.mounted) return;
                                      if (outcome != LocationPermissionOutcome.granted) {
                                        await showLocationPermissionModal(
                                          context,
                                          repo: widget.repo,
                                        );
                                        if (mounted) _scheduleRecalc();
                                      }
                                    }
                                  },
                                ),
                                ChoiceChip(
                                  avatar: const Icon(
                                    Icons.hotel_rounded,
                                    size: 15,
                                  ),
                                  label: const Text('Hotel'),
                                  selected: startMode == 'hotel',
                                  onSelected: (_) {
                                    widget.repo.setBuilderStartMode(
                                      'hotel',
                                      hotelOrigin: _selectedHotel,
                                    );
                                    _scheduleRecalc();
                                  },
                                ),
                                ChoiceChip(
                                  avatar: const Icon(
                                    Icons.place_rounded,
                                    size: 15,
                                  ),
                                  label: const Text('First place'),
                                  selected: startMode == 'first_stop',
                                  onSelected: (_) {
                                    widget.repo.setBuilderStartMode(
                                      'first_stop',
                                    );
                                    _scheduleRecalc();
                                  },
                                ),
                              ],
                            ),
                            if (startMode == 'gps' &&
                                widget.repo.originLat == null)
                              const Padding(
                                padding: EdgeInsets.only(top: 4),
                                child: Text(
                                  'GPS location not locked yet — ordering begins at your first stop.',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: LakbayColors.textSecondary,
                                  ),
                                ),
                              ),
                            if (startMode == 'hotel')
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: DropdownButtonFormField<GeoPoint>(
                                  initialValue: _selectedHotel,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Departure / Return Hotel',
                                    isDense: true,
                                    filled: true,
                                    fillColor: Colors.white,
                                    border: OutlineInputBorder(),
                                  ),
                                  items: TravelRepository.davaoHotelPresets
                                      .map(
                                        (h) => DropdownMenuItem<GeoPoint>(
                                          value: h,
                                          child: Text(
                                            h.label ?? 'Davao Hotel',
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (value) {
                                    if (value == null) return;
                                    _selectedHotel = value;
                                    widget.repo.setBuilderStartMode(
                                      'hotel',
                                      hotelOrigin: value,
                                    );
                                    _scheduleRecalc();
                                  },
                                ),
                              ),
                            SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: const Text(
                                'Return to start (roundtrip)',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                startMode == 'first_stop'
                                    ? 'Pick My location or Hotel above to return to origin'
                                    : (roundtrip
                                        ? 'Route ends back at your starting point'
                                        : 'End at the final destination'),
                                style: const TextStyle(fontSize: 11.5),
                              ),
                              value: startMode != 'first_stop' && roundtrip,
                              onChanged: startMode == 'first_stop'
                                  ? null
                                  : (v) {
                                      widget.repo.setBuilderRoundtrip(v);
                                      _scheduleRecalc();
                                    },
                            ),
                            const Divider(height: 16),

                            // Days stepper (1-14) with Suggested badge.
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Days: $_days',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 15,
                                          color: LakbayColors.tealDeep,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      GestureDetector(
                                        onTap: () {
                                          _daysManuallyEdited = false;
                                          _days = suggestedDays;
                                          _scheduleRecalc();
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: LakbayColors.tealWash,
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            'Suggested: $suggestedDays ${suggestedDays == 1 ? 'day' : 'days'}',
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: LakbayColors.tealDeep,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Fewer days',
                                  onPressed: _days > 1
                                      ? () {
                                          _daysManuallyEdited = true;
                                          _days--;
                                          _scheduleRecalc();
                                        }
                                      : null,
                                  icon: const Icon(Icons.remove_circle_outline),
                                ),
                                IconButton(
                                  tooltip: 'More days',
                                  onPressed: _days < 14
                                      ? () {
                                          _daysManuallyEdited = true;
                                          _days++;
                                          _scheduleRecalc();
                                        }
                                      : null,
                                  icon: const Icon(Icons.add_circle_outline),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),

                            const Text(
                              'Pace',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                                color: LakbayColors.tealDeep,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: TripPace.values
                                  .map(
                                    (p) => ChoiceChip(
                                      label: Text(
                                        '${p.label} (~${p.hoursPerDay.toStringAsFixed(0)}h)',
                                      ),
                                      selected: pace == p,
                                      onSelected: (_) {
                                        widget.repo.setBuilderPace(p);
                                        _scheduleRecalc(
                                          snapDaysToSuggested: true,
                                        );
                                      },
                                    ),
                                  )
                                  .toList(),
                            ),
                            if (hasOptionalStops)
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: const Text(
                                  'Skip optional stops if over pace',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                value: _pruneOptionalToFit,
                                onChanged: (v) {
                                  _pruneOptionalToFit = v;
                                  _scheduleRecalc();
                                },
                              ),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _travelers == null
                                        ? 'Travelers: not set'
                                        : 'Travelers: $_travelers',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13,
                                      color: LakbayColors.tealDeep,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  onPressed: _travelers != null
                                      ? () => setState(
                                            () => _travelers = _travelers! > 1
                                                ? _travelers! - 1
                                                : null,
                                          )
                                      : null,
                                  icon: const Icon(Icons.remove_circle_outline),
                                ),
                                IconButton(
                                  onPressed: (_travelers ?? 0) < 15
                                      ? () => setState(
                                            () => _travelers =
                                                (_travelers ?? 0) + 1,
                                          )
                                      : null,
                                  icon: const Icon(Icons.add_circle_outline),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    const Text(
                      '3. Live route & day-by-day preview',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                    const SizedBox(height: 8),
                    _buildPreviewSection(
                      stops,
                      suggestedDays: suggestedDays,
                      totalBudgetHrs: totalBudgetHrs,
                      savedKm: savedKm,
                      savedPct: savedPct,
                      overloadedDays: overloadedDays,
                    ),
                  ],
                ),
              ),
            ),

            // Sticky CTA footer so primary actions stay accessible on long lists.
            Container(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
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
                  ElevatedButton.icon(
                    onPressed: _isGenerating || stops.isEmpty
                        ? null
                        : () async {
                            setState(() => _isGenerating = true);
                            final built =
                                (await widget.repo.buildMultiStopExploreTrip(
                              daysCount: _days,
                              travelers: _travelers,
                              pace: pace,
                              startMode: startMode,
                              hotelOrigin: _selectedHotel,
                              roundtrip:
                                  startMode != 'first_stop' && roundtrip,
                              pruneOptionalToFit: _pruneOptionalToFit,
                            ))
                                    .copyWith(
                              isCatalogFallback: true,
                              expertName: 'Lakbay Catalog Planner (No AI)',
                            );
                            if (!context.mounted) return;
                            Navigator.of(context).pop();
                            widget.onTripBuilt(built);
                          },
                    icon: _isGenerating
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.alt_route_rounded),
                    label: Text(
                      _isGenerating
                          ? 'Building your trip...'
                          : 'Build my $_days-day trip (no AI)',
                    ),
                  ),
                  if (stops.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _isGenerating
                          ? null
                          : () {
                              final names = stops
                                  .take(5)
                                  .map((s) => s.title.split('—').first.trim())
                                  .join(', ');
                              final prompt = widget.aiFallbackPrompt ??
                                  'Plan a $_days-day trip${_travelers == null ? '' : ' for $_travelers travelers'} visiting $names.';
                              Navigator.of(context).pop();
                              widget.repo.planInChat(prompt);
                            },
                      icon: const Icon(Icons.auto_awesome_rounded, size: 17),
                      label: const Text('Plan it with Lakbay AI instead'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}


/// A two-part pill: List | Map.
class _ViewToggle extends StatelessWidget {
  final bool isMap;
  final ValueChanged<bool> onChanged;

  const _ViewToggle({required this.isMap, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    Widget segment(String label, IconData icon, bool selected, bool toMap, Key key) {
      return InkWell(
        key: key,
        borderRadius: BorderRadius.circular(18),
        onTap: () => onChanged(toMap),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected ? LakbayColors.tealDeep : Colors.transparent,
            borderRadius: BorderRadius.circular(18),
          ),
          child: MinTapHeight(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: selected ? Colors.white : LakbayColors.tealDeep),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                    color: selected ? Colors.white : LakbayColors.tealDeep,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: LakbayColors.cardBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          segment('List', Icons.view_agenda_rounded, !isMap, false, const ValueKey('view-toggle-list')),
          segment(PlainWords.map, Icons.map_rounded, isMap, true, const ValueKey('view-toggle-map')),
        ],
      ),
    );
  }
}
