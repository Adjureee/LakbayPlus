import 'package:flutter/material.dart';

import '../../models/travel_models.dart';
import '../../theme/lakbay_theme.dart';
import '../../core/day_labels.dart';
import '../../services/route_optimizer.dart';

/// Comparable, scannable AI itinerary option cards + full day-by-day comparison
/// bottom sheet so travelers can evaluate pace, budget fit, stop counts, and
/// highlights before saving an option.
class AiOptionComparisonSheet extends StatefulWidget {
  final List<AiItineraryOptionDraft> options;
  final ValueChanged<AiItineraryOptionDraft> onSelectOption;

  const AiOptionComparisonSheet({
    super.key,
    required this.options,
    required this.onSelectOption,
  });

  static Future<void> show(
    BuildContext context, {
    required List<AiItineraryOptionDraft> options,
    required ValueChanged<AiItineraryOptionDraft> onSelectOption,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: LakbayColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => AiOptionComparisonSheet(
        options: options,
        onSelectOption: onSelectOption,
      ),
    );
  }

  @override
  State<AiOptionComparisonSheet> createState() =>
      _AiOptionComparisonSheetState();
}

class _AiOptionComparisonSheetState extends State<AiOptionComparisonSheet> {
  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    final options = widget.options;
    if (options.isEmpty) return const SizedBox.shrink();
    final active = options[_selectedIndex.clamp(0, options.length - 1)];
    final trip = active.trip;
    final totalStops =
        trip.days.fold<int>(0, (sum, d) => sum + d.stops.length);
    final budget = trip.backendBudgetPhp;
    final cost = active.estimatedTotalCostPhp;
    final overBudget = active.isOverBudget || (budget != null && budget > 0 && cost > budget);

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.84,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: LakbayColors.cardBorder,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Compare Itinerary Options',
                style: const TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: LakbayColors.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < options.length; i++) ...[
                      ChoiceChip(
                        label: Text(
                          'Option ${options[i].optionNumber} • ₱${options[i].estimatedTotalCostPhp.round()}',
                        ),
                        selected: _selectedIndex == i,
                        onSelected: (_) => setState(() => _selectedIndex = i),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: LakbayColors.canvasBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: LakbayColors.cardBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      active.title,
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: LakbayColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      active.summary,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: LakbayColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _MetricPill(
                          icon: Icons.calendar_today_rounded,
                          label: '${DayLabels.count(trip.days.length)} • ${DayLabels.countOf(totalStops, 'stop')}',
                        ),
                        _MetricPill(
                          icon: Icons.speed_rounded,
                          label: '${TripPace.fromKey(trip.pace).label} pace',
                        ),
                        _MetricPill(
                          icon: Icons.payments_outlined,
                          label: budget != null && budget > 0
                              ? 'Est. ₱${cost.round()} / ₱${budget.round()}'
                              : 'Est. ₱${cost.round()}',
                          highlightColor:
                              overBudget ? Colors.deepOrange : LakbayColors.successGreen,
                        ),
                        if (trip.seaCrossings.isNotEmpty)
                          _MetricPill(
                            icon: Icons.directions_boat_rounded,
                            label: '${trip.seaCrossings.length} ferry leg(s)',
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ListView.separated(
                  itemCount: trip.days.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, dayIdx) {
                    final day = trip.days[dayIdx];
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: LakbayColors.cardBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Day ${day.dayNumber} — ${day.cityTitle}',
                            style: const TextStyle(
                              fontFamily: 'FigGrotesk',
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: LakbayColors.tealDeep,
                            ),
                          ),
                          if (day.summary.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              day.summary,
                              style: const TextStyle(
                                fontSize: 12,
                                color: LakbayColors.textSecondary,
                              ),
                            ),
                          ],
                          const SizedBox(height: 6),
                          for (final s in day.stops)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 58,
                                    child: Text(
                                      s.time,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: LakbayColors.tealAccent,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${s.title}${s.durationMinutes != null ? ' (${s.durationMinutes}m)' : ''}',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        if (s.whyThisFits != null &&
                                            s.whyThisFits!.isNotEmpty)
                                          Text(
                                            s.whyThisFits!,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: LakbayColors.textSecondary,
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
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onSelectOption(active);
                  },
                  icon: const Icon(Icons.bookmark_added_outlined),
                  label: Text('Use Option ${active.optionNumber}'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetricPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? highlightColor;

  const _MetricPill({
    required this.icon,
    required this.label,
    this.highlightColor,
  });

  @override
  Widget build(BuildContext context) {
    final fg = highlightColor ?? LakbayColors.tealDeep;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
