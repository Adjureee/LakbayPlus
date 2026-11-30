import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../models/travel_models.dart';
import '../../services/mapbox_service.dart';
import '../../services/travel_repository.dart';
import '../../services/trip_itinerary_controller.dart';
import '../../theme/lakbay_theme.dart';
import '../lakbay_image.dart';
import '../lakbay_mapbox_widget.dart';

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

  const ExploreMapSplitView({
    super.key,
    required this.repo,
    required this.places,
    required this.selectedPlace,
    required this.onSelectPlace,
    required this.onOpenPlace,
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
  bool _showMobileSheet = false;

  @override
  void dispose() {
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
    return widget.places.where((p) {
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
                      style: GoogleFonts.poppins(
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
      time: '10:30 AM',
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
            badgeText: isSelected ? (t.stayDurationLabel ?? t.tag ?? 'Place') : '',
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
              badgeText: t.stayDurationLabel ?? t.tag ?? 'Place',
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
              title: '${lead.municipalityLabel} (${group.length} places)',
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

    final mapWidget = LakbayMapboxMap(
      key: _mapKey,
      repo: widget.repo,
      initialLat: startLat,
      initialLng: startLng,
      initialZoom: activePlace != null ? 10.2 : 8.5,
      markers: markers,
      selectedMarkerId: activePlace?.id,
      controlsBottomOffset: 168,
      compactControls: true,
      pinStyle: LakbayPinStyle.dots,
      animateRoute: false,
      onMarkerTap: (m) {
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
                    SizedBox(
                      width: 380,
                      child: _buildPlaceList(places, activePlace),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: mapWidget),
                  ],
                ),
              ),
            ],
          );
        }
        return Stack(
          children: [
            Positioned.fill(child: mapWidget),
            if (!_showMobileSheet)
              Positioned(
                top: 10,
                right: 12,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Material(
                      color: Colors.white.withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(18),
                      elevation: 2,
                      child: InkWell(
                        onTap: _openMobileFiltersSheet,
                        borderRadius: BorderRadius.circular(18),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.tune_rounded,
                                size: 15,
                                color: LakbayColors.tealDeep,
                              ),
                              if (_budgetFilter != 'All' ||
                                  _districtFilter != 'All') ...[
                                const SizedBox(width: 4),
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: const BoxDecoration(
                                    color: LakbayColors.cocoaOrange,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Material(
                      color: Colors.white.withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(18),
                      elevation: 2,
                      child: InkWell(
                        onTap: () => setState(() => _showMobileSheet = true),
                        borderRadius: BorderRadius.circular(18),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 7,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.view_list_rounded,
                                size: 15,
                                color: LakbayColors.tealDeep,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'List (${places.length})',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: LakbayColors.tealDeep,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (_showMobileSheet)
              Positioned(
                top: 10,
                right: 12,
                child: FilledButton.tonalIcon(
                  onPressed: () => setState(() => _showMobileSheet = false),
                  icon: const Icon(Icons.map_outlined, size: 16),
                  label: const Text('Cards', style: TextStyle(fontSize: 12)),
                ),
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
                      bottom: 14,
                      height: 142,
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

  void _openMobileFiltersSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Filter Map Places',
                  style: TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: LakbayColors.tealDeep,
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Budget',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: LakbayColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final b in const ['All', 'Free', 'Under ₱500', '₱500+'])
                      ChoiceChip(
                        label: Text(b),
                        selected: _budgetFilter == b,
                        onSelected: (_) {
                          setState(() => _budgetFilter = b);
                          setSheetState(() {});
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text(
                  'District / Area',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: LakbayColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final d in _districts)
                      ChoiceChip(
                        label: Text(d),
                        selected: _districtFilter == d,
                        onSelected: (_) {
                          setState(() => _districtFilter = d);
                          setSheetState(() {});
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFilterStrip(int placeCount) {
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        children: [
          ActionChip(
            visualDensity: VisualDensity.compact,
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
            onPressed: () =>
                setState(() => _showMobileSheet = !_showMobileSheet),
          ),
          const SizedBox(width: 8),
          for (final b in const ['All', 'Free', 'Under ₱500', '₱500+']) ...[
            ChoiceChip(
              visualDensity: VisualDensity.compact,
              label: Text(b, style: const TextStyle(fontSize: 11.5)),
              selected: _budgetFilter == b,
              onSelected: (_) => setState(() => _budgetFilter = b),
            ),
            const SizedBox(width: 6),
          ],
          const VerticalDivider(width: 12),
          for (final d in _districts) ...[
            ChoiceChip(
              visualDensity: VisualDensity.compact,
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
          style: GoogleFonts.poppins(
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
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      place.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [
                        place.municipalityLabel,
                        place.tag ?? 'Place',
                        if (place.entranceFee != null &&
                            place.entranceFee!.isNotEmpty)
                          place.entranceFee!,
                      ].join(' • '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: LakbayColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => widget.onOpenPlace(place),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            child: const Text(
                              'Details',
                              style: TextStyle(fontSize: 11.5),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () => _addPlaceToTrip(place),
                            style: FilledButton.styleFrom(
                              backgroundColor: LakbayColors.primary,
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            icon: const Icon(Icons.add_rounded, size: 14),
                            label: const Text(
                              'Add',
                              style: TextStyle(fontSize: 11.5),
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
  }
}
