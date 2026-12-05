import 'package:flutter/material.dart';

import '../../models/commute.dart';
import '../../models/travel_models.dart';
import '../../services/travel_repository.dart';
import '../../theme/lakbay_theme.dart';
import '../origin_picker_sheet.dart';

/// Clean, scannable Commuter Route Guide & Expense Tracker summary card
/// grounded strictly in real trip/origin/transport data (zero hardcoded fares).
class CommuterRouteGuideCard extends StatelessWidget {
  final ItineraryTrip trip;
  final TravelRepository repo;
  final VoidCallback onOpenFullDirections;
  final VoidCallback onAddExpense;

  const CommuterRouteGuideCard({
    super.key,
    required this.trip,
    required this.repo,
    required this.onOpenFullDirections,
    required this.onAddExpense,
  });

  List<({String title, String detail, String fareLabel, double? farePhp})>
      _buildRealLegs() {
    final legs =
        <({String title, String detail, String fareLabel, double? farePhp})>[];
    final originLabel = repo.effectiveOriginLabel;

    final stops = trip.days
        .expand((d) => d.stops)
        .where((s) => s.category != 'stay')
        .take(4)
        .toList();
    var prev = originLabel;
    for (var i = 0; i < stops.length; i++) {
      final stop = stops[i];
      final destId = stop.destinationId;
      final routes = destId != null
          ? repo.commuteRoutesForDestination(destId)
          : const <CommuteRoute>[];
      final verifiedRoute = routes.isNotEmpty ? routes.first : null;
      final adminRates = destId != null
          ? repo.transportRatesForDestination(destId)
          : const <AdminTransportRate>[];

      String durText;
      String modeText;
      double? farePhp;

      if (verifiedRoute != null && verifiedRoute.steps.isNotEmpty) {
        final mins = verifiedRoute.minutesComplete && verifiedRoute.totalMinutes > 0
            ? verifiedRoute.totalMinutes
            : stop.travelFromPrevMinutes;
        durText = mins != null && mins > 0
            ? '~$mins mins'
            : 'See full guide';
        final vehicles = verifiedRoute.steps
            .where((s) => s.isRide)
            .map((s) => s.vehicleLabel)
            .toSet()
            .toList();
        modeText = vehicles.isNotEmpty
            ? vehicles.join(' + ')
            : 'Verified commute';
        farePhp = verifiedRoute.totalFarePerPersonPhp > 0
            ? verifiedRoute.totalFarePerPersonPhp
            : null;
      } else {
        durText = stop.travelFromPrevMinutes != null &&
                stop.travelFromPrevMinutes! > 0
            ? '~${stop.travelFromPrevMinutes} mins'
            : 'Route time via map';
        if (stop.isSeaCrossingFromPrev) {
          modeText = 'Ferry / Boat';
        } else if (adminRates.isNotEmpty) {
          modeText = adminRates.first.vehicleType;
          farePhp = adminRates.first.pricePhp > 0 ? adminRates.first.pricePhp : null;
        } else {
          modeText = 'Public transit';
        }
      }

      legs.add((
        title: '${i + 1}. $prev to ${stop.title}',
        detail: '$modeText · $durText',
        fareLabel: farePhp != null
            ? repo.formatCurrencyAmount(farePhp)
            : 'Fare unconfirmed',
        farePhp: farePhp,
      ));
      prev = stop.title;
    }
    return legs;
  }

  @override
  Widget build(BuildContext context) {
    final legs = _buildRealLegs();
    final knownFares = legs.where((l) => l.farePhp != null).toList();
    final knownTotal = knownFares.fold<double>(0.0, (s, l) => s + l.farePhp!);
    final allFaresKnown = legs.isNotEmpty && knownFares.length == legs.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const ValueKey('commuter-route-guide-card'),
          padding: const EdgeInsets.all(16),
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
                  const Icon(
                    Icons.directions_bus_rounded,
                    size: 18,
                    color: LakbayColors.primary,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Commuter Route Guide',
                      style: TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: onOpenFullDirections,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.standard,
                    ),
                    child: const Text('Full guide'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              InkWell(
                onTap: () => showOriginPickerSheet(context, repo),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: LakbayColors.primarySoft,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.location_on_rounded,
                        size: 15,
                        color: LakbayColors.cocoaOrange,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          repo.effectiveOriginLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: LakbayColors.tealDeep,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: LakbayColors.tealDeep,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Step-by-step commuter legs from your starting point, using catalog transit records.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: LakbayColors.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              if (legs.isEmpty)
                const Text(
                  'Add stops to this trip to see commuter legs.',
                  style: TextStyle(
                    fontSize: 13,
                    color: LakbayColors.textSecondary,
                  ),
                )
              else
                for (var i = 0; i < legs.length; i++)
                  _CommuterStepRow(
                    title: legs[i].title,
                    detail: legs[i].detail,
                    fareLabel: legs[i].fareLabel,
                    isKnownFare: legs[i].farePhp != null,
                    isLast: i == legs.length - 1,
                  ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: LakbayColors.cocoaOrange.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Text(
                        'Estimated Commuter Cost:',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: LakbayColors.tealDeep,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      knownFares.isEmpty
                          ? 'Fare unconfirmed'
                          : allFaresKnown
                              ? '${repo.formatCurrencyAmount(knownTotal)} / pax'
                              : '${repo.formatCurrencyAmount(knownTotal)}+ (partial)',
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: LakbayColors.cocoaOrange,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          key: const ValueKey('overview-expense-tracker-card'),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: LakbayColors.cardBorder),
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: LakbayColors.cocoaOrange.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.account_balance_wallet_rounded,
                  size: 19,
                  color: LakbayColors.cocoaOrange,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Expense Tracker',
                      style: TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                    if (trip.backendBudgetPhp != null &&
                        trip.backendBudgetPhp! > 0)
                      Text(
                        'Budget: ${repo.formatCurrencyAmount(trip.backendBudgetPhp!)}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: LakbayColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
              TextButton.icon(
                onPressed: onAddExpense,
                style: TextButton.styleFrom(
                  backgroundColor:
                      LakbayColors.cocoaOrange.withValues(alpha: 0.12),
                  foregroundColor: LakbayColors.cocoaOrange,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text(
                  'Add Expense',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CommuterStepRow extends StatelessWidget {
  final String title;
  final String detail;
  final String fareLabel;
  final bool isKnownFare;
  final bool isLast;

  const _CommuterStepRow({
    required this.title,
    required this.detail,
    required this.fareLabel,
    required this.isKnownFare,
    required this.isLast,
  });

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 24,
            child: Column(
              children: [
                Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: LakbayColors.cocoaOrange.withValues(alpha: 0.18),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: LakbayColors.cocoaOrange,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 3),
                      color: LakbayColors.cocoaOrange.withValues(alpha: 0.25),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontFamily: 'FigGrotesk',
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: LakbayColors.tealDeep,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          detail,
                          style: const TextStyle(
                            fontSize: 12,
                            color: LakbayColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    fareLabel,
                    style: TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontSize: isKnownFare ? 13 : 11.5,
                      fontWeight: FontWeight.w700,
                      color: isKnownFare
                          ? LakbayColors.cocoaOrange
                          : LakbayColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
