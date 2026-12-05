import 'package:flutter/material.dart';

import '../../models/travel_models.dart';
import '../../theme/lakbay_theme.dart';
import '../place_photo_placeholder.dart';

/// One stop of a day, as a compact row: a 56x56 photo, the title, a one-line
/// subtitle (kind, district, time), one price pill and a chevron. Tapping the
/// chevron opens the details and the edit actions in place, so nothing the old
/// tall card offered is lost; tapping the row still focuses the stop on the map,
/// and a long press starts a reorder.
class ItineraryStopCard extends StatefulWidget {
  final ItineraryStop stop;
  final int dragIndex;
  final bool isFocused;
  final String? stayLengthLabel;

  /// The photo, when the stop is a known catalog place. Without it the row
  /// shows an illustration for the kind of stop, never another place's photo.
  final Widget? thumbnail;

  /// The kind of place ("Waterfall") and its district, when the catalog has them.
  final String? kindLabel;
  final String? district;

  /// "~₱1,200" for an estimate, "Free" only when the catalog says so; null when
  /// no price is known, so an unknown price is never drawn as a number or free.
  final String? priceLabel;
  final bool isFree;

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
    this.thumbnail,
    this.kindLabel,
    this.district,
    this.priceLabel,
    this.isFree = false,
    required this.onTapFocus,
    required this.onTogglePin,
    required this.onEdit,
    required this.onRemove,
  });

  /// "Waterfall · Davao City · 9:00 AM": the parts that exist, once each.
  static String subtitleFor({
    required String kind,
    String? district,
    String? time,
  }) {
    final seen = <String>{};
    final parts = <String>[];
    for (final raw in [kind, district ?? '', time ?? '']) {
      final text = raw.trim();
      if (text.isNotEmpty && seen.add(text.toLowerCase())) parts.add(text);
    }
    return parts.join(' · ');
  }

  @override
  State<ItineraryStopCard> createState() => _ItineraryStopCardState();
}

class _ItineraryStopCardState extends State<ItineraryStopCard> {
  bool _expanded = false;
  bool _descriptionOpen = false;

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
    final kind = (widget.kindLabel ?? '').trim().isNotEmpty
        ? widget.kindLabel!
        : _categoryLabel(stop.category);
    final subtitle = ItineraryStopCard.subtitleFor(
      kind: kind,
      district: widget.district,
      time: stop.time,
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: widget.isFocused ? LakbayColors.primarySoft : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: widget.isFocused
              ? LakbayColors.primary.withValues(alpha: 0.45)
              : LakbayColors.cardBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ReorderableDelayedDragStartListener(
            index: widget.dragIndex,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: widget.onTapFocus,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: widget.thumbnail ??
                            PlacePhotoPlaceholder(
                              category: kind,
                              width: 44,
                              height: 44,
                            ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  stop.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontFamily: 'FigGrotesk',
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14.5,
                                    color: LakbayColors.tealDeep,
                                    height: 1.2,
                                  ),
                                ),
                              ),
                              if (stop.isPinned)
                                const Padding(
                                  padding: EdgeInsets.only(left: 4),
                                  child: Icon(
                                    Icons.push_pin_rounded,
                                    size: 13,
                                    color: LakbayColors.primary,
                                  ),
                                ),
                            ],
                          ),
                          if (subtitle.isNotEmpty || widget.priceLabel != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: LakbayColors.textSecondary,
                                      ),
                                    ),
                                  ),
                                  if (widget.priceLabel != null) ...[
                                    const SizedBox(width: 6),
                                    _PricePill(
                                      label: widget.priceLabel!,
                                      isFree: widget.isFree,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: _expanded ? 'Hide details' : 'Show details',
                      visualDensity: VisualDensity.standard,
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints(minWidth: 32, minHeight: 40),
                      onPressed: () => setState(() => _expanded = !_expanded),
                      icon: AnimatedRotation(
                        turns: _expanded ? 0.25 : 0,
                        duration: const Duration(milliseconds: 180),
                        child: const Icon(
                          Icons.chevron_right_rounded,
                          color: LakbayColors.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_expanded) _buildDetails(stop),
        ],
      ),
    );
  }

  Widget _buildDetails(ItineraryStop stop) {
    final hasLongDesc = stop.description.trim().length > 120;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (stop.time.trim().isNotEmpty)
                _MetaPill(
                  text: stop.durationMinutes != null
                      ? '${stop.time} · ${stop.durationMinutes}m'
                      : stop.time,
                  strong: true,
                ),
              if (widget.stayLengthLabel != null)
                _MetaPill(text: widget.stayLengthLabel!),
              if (stop.timeBasis == 'confirmed')
                const _MetaPill(text: 'Confirmed schedule')
              else if (stop.timeBasis == 'provisional')
                const _MetaPill(text: 'Provisional time')
              else if (stop.timeBasis == 'unknown' ||
                  stop.time == 'Time unconfirmed')
                const _MetaPill(text: 'Schedule unconfirmed'),
              if (stop.legBasis == 'estimated')
                const _MetaPill(text: 'Est. transit time'),
            ],
          ),
          if (stop.description.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              stop.description,
              maxLines: _descriptionOpen ? null : 3,
              overflow:
                  _descriptionOpen ? TextOverflow.visible : TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                height: 1.42,
                color: LakbayColors.textSecondary,
              ),
            ),
            if (hasLongDesc)
              GestureDetector(
                onTap: () => setState(() => _descriptionOpen = !_descriptionOpen),
                child: Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    _descriptionOpen ? 'Show less' : 'Read more',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: LakbayColors.primary,
                    ),
                  ),
                ),
              ),
          ],
          if (stop.whyThisFits != null && stop.whyThisFits!.trim().isNotEmpty) ...[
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
          if (stop.localTip != null && stop.localTip!.trim().isNotEmpty) ...[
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
          const SizedBox(height: 4),
          Row(
            children: [
              ReorderableDragStartListener(
                index: widget.dragIndex,
                child: const Padding(
                  padding: EdgeInsets.all(6),
                  child: Icon(
                    Icons.drag_indicator_rounded,
                    size: 18,
                    color: LakbayColors.textMuted,
                  ),
                ),
              ),
              const Spacer(),
              _action(
                stop.isPinned ? 'Unpin stop' : 'Pin stop (keep during AI refine)',
                stop.isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                widget.onTogglePin,
                color: stop.isPinned ? LakbayColors.primary : LakbayColors.textMuted,
              ),
              _action('Edit stop', Icons.edit_outlined, widget.onEdit),
              _action('Remove stop', Icons.close_rounded, widget.onRemove),
            ],
          ),
        ],
      ),
    );
  }

  Widget _action(
    String tooltip,
    IconData icon,
    VoidCallback onPressed, {
    Color color = LakbayColors.textMuted,
  }) {
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.standard,
      padding: const EdgeInsets.all(4),
      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
      onPressed: onPressed,
      icon: Icon(icon, size: 18, color: color),
    );
  }
}

class _PricePill extends StatelessWidget {
  final String label;
  final bool isFree;

  const _PricePill({required this.label, required this.isFree});

  @override
  Widget build(BuildContext context) {
    final color = isFree ? LakbayColors.successGreen : LakbayColors.tealDeep;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 84),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: isFree ? color.withValues(alpha: 0.12) : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isFree ? color.withValues(alpha: 0.4) : LakbayColors.cardBorder,
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  final String text;
  final bool strong;

  const _MetaPill({required this.text, this.strong = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: strong
            ? LakbayColors.primary.withValues(alpha: 0.12)
            : LakbayColors.canvasBg,
        borderRadius: BorderRadius.circular(8),
        border: strong ? null : Border.all(color: LakbayColors.cardBorder),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
          color: strong ? LakbayColors.tealDeep : LakbayColors.textSecondary,
        ),
      ),
    );
  }
}
