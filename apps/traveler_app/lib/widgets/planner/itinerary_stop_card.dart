import 'package:flutter/material.dart';

import '../../models/travel_models.dart';
import '../../theme/lakbay_theme.dart';

/// Vertical-first Day-by-Day stop card that gives titles, descriptions, and
/// local tips full horizontal width on compact phones instead of squeezing text
/// between side-by-side time columns and trailing icon buttons.
class ItineraryStopCard extends StatefulWidget {
  final ItineraryStop stop;
  final int dragIndex;
  final bool isFocused;
  final String? stayLengthLabel;
  final String? formattedCost;
  final VoidCallback onTapFocus;
  final VoidCallback onTogglePin;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  const ItineraryStopCard({
    super.key,
    required this.stop,
    required this.dragIndex,
    required this.isFocused,
    this.stayLengthLabel,
    this.formattedCost,
    required this.onTapFocus,
    required this.onTogglePin,
    required this.onEdit,
    required this.onRemove,
  });

  @override
  State<ItineraryStopCard> createState() => _ItineraryStopCardState();
}

class _ItineraryStopCardState extends State<ItineraryStopCard> {
  bool _expanded = false;

  String _categoryLabel(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'food':
        return 'Food';
      case 'transit':
        return 'Transit';
      case 'stay':
        return 'Stay';
      case 'rest':
        return 'Rest';
      default:
        return 'Stop';
    }
  }

  @override
  Widget build(BuildContext context) {
    final stop = widget.stop;
    final hasLongDesc = stop.description.trim().length > 120;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: widget.isFocused
            ? LakbayColors.primarySoft
            : LakbayColors.canvasBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: widget.isFocused
              ? LakbayColors.primary.withValues(alpha: 0.45)
              : LakbayColors.cardBorder,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: widget.onTapFocus,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Row 1: Compact top metadata + actions
              Row(
                children: [
                  ReorderableDragStartListener(
                    index: widget.dragIndex,
                    child: const Padding(
                      padding: EdgeInsets.only(right: 6),
                      child: Icon(
                        Icons.drag_indicator_rounded,
                        size: 18,
                        color: LakbayColors.textMuted,
                      ),
                    ),
                  ),
                  if (stop.time.trim().isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: LakbayColors.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        stop.durationMinutes != null
                            ? '${stop.time} · ${stop.durationMinutes}m'
                            : stop.time,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 11.5,
                          color: LakbayColors.tealDeep,
                        ),
                      ),
                    ),
                  if (stop.category.trim().isNotEmpty &&
                      stop.category != 'sightseeing') ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: LakbayColors.cardBorder),
                      ),
                      child: Text(
                        _categoryLabel(stop.category),
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: LakbayColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  IconButton(
                    tooltip: stop.isPinned
                        ? 'Unpin stop'
                        : 'Pin stop (keep during AI refine)',
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.all(4),
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    onPressed: widget.onTogglePin,
                    icon: Icon(
                      stop.isPinned
                          ? Icons.push_pin_rounded
                          : Icons.push_pin_outlined,
                      size: 16,
                      color: stop.isPinned
                          ? LakbayColors.primary
                          : LakbayColors.textMuted,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Edit stop',
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.all(4),
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    onPressed: widget.onEdit,
                    icon: const Icon(
                      Icons.edit_outlined,
                      size: 16,
                      color: LakbayColors.textMuted,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove stop',
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.all(4),
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    onPressed: widget.onRemove,
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 17,
                      color: LakbayColors.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              // Row 2: Full-width stop title
              Text(
                stop.title,
                style: const TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontWeight: FontWeight.w700,
                  fontSize: 15.5,
                  color: LakbayColors.tealDeep,
                  height: 1.25,
                ),
              ),
              // Row 3: Breathable description (expandable on tap when long)
              if (stop.description.trim().isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  stop.description,
                  maxLines: _expanded ? null : 3,
                  overflow:
                      _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.42,
                    color: LakbayColors.textSecondary,
                  ),
                ),
                if (hasLongDesc)
                  GestureDetector(
                    onTap: () => setState(() => _expanded = !_expanded),
                    child: Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        _expanded ? 'Show less' : 'Read more',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: LakbayColors.primary,
                        ),
                      ),
                    ),
                  ),
              ],
              if (stop.whyThisFits != null &&
                  stop.whyThisFits!.trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  'Why it fits: ${stop.whyThisFits}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontStyle: FontStyle.italic,
                    color: LakbayColors.tealDeep,
                    height: 1.35,
                  ),
                ),
              ],
              if (stop.localTip != null &&
                  stop.localTip!.trim().isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Tip: ${stop.localTip}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: LakbayColors.textSecondary,
                    height: 1.35,
                  ),
                ),
              ],
              // Row 4: Bottom cost & typical-visit metadata pills
              if (widget.stayLengthLabel != null ||
                  widget.formattedCost != null) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (widget.formattedCost != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: LakbayColors.cardBorder),
                        ),
                        child: Text(
                          widget.formattedCost!,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: LakbayColors.tealDeep,
                          ),
                        ),
                      ),
                    if (widget.stayLengthLabel != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: LakbayColors.cardBorder),
                        ),
                        child: Text(
                          'Typical visit: ${widget.stayLengthLabel!}',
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
            ],
          ),
        ),
      ),
    );
  }
}
