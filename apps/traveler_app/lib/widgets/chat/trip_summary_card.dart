import 'package:flutter/material.dart';

import '../../core/trip_status.dart';
import '../../models/travel_models.dart';
import '../../services/route_summary.dart';
import '../../theme/lakbay_theme.dart';
import '../lakbay_image.dart';
import '../trip/trip_kpi_strip.dart';

/// The plan the assistant just made or changed, shown in the chat: "N DAYS · N
/// STOPS" over the cover photo, the title, the estimate, and one-tap
/// "Open Itinerary" and "View on Map" (docs/FLAGSHIP_UX_PLAN.md).
///
/// It states only what the trip holds: stops are counted from the plan, and an
/// unknown total says so. [note] and [extraActions] let a caller add what is
/// specific to it, such as "Built from Lakbay's catalog, without AI".
class TripSummaryCard extends StatelessWidget {
  final ItineraryTrip trip;
  final String estimateLabel;
  final VoidCallback onOpen;
  final VoidCallback onViewMap;
  final String? note;
  final Widget? bodyExtra;
  final List<Widget> extraActions;

  const TripSummaryCard({
    super.key,
    required this.trip,
    required this.estimateLabel,
    required this.onOpen,
    required this.onViewMap,
    this.note,
    this.bodyExtra,
    this.extraActions = const [],
  });

  /// "3 DAYS · 12 STOPS".
  static String countsLabel(ItineraryTrip trip) =>
      '${tripKpiCount(trip.daysCount, 'Day', 'Days')} · '
      '${tripKpiCount(TripStatus.stopCount(trip), 'Stop', 'Stops')}';

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: LakbayColors.cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            key: const ValueKey('trip-summary-open-cover'),
            onTap: onOpen,
            child: SizedBox(
              height: 140,
              width: double.infinity,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  LakbayNetworkOrAssetImage(
                    networkUrl: trip.remoteImageUrl,
                    assetPath: trip.heroAsset,
                    category: trip.vibeTag,
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x14000000), Color(0xB3071E26)],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 10,
                    left: 10,
                    right: 10,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: LakbayColors.primary,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          countsLabel(trip),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 10,
                    child: Text(
                      trip.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontWeight: FontWeight.w700,
                        fontSize: 17,
                        color: Colors.white,
                        height: 1.15,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (note != null) ...[
                  Text(
                    note!,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                  const SizedBox(height: 4),
                ],
                Text(
                  estimateLabel,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: LakbayColors.textSecondary,
                  ),
                ),
                if ((trip.routeDurationMinutes ?? 0) > 0 ||
                    trip.avgTemp.trim().isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    children: [
                      if ((trip.routeDurationMinutes ?? 0) > 0)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.alt_route_rounded,
                              size: 14,
                              color: LakbayColors.tealDeep,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${RouteSummaryText.durationText(trip.routeDurationMinutes!)} travel',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: LakbayColors.tealDeep,
                              ),
                            ),
                          ],
                        ),
                      if (trip.avgTemp.trim().isNotEmpty)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (trip.wmoWeatherCode != null) ...[
                              Image.asset(
                                'assets/png/weather/${trip.wmoWeatherCode}.png',
                                width: 15,
                                height: 15,
                                errorBuilder: (_, _, _) => const Icon(
                                  Icons.wb_sunny_outlined,
                                  size: 14,
                                  color: LakbayColors.primary,
                                ),
                              ),
                              const SizedBox(width: 4),
                            ] else ...[
                              const Icon(
                                Icons.wb_sunny_outlined,
                                size: 14,
                                color: LakbayColors.primary,
                              ),
                              const SizedBox(width: 4),
                            ],
                            Flexible(
                              child: Text(
                                trip.avgTemp,
                                maxLines: 1,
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
                    ],
                  ),
                ],
                if (bodyExtra != null) ...[
                  const SizedBox(height: 8),
                  bodyExtra!,
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        key: const ValueKey('trip-summary-open'),
                        onPressed: onOpen,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                        ),
                        icon: const Icon(Icons.event_note_rounded, size: 16),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Open Itinerary', style: TextStyle(fontSize: 13)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('trip-summary-map'),
                        onPressed: onViewMap,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                        ),
                        icon: const Icon(Icons.map_outlined, size: 16),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('View on Map', style: TextStyle(fontSize: 13)),
                        ),
                      ),
                    ),
                  ],
                ),
                if (extraActions.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: extraActions,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
