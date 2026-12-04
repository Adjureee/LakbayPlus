import 'package:flutter/material.dart';

import '../../models/travel_models.dart';
import '../../theme/lakbay_theme.dart';
import '../lakbay_image.dart';

/// Pinned above the chat composer while a plan exists in the conversation: the
/// trip being refined, with a few follow-ups that stay in the app. "View map"
/// opens the map at once. "Add stops" and "Adjust budget" only start the
/// sentence in the composer, so nothing is sent to the AI until the traveler
/// finishes it and taps send.
class TripContextBar extends StatelessWidget {
  final ItineraryTrip trip;
  final bool compact; // true while the keyboard is open: the pill alone
  final bool isDraft;
  final VoidCallback onDismiss;
  final VoidCallback onAddStops;
  final VoidCallback onAdjustBudget;
  final VoidCallback onViewMap;

  const TripContextBar({
    super.key,
    required this.trip,
    required this.onDismiss,
    required this.onAddStops,
    required this.onAdjustBudget,
    required this.onViewMap,
    this.compact = false,
    this.isDraft = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('trip-context-bar'),
      margin: const EdgeInsets.fromLTRB(14, 4, 14, 0),
      padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: LakbayColors.cardBorder),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LakbayNetworkOrAssetImage(
                  networkUrl: trip.remoteImageUrl,
                  assetPath: trip.heroAsset,
                  category: trip.vibeTag,
                  width: 28,
                  height: 28,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${isDraft ? 'Draft' : 'Refining'}: ${trip.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: LakbayColors.tealDeep,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Stop refining this trip',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                onPressed: onDismiss,
                icon: const Icon(Icons.close_rounded, size: 18, color: LakbayColors.textMuted),
              ),
            ],
          ),
          if (!compact)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  _chip('Add stops', Icons.add_location_alt_outlined, onAddStops),
                  const SizedBox(width: 6),
                  _chip('Adjust budget', Icons.savings_outlined, onAdjustBudget),
                  const SizedBox(width: 6),
                  _chip('View map', Icons.map_outlined, onViewMap),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _chip(String label, IconData icon, VoidCallback onTap) {
    return ActionChip(
      avatar: Icon(icon, size: 15, color: LakbayColors.tealDeep),
      label: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      backgroundColor: LakbayColors.primarySoft,
      side: const BorderSide(color: LakbayColors.cardBorder),
      onPressed: onTap,
    );
  }
}
