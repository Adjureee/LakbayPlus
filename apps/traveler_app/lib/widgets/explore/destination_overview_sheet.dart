import 'package:flutter/material.dart';

import '../../models/commute.dart';
import '../../models/travel_models.dart';
import '../../models/weather_models.dart';
import '../../screens/commute_directions_screen.dart';
import '../../services/travel_repository.dart';
import '../../theme/lakbay_theme.dart';
import '../destination_memories_gallery.dart';
import '../lakbay_destination_media.dart';
import '../weather_forecast_card.dart';

/// Opens the flagship editorial Destination Overview modal sheet for any
/// Davao Region place from Explore.
Future<void> showDestinationOverviewSheet(
  BuildContext context, {
  required ExploreTrip place,
  required TravelRepository repo,
  required VoidCallback onAddToTrip,
  required VoidCallback onPlanWithAi,
  VoidCallback? onOpenFullTrip,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: LakbayColors.surfaceWhite,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _DestinationOverviewSheet(
      place: place,
      repo: repo,
      onAddToTrip: () {
        Navigator.of(ctx).pop();
        onAddToTrip();
      },
      onPlanWithAi: () {
        Navigator.of(ctx).pop();
        onPlanWithAi();
      },
      onOpenFullTrip: onOpenFullTrip == null
          ? null
          : () {
              Navigator.of(ctx).pop();
              onOpenFullTrip();
            },
    ),
  );
}

class _DestinationOverviewSheet extends StatefulWidget {
  final ExploreTrip place;
  final TravelRepository repo;
  final VoidCallback onAddToTrip;
  final VoidCallback onPlanWithAi;
  final VoidCallback? onOpenFullTrip;

  const _DestinationOverviewSheet({
    required this.place,
    required this.repo,
    required this.onAddToTrip,
    required this.onPlanWithAi,
    this.onOpenFullTrip,
  });

  @override
  State<_DestinationOverviewSheet> createState() =>
      _DestinationOverviewSheetState();
}

class _DestinationOverviewSheetState extends State<_DestinationOverviewSheet> {
  WeatherForecastBundle? _weather;
  List<CommuteRoute> _commuteRoutes = const [];
  bool _loadingCommutes = false;

  @override
  void initState() {
    super.initState();
    _loadWeather();
    _loadCommuteRoutes();
  }

  Future<void> _loadWeather() async {
    final res = await widget.repo.fetchDetailedWeather(
      lat: widget.place.lat,
      lng: widget.place.lng,
    );
    if (!mounted || res == null) return;
    setState(() => _weather = res);
  }

  Future<void> _loadCommuteRoutes() async {
    final destId = widget.place.apiDestinationId;
    if (destId == null) return;
    final cached = widget.repo.commuteRoutesForDestination(destId);
    if (cached.isNotEmpty) {
      setState(() => _commuteRoutes = cached);
      return;
    }
    setState(() => _loadingCommutes = true);
    final loaded = await widget.repo.ensureCommuteRoutesLoaded(destId);
    if (!mounted) return;
    setState(() {
      _commuteRoutes = loaded;
      _loadingCommutes = false;
    });
  }

  String _priceSummary(ExploreTrip p) {
    final fee = p.entranceFee?.trim();
    if (fee != null && fee.isNotEmpty) return fee;
    if (p.estimatedCostPhp != null) {
      return p.estimatedCostPhp! <= 0
          ? 'Free entry'
          : 'Est. ${widget.repo.formatCurrencyAmount(p.estimatedCostPhp!)}';
    }
    return 'Check fees on site';
  }

  String? _visitSummary(ExploreTrip p) {
    if (p.typicalVisitMinMinutes != null && p.typicalVisitMaxMinutes != null) {
      return '${(p.typicalVisitMinMinutes! / 60).toStringAsFixed(0)}–${(p.typicalVisitMaxMinutes! / 60).toStringAsFixed(0)} hrs';
    }
    switch (p.normalizedStayDurationType ?? p.stayDurationType) {
      case 'short':
      case 'quick_stop':
        return '1–2 hrs';
      case 'half_day':
        return 'Half day';
      case 'full_day':
        return 'Full day';
      case 'overnight':
        return 'Overnight';
      case 'multi_day':
        return 'Multi-day';
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.repo,
      builder: (context, _) {
        final place = widget.place;
        final visit = _visitSummary(place);
        final isPicked = widget.repo.isInTripBuilder(place.id);
        final isSaved = widget.repo.isTripInBucketList(place.id);

        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.86,
          minChildSize: 0.55,
          maxChildSize: 0.95,
          builder: (context, scrollCtrl) {
            return Column(
              children: [
                Expanded(
                  child: ListView(
                    controller: scrollCtrl,
                    padding: EdgeInsets.zero,
                    children: [
                  // Full-bleed hero media with top close button
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                    child: SizedBox(
                      height: 230,
                      width: double.infinity,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          LakbayDestinationMedia(
                            posterUrl: place.hasRemoteThumbnail
                                ? place.thumbnailUrl
                                : null,
                            assetPath: place.localAssetPath,
                            mediaUrl: place.mediaUrl,
                            mediaType: place.mediaType,
                            mediaDurationSeconds: place.mediaDurationSeconds,
                            category: place.tag,
                          ),
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Color(0x550D2E32),
                                  Color(0x000D2E32),
                                  Color(0xCC0D2E32),
                                ],
                                stops: [0.0, 0.45, 1.0],
                              ),
                            ),
                          ),
                          Positioned(
                            top: 8,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: Container(
                                width: 38,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.72),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            top: 12,
                            right: 12,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Material(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  shape: const CircleBorder(),
                                  child: IconButton(
                                    key: ValueKey('overview-heart-${place.id}'),
                                    tooltip: isSaved
                                        ? 'Remove from Saved places'
                                        : 'Save to Saved places',
                                    onPressed: () =>
                                        widget.repo.toggleBucketListTrip(place.id),
                                    icon: Icon(
                                      isSaved
                                          ? Icons.favorite_rounded
                                          : Icons.favorite_border_rounded,
                                      color: isSaved
                                          ? LakbayColors.cocoaOrange
                                          : Colors.white,
                                      size: 20,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Material(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  shape: const CircleBorder(),
                                  child: IconButton(
                                    tooltip: 'Close',
                                    onPressed: () => Navigator.of(context).pop(),
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      color: Colors.white,
                                      size: 20,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Positioned(
                            left: 18,
                            right: 18,
                            bottom: 16,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: LakbayColors.cocoaOrange,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    place.tag ?? 'Davao Region',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  place.title,
                                  style: const TextStyle(
                                    fontFamily: 'FigGrotesk',
                                    fontSize: 23,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                    height: 1.15,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // At-a-glance facts strip
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _FactChip(
                              icon: Icons.place_outlined,
                              label: place.municipalityLabel,
                            ),
                            if (visit != null)
                              _FactChip(
                                icon: Icons.schedule_rounded,
                                label: visit,
                              ),
                            _FactChip(
                              icon: Icons.payments_outlined,
                              label: _priceSummary(place),
                            ),
                            if (place.operatingHours != null &&
                                place.operatingHours!.trim().isNotEmpty)
                              _FactChip(
                                icon: Icons.access_time_rounded,
                                label: place.operatingHours!.trim(),
                              ),
                          ],
                        ),
                        if (place.description != null &&
                            place.description!.trim().isNotEmpty) ...[
                          const SizedBox(height: 16),
                          const Text(
                            'Overview',
                            style: TextStyle(
                              fontFamily: 'FigGrotesk',
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                              color: LakbayColors.tealDeep,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            place.description!.trim(),
                            style: const TextStyle(
                              fontSize: 13.5,
                              height: 1.5,
                              color: LakbayColors.textPrimary,
                            ),
                          ),
                        ],
                        if (_weather != null) ...[
                          const SizedBox(height: 16),
                          WeatherForecastCard(
                            locationLabel: place.municipalityLabel,
                            forecast: _weather!,
                            temperatureUnit: widget.repo.temperatureUnit,
                          ),
                        ],
                        if (_shouldShowCommuteSection(place)) ...[
                          const SizedBox(height: 16),
                          _buildGettingThereSection(context, place),
                        ],
                        if (place.apiDestinationId != null) ...[
                          const SizedBox(height: 16),
                          DestinationMemoriesGallery(
                            repo: widget.repo,
                            destinationId: place.apiDestinationId!,
                            destinationName: place.title,
                          ),
                        ],
                        if (widget.onOpenFullTrip != null) ...[
                          const SizedBox(height: 12),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: widget.onOpenFullTrip,
                              icon: const Icon(Icons.map_outlined, size: 17),
                              label: const Text('Open full day preview & map'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // Sticky thumb-zone CTA bar
            SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border(
                    top: BorderSide(color: LakbayColors.cardBorder),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                        ),
                        onPressed: widget.onPlanWithAi,
                        icon: const Icon(Icons.auto_awesome_rounded, size: 17),
                        label: const Text('Plan with AI'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: LakbayColors.primary,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 48),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                        ),
                        onPressed: widget.onAddToTrip,
                        icon: Icon(
                          isPicked ? Icons.check_rounded : Icons.add_rounded,
                          size: 18,
                        ),
                        label: Text(isPicked ? 'In Trip' : 'Add to Trip'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
      },
    );
  }

  bool _shouldShowCommuteSection(ExploreTrip p) {
    return (p.howToGetThere?.trim().isNotEmpty ?? false) ||
        (p.estimatedTravelTime?.trim().isNotEmpty ?? false) ||
        (p.transportAccessibility?.trim().isNotEmpty ?? false) ||
        (p.parkingNote?.trim().isNotEmpty ?? false) ||
        _commuteRoutes.isNotEmpty ||
        _loadingCommutes;
  }

  Widget _buildGettingThereSection(BuildContext context, ExploreTrip p) {
    final primaryRoute = _commuteRoutes.isNotEmpty ? _commuteRoutes.first : null;
    final fareLabel = primaryRoute != null &&
            primaryRoute.totalFarePerPersonPhp > 0
        ? widget.repo.formatCurrencyAmount(primaryRoute.totalFarePerPersonPhp)
        : null;
    final accessText = switch ((p.transportAccessibility ?? '').trim()) {
      'public_transit_accessible' => 'Accessible by public transit',
      'private_or_charter_only' => 'Private vehicle or charter recommended',
      'ferry_plus_land' => 'Ferry + land transfer required',
      _ => p.transportAccessibility?.trim(),
    };

    return Container(
      key: const ValueKey('destination-getting-there-card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: LakbayColors.canvasBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: LakbayColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.directions_bus_outlined,
                size: 18,
                color: LakbayColors.primary,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Getting There & Commute',
                  style: TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    color: LakbayColors.tealDeep,
                  ),
                ),
              ),
              if (p.apiDestinationId != null)
                TextButton(
                  onPressed: () {
                    final singleTrip = ItineraryTrip(
                      id: p.id,
                      title: p.title,
                      destination: p.municipalityLabel,
                      daysCount: 1,
                      centerLat: p.lat,
                      centerLng: p.lng,
                      heroAsset: p.localAssetPath,
                      remoteImageUrl:
                          p.hasRemoteThumbnail ? p.thumbnailUrl : null,
                      vibeTag: p.tag ?? 'Davao Region',
                      overviewText: p.description ?? '',
                      bestMonths: p.bestTimeToVisit ?? '',
                      avgTemp: '',
                      expertName: 'Lakbay catalog',
                      expertTip: p.travelNotes ?? '',
                      days: const [],
                      flights: const [],
                      hotels: const [],
                      backendDestinationId: p.apiDestinationId,
                    );
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => CommuteDirectionsScreen(
                          repo: widget.repo,
                          trip: singleTrip,
                          stops: [CommuteStopRef(p.apiDestinationId!, p.title)],
                        ),
                      ),
                    );
                  },
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.standard,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  child: const Text('Full guide'),
                ),
            ],
          ),
          if (accessText != null && accessText.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              accessText,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: LakbayColors.primaryDark,
              ),
            ),
          ],
          if (p.estimatedTravelTime != null &&
              p.estimatedTravelTime!.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Est. travel time: ${p.estimatedTravelTime!.trim()}',
              style: const TextStyle(
                fontSize: 12.5,
                color: LakbayColors.textSecondary,
              ),
            ),
          ],
          if (p.howToGetThere != null && p.howToGetThere!.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              p.howToGetThere!.trim(),
              style: const TextStyle(
                fontSize: 13,
                height: 1.4,
                color: LakbayColors.textPrimary,
              ),
            ),
          ],
          if (_loadingCommutes && primaryRoute == null)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(
                minHeight: 2,
                color: LakbayColors.primary,
                backgroundColor: LakbayColors.primaryLight,
              ),
            ),
          if (primaryRoute != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: LakbayColors.cardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          primaryRoute.startArea != null
                              ? 'From ${primaryRoute.startArea}'
                              : 'Verified commute legs',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: LakbayColors.tealDeep,
                          ),
                        ),
                      ),
                      if (fareLabel != null)
                        Text(
                          primaryRoute.fareComplete
                              ? '$fareLabel / pax'
                              : '$fareLabel+',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: LakbayColors.cocoaOrange,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  for (var i = 0; i < primaryRoute.steps.take(3).length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text(
                        '${i + 1}. ${primaryRoute.steps[i].instruction}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: LakbayColors.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (p.parkingNote != null && p.parkingNote!.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Parking: ${p.parkingNote!.trim()}',
              style: const TextStyle(
                fontSize: 12,
                color: LakbayColors.textMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _FactChip extends StatelessWidget {
  final IconData icon;
  final String label;

  const _FactChip({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: LakbayColors.canvasBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: LakbayColors.cardBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: LakbayColors.primary),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: LakbayColors.tealDeep,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
