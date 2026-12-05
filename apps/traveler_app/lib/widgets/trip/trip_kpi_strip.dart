import 'package:flutter/material.dart';

import '../../theme/lakbay_theme.dart';

/// How much of a budget an estimate uses. Null when either number is unknown,
/// so the bar is never drawn from a guess.
class TripBudgetUse {
  final double fraction; // 0..1, capped for drawing
  final bool over;
  final double differencePhp; // positive when over budget, else what is left

  const TripBudgetUse._(this.fraction, this.over, this.differencePhp);

  static TripBudgetUse? of(double? estimatedPhp, double? budgetPhp) {
    if (estimatedPhp == null ||
        budgetPhp == null ||
        estimatedPhp <= 0 ||
        budgetPhp <= 0) {
      return null;
    }
    return TripBudgetUse._(
      (estimatedPhp / budgetPhp).clamp(0.0, 1.0).toDouble(),
      estimatedPhp > budgetPhp,
      (estimatedPhp - budgetPhp).abs(),
    );
  }
}

/// "3 DAYS", "1 STOP", "2 TRAVELERS".
String tripKpiCount(int count, String singular, String plural) =>
    '$count ${(count == 1 ? singular : plural).toUpperCase()}';

/// The numbers a traveler checks first on a trip: days, stops, travelers, the
/// estimated total, and how it sits against the budget (docs/FLAGSHIP_UX_PLAN.md).
///
/// It draws only what it is given. An unknown traveler count shows a dash, an
/// unknown total says so, and the budget bar appears only when both the estimate
/// and the budget are known.
class TripKpiStrip extends StatelessWidget {
  final int days;
  final int stops;
  final int? travelers;
  final String? estimateLabel;
  final TripBudgetUse? budget;
  final String? budgetLabel;
  final VoidCallback? onAskAi;

  const TripKpiStrip({
    super.key,
    required this.days,
    required this.stops,
    required this.travelers,
    this.estimateLabel,
    this.budget,
    this.budgetLabel,
    this.onAskAi,
  });

  @override
  Widget build(BuildContext context) {
    final over = budget?.over ?? false;
    return Container(
      color: Colors.white,
      // Kept tight: on a 360 x 800 phone this strip and the cover decide how much of the
      // trip shows before the first scroll. The 48 px "Ask AI" row supplies its own air.
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: const BoxDecoration(
              border: Border.symmetric(
                horizontal: BorderSide(color: LakbayColors.cardBorder),
              ),
            ),
            child: Row(
              children: [
                _cell(tripKpiCount(days, 'Day', 'Days')),
                _hairline(),
                _cell(tripKpiCount(stops, 'Stop', 'Stops')),
                _hairline(),
                _cell(
                  travelers == null
                      ? '— TRAVELERS'
                      : tripKpiCount(travelers!, 'Traveler', 'Travelers'),
                ),
              ],
            ),
          ),
          if (estimateLabel != null || onAskAi != null)
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (estimateLabel != null)
                  Expanded(
                    child: Text(
                      estimateLabel!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                  )
                else
                  const Spacer(),
                if (onAskAi != null)
                  TextButton.icon(
                    key: const ValueKey('ask-ai-refine'),
                    onPressed: onAskAi,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 48),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: LakbayColors.primary,
                    ),
                    icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                    label: const Text(
                      'Ask AI to refine',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ),
              ],
            ),
          if (budget != null) ...[
            const SizedBox(height: 2),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                key: const ValueKey('budget-bar'),
                value: budget!.fraction,
                minHeight: 6,
                backgroundColor: LakbayColors.tealWash,
                color: over ? LakbayColors.cocoaOrange : LakbayColors.successGreen,
              ),
            ),
            if (budgetLabel != null) ...[
              const SizedBox(height: 2),
              Text(
                budgetLabel!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: over
                      ? LakbayColors.cocoaOrange
                      : LakbayColors.textSecondary,
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  static Widget _cell(String text) => Expanded(
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              text,
              maxLines: 1,
              style: const TextStyle(
                fontSize: 12,
                letterSpacing: 0.8,
                fontWeight: FontWeight.w800,
                color: LakbayColors.tealDeep,
              ),
            ),
          ),
        ),
      );

  static Widget _hairline() =>
      Container(width: 1, height: 24, color: LakbayColors.cardBorder);
}

/// The pinned underline tab row under the trip header.
class TripTabsHeader extends SliverPersistentHeaderDelegate {
  final TabController controller;
  final List<String> labels;

  const TripTabsHeader({required this.controller, required this.labels});

  @override
  double get minExtent => 48;
  @override
  double get maxExtent => 48;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Material(
      color: Colors.white,
      elevation: overlapsContent ? 1 : 0,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: LakbayColors.cardBorder)),
        ),
        child: TabBar(
          controller: controller,
          indicatorColor: LakbayColors.primary,
          indicatorWeight: 3,
          indicatorSize: TabBarIndicatorSize.label,
          labelColor: LakbayColors.tealDeep,
          unselectedLabelColor: LakbayColors.textMuted,
          labelPadding: const EdgeInsets.symmetric(horizontal: 6),
          labelStyle: const TextStyle(
            fontFamily: 'FigGrotesk',
            fontWeight: FontWeight.w700,
            fontSize: 13.5,
          ),
          // Three equal tabs on a 360 px phone are about 120 px wide: shrink a long
          // label to fit instead of cutting it off.
          tabs: [
            for (final label in labels)
              Tab(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label, maxLines: 1),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant TripTabsHeader old) =>
      old.controller != controller || old.labels != labels;
}
