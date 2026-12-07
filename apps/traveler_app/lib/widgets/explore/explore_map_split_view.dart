import 'package:flutter/material.dart';

import '../../models/travel_models.dart';
import '../../services/location_service.dart';
import '../../services/mapbox_service.dart';
import '../../services/travel_repository.dart';
import '../../services/trip_itinerary_controller.dart';
import '../../theme/lakbay_theme.dart';
import '../lakbay_image.dart';
import '../lakbay_mapbox_widget.dart';
import '../../core/day_labels.dart';

/// Synchronized Map + List Explore experience:
/// - Desktop / wide (`>= 960px`): split-pane (filterable list left, map right)
/// - Mobile (`< 960px`): live map + swipeable bottom card carousel + draggable list sheet toggle
/// - Bidirectional pin <-> card selection sync + one-tap `+ Add to Trip`
class ExploreMapSplitView extends StatefulWidget {
  final TravelRepository repo;
  final List<ExploreTrip> places;
  final ExploreTrip? selectedPlace;
  final ValueChanged<ExploreTrip> onSelectPlace;
  final ValueChanged<ExploreTrip> onOpenPlace;
  final ValueChanged<ExploreTrip>? onToggleSavePlace;
  final bool showTop5Active;
  final VoidCallback? onToggleTop5;
  final bool savedOnlyActive;
  final VoidCallback? onToggleSavedOnly;
  final bool isFullScreen;
  final VoidCallback? onToggleFullScreen;
  final TextEditingController? searchController;
  final ValueChanged<String>? onSearchChanged;
  final VoidCallback? onSwitchToList;
  /// Opens the screen's All Filters sheet; shown as a chip on the phone map.
  final VoidCallback? onOpenFilters;

  /// How many filters from that sheet are on; the chip shows it, like the
  /// list view's Filters chip, so a filtered map does not look unfiltered.
  final int activeFilterCount;

  const ExploreMapSplitView({
    super.key,
    required this.repo,
    required this.places,
    required this.selectedPlace,
    required this.onSelectPlace,
    required this.onOpenPlace,
    this.onToggleSavePlace,
    this.showTop5Active = false,
    this.onToggleTop5,
    this.savedOnlyActive = false,
    this.onToggleSavedOnly,
    this.isFullScreen = false,
    this.onToggleFullScreen,
    this.searchController,
    this.onSearchChanged,
    this.onSwitchToList,
    this.onOpenFilters,
    this.activeFilterCount = 0,
  });

  @override
  State<ExploreMapSplitView> createState() => _ExploreMapSplitViewState();
}

class _ExploreMapSplitViewState extends State<ExploreMapSplitView> {
  final GlobalKey<LakbayMapboxMapState> _mapKey =
      GlobalKey<LakbayMapboxMapState>();
  final PageController _carouselController =
      PageController(viewportFraction: 0.88);
  final ScrollController _desktopListController = ScrollController();

  String _districtFilter = 'All';
  String _budgetFilter = 'All'; // All | Free | Budget (<₱500) | Premium
  String _localSearch = '';
  TextEditingController? _fallbackSearchController;
  bool _showMobileSheet = false;
  bool _followUser = false;
  bool _liveTracking = false;
  LivePosition? _lastLivePos;
  final List<GeoPoint> _liveBreadcrumb = [];

  TextEditingController get _effectiveSearchController =>
      widget.searchController ??
      (_fallbackSearchController ??= TextEditingController());

  @override
  void initState() {
    super.initState();
    widget.repo.addListener(_onRepoLiveChanged);
    widget.repo.startLiveTracking().then((started) {
      if (!started) return;
      if (!mounted) {
        widget.repo.stopLiveTracking();
        return;
      }
      setState(() => _liveTracking = true);
    });
  }

  void _onRepoLiveChanged() {
    if (!mounted) return;
    final pos = widget.repo.livePosition;
    if (identical(pos, _lastLivePos)) return;
    _lastLivePos = pos;
    if (pos != null) {
      final last = _liveBreadcrumb.isEmpty ? null : _liveBreadcrumb.last;
      if (last == null ||
          MapboxService.haversineKm(last.lat, last.lng, pos.lat, pos.lng) *
                  1000.0 >=
              4.0) {
        _liveBreadcrumb.add(GeoPoint(lat: pos.lat, lng: pos.lng));
        if (_liveBreadcrumb.length > 250) _liveBreadcrumb.removeAt(0);
      }
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.repo.removeListener(_onRepoLiveChanged);
    if (_liveTracking) widget.repo.stopLiveTracking();
    _fallbackSearchController?.dispose();
    _carouselController.dispose();
    _desktopListController.dispose();
    super.dispose();
  }

  List<String> get _districts {
    final set = <String>{'All'};
    for (final p in widget.places) {
      final d = p.municipalityLabel.trim();
      if (d.isNotEmpty) set.add(d);
    }
    return set.take(8).toList();
  }

  List<ExploreTrip> get _filteredPlaces {
    final localQ = _localSearch.trim().toLowerCase();
    return widget.places.where((p) {
      if (widget.onSearchChanged == null &&
          localQ.isNotEmpty &&
          !p.title.toLowerCase().contains(localQ) &&
          !p.municipalityLabel.toLowerCase().contains(localQ)) {
        return false;
      }
      if (_districtFilter != 'All' && p.municipalityLabel != _districtFilter) {
        return false;
      }
      if (_budgetFilter != 'All') {
        final cost = p.estimatedCostPhp ?? _extractFee(p.entranceFee);
        if (_budgetFilter == 'Free' && (cost == null || cost > 0)) return false;
        if (_budgetFilter == 'Under ₱500' && (cost == null || cost > 500)) {
          return false;
        }
        if (_budgetFilter == '₱500+' && (cost == null || cost < 500)) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  static String _titleCaseTag(String? raw, {String fallback = 'Place'}) {
    final cleaned = (raw ?? '').trim();
    if (cleaned.isEmpty) return fallback;
    return cleaned
        .split(RegExp(r'[_\s-]+'))
        .where((w) => w.isNotEmpty)
        .map(
          (w) =>
              '${w[0].toUpperCase()}${w.length > 1 ? w.substring(1).toLowerCase() : ''}',
        )
        .join(' ');
  }

  static String? _shortFeeLabel(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.toLowerCase().contains('free')) return 'Free';
    final normalized = trimmed.replaceAll(',', '');
    final m = RegExp(r'(?:₱|PHP\s*)?(\d+(?:\.\d+)?)', caseSensitive: false)
        .firstMatch(normalized);
    if (m != null) {
      return '₱${m.group(1)}';
    }
    return trimmed.length > 14 ? '${trimmed.substring(0, 12)}…' : trimmed;
  }

  double? _extractFee(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    if (raw.toLowerCase().contains('free')) return 0;
    final m = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(raw.replaceAll(',', ''));
    return m != null ? double.tryParse(m.group(1)!) : null;
  }

  void _selectAndFly(ExploreTrip place, {int? carouselIndex, bool fromCarousel = false}) {
    widget.onSelectPlace(place);
    _mapKey.currentState?.flyTo(place.lat, place.lng, zoom: 12.2);
    if (!fromCarousel &&
        carouselIndex != null &&
        _carouselController.hasClients) {
      _carouselController.animateToPage(
        carouselIndex,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _addPlaceToTrip(ExploreTrip place) async {
    final trips = widget.repo.savedTrips.where((t) => !t.isArchived).toList();
    if (trips.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Save or generate a trip first to add stops directly.'),
        ),
      );
      return;
    }

    ItineraryTrip targetTrip = trips.first;
    int targetDayIndex = 0;

    if (trips.length > 1 || targetTrip.days.length > 1) {
      final picked = await showModalBottomSheet<(ItineraryTrip, int)>(
        context: context,
        backgroundColor: LakbayColors.surfaceWhite,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (ctx) {
          var chosenTrip = targetTrip;
          var chosenDay = 0;
          return StatefulBuilder(
            builder: (ctx, setSheetState) => SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Add "${place.title}" to Trip',
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: chosenTrip.id,
                      decoration: const InputDecoration(
                        labelText: 'Trip',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        for (final t in trips)
                          DropdownMenuItem(
                            value: t.id,
                            child: Text(t.title, overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (id) {
                        final found = trips.where((t) => t.id == id).firstOrNull;
                        if (found != null) {
                          setSheetState(() {
                            chosenTrip = found;
                            chosenDay = 0;
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                    if (chosenTrip.days.isNotEmpty)
                      Wrap(
                        spacing: 8,
                        children: [
                          for (var i = 0; i < chosenTrip.days.length; i++)
                            ChoiceChip(
                              label: Text('Day ${chosenTrip.days[i].dayNumber}'),
                              selected: chosenDay == i,
                              onSelected: (_) =>
                                  setSheetState(() => chosenDay = i),
                            ),
                        ],
                      ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: () =>
                            Navigator.of(ctx).pop((chosenTrip, chosenDay)),
                        child: const Text('Add to Itinerary'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
      if (picked == null || !mounted) return;
      targetTrip = picked.$1;
      targetDayIndex = picked.$2;
    }

    final feePhp = _extractFee(place.entranceFee) ?? 0;
    final stop = ItineraryStop(
      time: targetDayIndex < targetTrip.days.length
          ? TripItineraryController.nextStopTime(targetTrip.days[targetDayIndex])
          : '09:00 AM',
      title: place.title,
      description: (place.description ?? '').trim().isNotEmpty
          ? place.description!.trim()
          : place.municipalityLabel,
      category: 'sightseeing',
      costEstimateUsd: feePhp / 57.0,
      lat: place.lat,
      lng: place.lng,
      destinationId: place.apiDestinationId,
      islandGroup: place.islandGroup,
      stayDurationType: place.stayDurationType,
      durationMinutes: 120,
    );

    final updated = TripItineraryController.addStop(
      targetTrip,
      dayIndex: targetDayIndex,
      stop: stop,
    );
    await widget.repo.persistTripItinerary(updated);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Added "${place.title}" to ${targetTrip.title} (Day ${targetDayIndex + 1}).',
        ),
        backgroundColor: LakbayColors.tealDeep,
      ),
    );
  }

  /// Declutters overlapping pins at region-wide view into clean cluster badges
  /// while keeping the active selected pin expanded.
  List<LakbayMapMarker> _buildDeclutteredMarkers(
    List<ExploreTrip> places,
    ExploreTrip? activePlace,
  ) {
    final result = <LakbayMapMarker>[];
    final shouldCluster = _districtFilter == 'All' && places.length > 14;
    if (!shouldCluster) {
      for (final t in places) {
        final isSelected = activePlace?.id == t.id;
        result.add(
          LakbayMapMarker(
            id: t.id,
            lat: t.lat,
            lng: t.lng,
            badgeText: isSelected ? t.title : '',
            title: t.title,
            subtitle: '${t.municipalityLabel} • ${t.tag ?? "Place"}',
            imageUrl: t.hasRemoteThumbnail ? t.thumbnailUrl : null,
            imageAsset: t.localAssetPath,
            isPrimary: isSelected,
            isCompact: !isSelected,
            isInTrip: widget.repo.isInTripBuilder(t.id),
          ),
        );
      }
    } else {
      const cellDeg = 0.08;
      final buckets = <String, List<ExploreTrip>>{};
      for (final t in places) {
        if (activePlace?.id == t.id) {
          result.add(
            LakbayMapMarker(
              id: t.id,
              lat: t.lat,
              lng: t.lng,
              badgeText: t.title,
              title: t.title,
              subtitle: '${t.municipalityLabel} • ${t.tag ?? "Place"}',
              imageUrl: t.hasRemoteThumbnail ? t.thumbnailUrl : null,
              imageAsset: t.localAssetPath,
              isPrimary: true,
              isCompact: false,
            ),
          );
          continue;
        }
        final gx = (t.lat / cellDeg).floor();
        final gy = (t.lng / cellDeg).floor();
        buckets.putIfAbsent('$gx:$gy', () => []).add(t);
      }
      for (final entry in buckets.entries) {
        final group = entry.value;
        if (group.length == 1) {
          final t = group.first;
          result.add(
            LakbayMapMarker(
              id: t.id,
              lat: t.lat,
              lng: t.lng,
              badgeText: '',
              title: t.title,
              subtitle: '${t.municipalityLabel} • ${t.tag ?? "Place"}',
              imageUrl: t.hasRemoteThumbnail ? t.thumbnailUrl : null,
              imageAsset: t.localAssetPath,
              isPrimary: false,
              isCompact: true,
              isInTrip: widget.repo.isInTripBuilder(t.id),
            ),
          );
        } else {
          final avgLat =
              group.fold<double>(0, (s, p) => s + p.lat) / group.length;
          final avgLng =
              group.fold<double>(0, (s, p) => s + p.lng) / group.length;
          final lead = group.first;
          result.add(
            LakbayMapMarker(
              id: 'cluster:${lead.id}',
              lat: avgLat,
              lng: avgLng,
              badgeText: '${group.length}',
              title: '${lead.municipalityLabel} (${DayLabels.countOf(group.length, 'place')})',
              subtitle: group.take(3).map((e) => e.title).join(', '),
              imageUrl: lead.hasRemoteThumbnail ? lead.thumbnailUrl : null,
              imageAsset: lead.localAssetPath,
              isPrimary: false,
              isCompact: true,
            ),
          );
        }
      }
    }
    if (widget.repo.originLat != null && widget.repo.originLng != null) {
      result.add(
        LakbayMapMarker(
          id: 'user_gps',
          lat: widget.repo.originLat!,
          lng: widget.repo.originLng!,
          title: 'You (${widget.repo.effectiveOriginLabel})',
          subtitle: widget.repo.hasManualOrigin
              ? 'Chosen starting place'
              : 'Current GPS location',
          isUserLocation: true,
        ),
      );
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final places = _filteredPlaces;
    final activePlace =
        places.where((p) => p.id == widget.selectedPlace?.id).firstOrNull ??
            (places.isNotEmpty ? places.first : null);

    final markers = _buildDeclutteredMarkers(places, activePlace);

    final startLat = widget.selectedPlace?.lat ??
        widget.repo.originLat ??
        activePlace?.lat ??
        MapboxService.davaoCenterLat;
    final startLng = widget.selectedPlace?.lng ??
        widget.repo.originLng ??
        activePlace?.lng ??
        MapboxService.davaoCenterLng;

    Widget buildMap({
      required double controlsTopOffset,
      required double controlsBottomOffset,
    }) =>
        LakbayMapboxMap(
          key: _mapKey,
          repo: widget.repo,
          initialLat: startLat,
          initialLng: startLng,
          initialZoom: activePlace != null ? 10.2 : 8.5,
          markers: markers,
          livePosition: widget.repo.livePosition,
          liveBreadcrumb: _liveBreadcrumb,
          followUser: _followUser,
          onFollowUserChanged: (follow) => setState(() => _followUser = follow),
          selectedMarkerId: activePlace?.id,
          controlsTopOffset: controlsTopOffset,
          controlsBottomOffset: controlsBottomOffset,
          compactControls: false,
          isFullScreen: widget.isFullScreen,
          onFullScreenToggle: widget.onToggleFullScreen,
          pinStyle: LakbayPinStyle.dots,
          animateRoute: false,
          onMarkerTap: (m) {
            if (_followUser) setState(() => _followUser = false);
            final targetId = m.id.startsWith('cluster:')
                ? m.id.substring('cluster:'.length)
                : m.id;
            final idx = places.indexWhere((t) => t.id == targetId);
            if (idx >= 0) {
              _selectAndFly(places[idx], carouselIndex: idx);
            }
          },
        );

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 960;
        if (isDesktop) {
          return Column(
            children: [
              _buildFilterStrip(places.length),
              Expanded(
                child: Row(
                  children: [
                    if (!widget.isFullScreen) ...[
                      SizedBox(
                        width: 380,
                        child: _buildPlaceList(places, activePlace),
                      ),
                      const VerticalDivider(width: 1),
                    ],
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          buildMap(
                            controlsTopOffset: 10,
                            controlsBottomOffset: 24,
                          ),
                          if (widget.onToggleFullScreen != null)
                            Positioned(
                              top: 10,
                              right: 12,
                              child: _buildFullscreenFloatingButton(),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        }
        final safeTop = MediaQuery.paddingOf(context).top;
        final safeBottom = MediaQuery.paddingOf(context).bottom;
        final showCarousel = !_showMobileSheet && places.isNotEmpty;
        return Stack(
          children: [
            Positioned.fill(
              child: buildMap(
                controlsTopOffset: widget.isFullScreen
                    ? safeTop + 12
                    : safeTop + 124,
                controlsBottomOffset:
                    showCarousel ? safeBottom + 174 : safeBottom + 24,
              ),
            ),
            if (!widget.isFullScreen) ...[
              Positioned(
                top: safeTop + 8,
                left: 12,
                right: 12,
                child: _buildMobileFloatingSearchBar(places.length),
              ),
              Positioned(
                top: safeTop + 68,
                left: 0,
                right: 0,
                child: _buildFilterStrip(
                  places.length,
                  showListChip: false,
                  showFiltersChip: true,
                ),
              ),
            ] else if (widget.onToggleFullScreen != null)
              Positioned(
                top: safeTop + 8,
                right: 12,
                child: _buildFullscreenFloatingButton(),
              ),
            if (_showMobileSheet)
                    DraggableScrollableSheet(
                      initialChildSize: 0.48,
                      minChildSize: 0.22,
                      maxChildSize: 0.85,
                      builder: (_, scrollCtrl) => Container(
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          borderRadius:
                              BorderRadius.vertical(top: Radius.circular(22)),
                        ),
                        child: Column(
                          children: [
                            const SizedBox(height: 8),
                            Container(
                              width: 38,
                              height: 4,
                              decoration: BoxDecoration(
                                color: LakbayColors.cardBorder,
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Expanded(
                              child: _buildPlaceList(
                                places,
                                activePlace,
                                controller: scrollCtrl,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else if (places.isNotEmpty)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: safeBottom + 10,
                      height: 158,
                      child: PageView.builder(
                        controller: _carouselController,
                        itemCount: places.length,
                        onPageChanged: (idx) {
                          _selectAndFly(places[idx], fromCarousel: true);
                        },
                        itemBuilder: (_, idx) => Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: _buildPlaceCard(
                            places[idx],
                            isSelected: activePlace?.id == places[idx].id,
                            compact: true,
                            onTap: () => _selectAndFly(
                              places[idx],
                              carouselIndex: idx,
                            ),
                          ),
                        ),
                      ),
                    ),
          ],
        );
      },
    );
  }

  Widget _buildFullscreenFloatingButton() {
    return Material(
      color: widget.isFullScreen
          ? LakbayColors.tealDeep
          : Colors.white.withValues(alpha: 0.94),
      elevation: 3,
      shadowColor: Colors.black.withValues(alpha: 0.16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: widget.isFullScreen
              ? Colors.white.withValues(alpha: 0.28)
              : LakbayColors.cardBorder,
        ),
      ),
      child: InkWell(
        key: const ValueKey('discover-map-fullscreen-btn'),
        borderRadius: BorderRadius.circular(14),
        onTap: widget.onToggleFullScreen,
        child: Tooltip(
          message: widget.isFullScreen ? 'Exit full screen' : 'Full screen map',
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(
              widget.isFullScreen
                  ? Icons.close_fullscreen_rounded
                  : Icons.open_in_full_rounded,
              size: 20,
              color: widget.isFullScreen
                  ? Colors.white
                  : LakbayColors.tealDeep,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMobileFloatingSearchBar(int placeCount) {
    final ctrl = _effectiveSearchController;
    return Material(
      color: Colors.white.withValues(alpha: 0.94),
      elevation: 4,
      shadowColor: Colors.black.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(18),
      child: Container(
        height: 56,
        padding: const EdgeInsets.only(left: 12, right: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: LakbayColors.cardBorder.withValues(alpha: 0.85),
          ),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.search_rounded,
              color: LakbayColors.primary,
              size: 20,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: const ValueKey('discover-map-search-field'),
                controller: ctrl,
                onChanged: (v) {
                  if (widget.onSearchChanged != null) {
                    widget.onSearchChanged!(v);
                  } else {
                    setState(() => _localSearch = v);
                  }
                },
                style: const TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: LakbayColors.tealDeep,
                ),
                decoration: const InputDecoration(
                  hintText: 'Search Davao places...',
                  hintStyle: TextStyle(
                    fontSize: 13,
                    color: LakbayColors.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  isDense: true,
                  // Fills the pill's height, so a tap anywhere on it focuses the field.
                  contentPadding: EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
            if (ctrl.text.isNotEmpty)
              IconButton(
                tooltip: 'Clear search',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () {
                  ctrl.clear();
                  if (widget.onSearchChanged != null) {
                    widget.onSearchChanged!('');
                  } else {
                    setState(() => _localSearch = '');
                  }
                },
                icon: const Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: LakbayColors.textSecondary,
                ),
              ),
            const SizedBox(width: 4),
            Material(
              color: LakbayColors.tealDeep,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                key: const ValueKey('discover-map-list-toggle'),
                borderRadius: BorderRadius.circular(14),
                onTap: () {
                  if (widget.onSwitchToList != null) {
                    widget.onSwitchToList!();
                  } else {
                    setState(() => _showMobileSheet = !_showMobileSheet);
                  }
                },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _showMobileSheet
                              ? Icons.map_outlined
                              : Icons.view_list_rounded,
                          size: 15,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          _showMobileSheet ? 'Cards' : 'List ($placeCount)',
                          style: const TextStyle(
                            fontFamily: 'FigGrotesk',
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (widget.onToggleFullScreen != null)
              IconButton(
                key: const ValueKey('discover-map-fullscreen-btn'),
                tooltip: 'Full screen map',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: widget.onToggleFullScreen,
                icon: const Icon(
                  Icons.open_in_full_rounded,
                  size: 19,
                  color: LakbayColors.tealDeep,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterStrip(
    int placeCount, {
    bool showListChip = true,
    bool showFiltersChip = false,
  }) {
    // 48 px tall so every chip keeps its full padded tap target.
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          if (showFiltersChip && widget.onOpenFilters != null) ...[
            ActionChip(
              key: const ValueKey('map-filters-chip'),
              visualDensity: VisualDensity.standard,
              backgroundColor: widget.activeFilterCount > 0
                  ? LakbayColors.tealDeep
                  : Colors.white.withValues(alpha: 0.96),
              side: const BorderSide(color: LakbayColors.cardBorder),
              avatar: Icon(
                Icons.tune_rounded,
                size: 15,
                color: widget.activeFilterCount > 0
                    ? Colors.white
                    : LakbayColors.tealDeep,
              ),
              label: Text(
                widget.activeFilterCount > 0
                    ? 'Filters · ${widget.activeFilterCount}'
                    : 'Filters',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: widget.activeFilterCount > 0
                      ? Colors.white
                      : LakbayColors.tealDeep,
                ),
              ),
              onPressed: widget.onOpenFilters,
            ),
            const SizedBox(width: 8),
          ],
          if (showListChip) ...[
            ActionChip(
              key: const ValueKey('discover-map-list-toggle'),
              visualDensity: VisualDensity.standard,
              backgroundColor: Colors.white.withValues(alpha: 0.96),
              side: const BorderSide(color: LakbayColors.cardBorder),
              avatar: Icon(
                _showMobileSheet ? Icons.map_outlined : Icons.view_list_rounded,
                size: 15,
                color: LakbayColors.tealDeep,
              ),
              label: Text(
                _showMobileSheet ? 'Cards' : 'List ($placeCount)',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: LakbayColors.tealDeep,
                ),
              ),
              onPressed: () {
                if (widget.onSwitchToList != null) {
                  widget.onSwitchToList!();
                } else {
                  setState(() => _showMobileSheet = !_showMobileSheet);
                }
              },
            ),
            const SizedBox(width: 8),
          ],
          if (widget.onToggleTop5 != null) ...[
            ChoiceChip(
              key: const ValueKey('map-filter-top5'),
              visualDensity: VisualDensity.standard,
              selectedColor: LakbayColors.tealDeep,
              checkmarkColor: Colors.white,
              backgroundColor: Colors.white.withValues(alpha: 0.96),
              labelStyle: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: widget.showTop5Active
                    ? Colors.white
                    : LakbayColors.tealDeep,
              ),
              avatar: Icon(
                Icons.auto_awesome_rounded,
                size: 14,
                color: widget.showTop5Active
                    ? Colors.white
                    : LakbayColors.cocoaOrange,
              ),
              label: const Text('Top 5 for you'),
              selected: widget.showTop5Active,
              onSelected: (_) => widget.onToggleTop5!(),
            ),
            const SizedBox(width: 6),
          ],
          if (widget.onToggleSavedOnly != null) ...[
            const SizedBox(width: 6),
            ChoiceChip(
              key: const ValueKey('map-filter-saved'),
              visualDensity: VisualDensity.standard,
              selectedColor: LakbayColors.tealDeep,
              checkmarkColor: Colors.white,
              backgroundColor: Colors.white.withValues(alpha: 0.96),
              labelStyle: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: widget.savedOnlyActive
                    ? Colors.white
                    : LakbayColors.tealDeep,
              ),
              label: const Text('Saved'),
              selected: widget.savedOnlyActive,
              onSelected: (_) => widget.onToggleSavedOnly!(),
            ),
          ],
          const SizedBox(width: 8),
          for (final b in const ['All', 'Free', 'Under ₱500', '₱500+']) ...[
            ChoiceChip(
              visualDensity: VisualDensity.standard,
              backgroundColor: Colors.white.withValues(alpha: 0.96),
              label: Text(b, style: const TextStyle(fontSize: 11.5)),
              selected: _budgetFilter == b,
              onSelected: (_) => setState(() => _budgetFilter = b),
            ),
            const SizedBox(width: 6),
          ],
          const VerticalDivider(width: 12),
          for (final d in _districts) ...[
            ChoiceChip(
              visualDensity: VisualDensity.standard,
              backgroundColor: Colors.white.withValues(alpha: 0.96),
              label: Text(d, style: const TextStyle(fontSize: 11.5)),
              selected: _districtFilter == d,
              onSelected: (_) => setState(() => _districtFilter = d),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }

  Widget _buildPlaceList(
    List<ExploreTrip> places,
    ExploreTrip? activePlace, {
    ScrollController? controller,
  }) {
    if (places.isEmpty) {
      return Center(
        child: Text(
          'No places match those map filters.',
          style: const TextStyle(
            fontFamily: 'FigGrotesk',
            fontSize: 13,
            color: LakbayColors.textSecondary,
          ),
        ),
      );
    }
    return ListView.separated(
      controller: controller ?? _desktopListController,
      padding: const EdgeInsets.all(12),
      itemCount: places.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, idx) {
        final place = places[idx];
        return _buildPlaceCard(
          place,
          isSelected: activePlace?.id == place.id,
          onTap: () => _selectAndFly(place, carouselIndex: idx),
        );
      },
    );
  }

  Widget _buildPlaceCard(
    ExploreTrip place, {
    required bool isSelected,
    bool compact = false,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.white,
      elevation: compact ? 4 : (isSelected ? 2 : 0),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isSelected
                  ? LakbayColors.primary
                  : LakbayColors.cardBorder,
              width: isSelected ? 1.6 : 1,
            ),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: compact ? 78 : 72,
                  height: compact ? 92 : 72,
                  child: LakbayNetworkOrAssetImage(
                    networkUrl:
                        place.hasRemoteThumbnail ? place.thumbnailUrl : null,
                    assetPath: place.localAssetPath,
                    category: place.tag,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              place.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'FigGrotesk',
                                fontWeight: FontWeight.w700,
                                fontSize: 13.8,
                                height: 1.18,
                                color: LakbayColors.tealDeep,
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          key: ValueKey('map-card-heart-${place.id}'),
                          visualDensity: VisualDensity.standard,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          tooltip: widget.repo.isTripInBucketList(place.id)
                              ? 'Remove from Saved destinations'
                              : 'Save to Saved destinations',
                          onPressed: () {
                            if (widget.onToggleSavePlace != null) {
                              widget.onToggleSavePlace!(place);
                            } else {
                              widget.repo.toggleBucketListTrip(place.id);
                            }
                            setState(() {});
                          },
                          icon: Icon(
                            widget.repo.isTripInBucketList(place.id)
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            size: 20,
                            color: widget.repo.isTripInBucketList(place.id)
                                ? LakbayColors.cocoaOrange
                                : LakbayColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            place.municipalityLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: LakbayColors.textSecondary,
                            ),
                          ),
                        ),
                        if ((place.tag ?? '').trim().isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: LakbayColors.tealWash,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              _titleCaseTag(place.tag),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: LakbayColors.tealDeep,
                              ),
                            ),
                          ),
                        ],
                        if (_shortFeeLabel(place.entranceFee) case final fee?) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: LakbayColors.canvasBg,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: LakbayColors.cardBorder),
                            ),
                            child: Text(
                              fee,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: LakbayColors.tealDeep,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      height: 36,
                      child: Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => widget.onOpenPlace(place),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.standard,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                                minimumSize: const Size(0, 36),
                              ),
                              child: const Text(
                                'Details',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: () => _addPlaceToTrip(place),
                              style: FilledButton.styleFrom(
                                backgroundColor: LakbayColors.tealDeep,
                                visualDensity: VisualDensity.standard,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                                minimumSize: const Size(0, 36),
                              ),
                              icon: const Icon(Icons.add_rounded, size: 15),
                              label: const Text(
                                'Add',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                        ],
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
  }
}
