import 'package:flutter/material.dart';

import '../../services/travel_repository.dart';
import '../../theme/lakbay_theme.dart';

/// Wanderlog/Mindtrip-style pre-generation "Recipe Card" modal that resolves
/// unconfirmed trip logistics (`return_to_origin`, transport/road routing,
/// departure time, pace, and cost scope) *before* generating the itinerary.
Future<bool> showTripPreflightSheet(
  BuildContext context, {
  required TravelRepository repo,
}) async {
  final confirmed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: LakbayColors.surfaceWhite,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _TripPreflightSheet(repo: repo),
  );
  return confirmed == true;
}

class _TripPreflightSheet extends StatefulWidget {
  final TravelRepository repo;

  const _TripPreflightSheet({required this.repo});

  @override
  State<_TripPreflightSheet> createState() => _TripPreflightSheetState();
}

class _TripPreflightSheetState extends State<_TripPreflightSheet> {
  late bool _returnToOrigin;
  late String _travelMode;
  late bool _optimizeOrder;
  late String _departureTime;
  late String _pace;
  DateTime? _startDate;
  late bool _attractionsOnlyBudget;
  late TextEditingController _foodCtrl;
  late TextEditingController _transportCtrl;

  @override
  void initState() {
    super.initState();
    final state = widget.repo.planningStateView;
    _returnToOrigin = state['return_to_origin'] as bool? ?? true;
    final routePref = state['route_preferences'] as Map<String, dynamic>?;
    final savedMode = routePref?['travel_mode']?.toString();
    _travelMode = savedMode == 'public_transport'
        ? 'public_transport'
        : (widget.repo.preferredTravelMode == 'public_transport'
              ? 'public_transport'
              : 'driving');
    _optimizeOrder = routePref?['optimize_order'] as bool? ?? false;
    _departureTime = state['departure_time']?.toString() ?? '08:00:00';
    _pace = state['pace']?.toString() ?? widget.repo.builderPace.key;

    final rawDate = state['travel_start_date']?.toString();
    if (rawDate != null && rawDate.isNotEmpty) {
      _startDate = DateTime.tryParse(rawDate);
    }
    _startDate ??= widget.repo.activePlanningStartDate;

    final existingAllowances =
        (state['cost_allowances'] as List?)?.whereType<Map>().toList() ??
        const [];
    final foodMap = existingAllowances
        .where((e) => e['category'] == 'food')
        .firstOrNull;
    final transportMap = existingAllowances
        .where((e) => e['category'] == 'transportation')
        .firstOrNull;
    final foodVal = double.tryParse((foodMap?['amount'] ?? '').toString()) ?? 0;
    final transVal =
        double.tryParse((transportMap?['amount'] ?? '').toString()) ?? 0;
    _attractionsOnlyBudget = foodVal <= 0 && transVal <= 0;
    _foodCtrl = TextEditingController(
      text: foodVal > 0 ? foodVal.toStringAsFixed(0) : '',
    );
    _transportCtrl = TextEditingController(
      text: transVal > 0 ? transVal.toStringAsFixed(0) : '',
    );
  }

  @override
  void dispose() {
    _foodCtrl.dispose();
    _transportCtrl.dispose();
    super.dispose();
  }

  String _formatDate(DateTime d) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[d.month - 1]} ${d.day}, ${d.year}';
  }

  Future<void> _pickStartDate() async {
    final now = DateTime.now();
    final initial = _startDate ?? now.add(const Duration(days: 1));
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(DateTime(now.year, now.month, now.day))
          ? DateTime(now.year, now.month, now.day)
          : initial,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null && mounted) {
      setState(() => _startDate = picked);
    }
  }

  void _confirm() {
    final food = _attractionsOnlyBudget
        ? 0.0
        : (double.tryParse(_foodCtrl.text.trim()) ?? 0.0);
    final transport = _attractionsOnlyBudget
        ? 0.0
        : (double.tryParse(_transportCtrl.text.trim()) ?? 0.0);

    widget.repo.applyPreflightChoices(
      returnToOrigin: _returnToOrigin,
      travelMode: _travelMode,
      optimizeOrder: _optimizeOrder,
      departureTime: _departureTime,
      pace: _pace,
      startDate: _startDate,
      attractionsOnlyBudget: _attractionsOnlyBudget,
      foodAllowancePhp: food,
      transportAllowancePhp: transport,
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.repo.planningStateView;
    final days = (state['day_count'] as num?)?.toInt() ?? 1;
    final travelers = (state['traveler_count'] as num?)?.toInt() ?? 1;
    final budgetPhp = TravelRepository.computeWholeTripBudgetPhp(state);
    final originLabel = widget.repo.originShortName.isNotEmpty
        ? widget.repo.originShortName
        : (widget.repo.resolvedOriginLabel ?? 'Davao Region origin');

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.94,
          minChildSize: 0.55,
          maxChildSize: 0.94,
          builder: (context, scrollCtrl) => Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: LakbayColors.cardBorder,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              Expanded(
                child: ListView(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: LakbayColors.primaryLight,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(
                            Icons.fact_check_outlined,
                            color: LakbayColors.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Confirm Your Plan Details',
                                style: TextStyle(
                                  fontFamily: 'FigGrotesk',
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: LakbayColors.tealDeep,
                                ),
                              ),
                              Text(
                                'Confirm your dates, pace and budget, then we will build the trip.',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: LakbayColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: LakbayColors.canvasBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: LakbayColors.cardBorder),
                      ),
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 6,
                        children: [
                          _SummaryTag(
                            icon: Icons.place_outlined,
                            text: _placesText(widget.repo.chatPickCount, days),
                          ),
                          _SummaryTag(
                            icon: Icons.calendar_today_outlined,
                            text: '$days ${days == 1 ? 'day' : 'days'}',
                          ),
                          _SummaryTag(
                            icon: Icons.group_outlined,
                            text:
                                '$travelers ${travelers == 1 ? 'traveler' : 'travelers'}',
                          ),
                          if (budgetPhp != null)
                            _SummaryTag(
                              icon: Icons.payments_outlined,
                              text: widget.repo.formatCurrencyAmount(budgetPhp),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    _sectionTitle('1. Start Date, Departure & Pace'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ActionChip(
                          avatar: const Icon(Icons.event_outlined, size: 16),
                          label: Text(
                            _startDate == null
                                ? 'Choose start date (optional)'
                                : _formatDate(_startDate!),
                          ),
                          onPressed: _pickStartDate,
                        ),
                        for (final (val, label) in const [
                          ('07:00:00', '07:00 AM'),
                          ('08:00:00', '08:00 AM'),
                          ('09:00:00', '09:00 AM'),
                          ('10:00:00', '10:00 AM'),
                        ])
                          ChoiceChip(
                            label: Text(label),
                            selected: _departureTime == val,
                            onSelected: (_) =>
                                setState(() => _departureTime = val),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final p in const ['relaxed', 'balanced', 'packed'])
                          ChoiceChip(
                            label: Text(
                              '${p[0].toUpperCase()}${p.substring(1)} pace',
                            ),
                            selected: _pace == p,
                            onSelected: (_) => setState(() => _pace = p),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _sectionTitle('2. Route & Return Format ($originLabel)'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          key: const ValueKey('preflight-roundtrip'),
                          label: const Text('Round-trip (return to start)'),
                          selected: _returnToOrigin,
                          onSelected: (_) =>
                              setState(() => _returnToOrigin = true),
                        ),
                        ChoiceChip(
                          key: const ValueKey('preflight-oneway'),
                          label: const Text('One-way (end at last stop)'),
                          selected: !_returnToOrigin,
                          onSelected: (_) =>
                              setState(() => _returnToOrigin = false),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _sectionTitle('3. How you will travel'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          key: const ValueKey('preflight-mode-driving'),
                          avatar: const Icon(
                            Icons.directions_car_outlined,
                            size: 16,
                          ),
                          label: const Text('Private vehicle'),
                          selected: _travelMode == 'driving',
                          onSelected: (_) =>
                              setState(() => _travelMode = 'driving'),
                        ),
                        ChoiceChip(
                          key: const ValueKey('preflight-mode-transit'),
                          avatar: const Icon(
                            Icons.directions_bus_outlined,
                            size: 16,
                          ),
                          label: const Text('Public transit / Commute'),
                          selected: _travelMode == 'public_transport',
                          onSelected: (_) =>
                              setState(() => _travelMode = 'public_transport'),
                        ),
                      ],
                    ),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      value: _optimizeOrder,
                      onChanged: (v) => setState(() => _optimizeOrder = v),
                      title: const Text(
                        'Optimize stop order for shortest road travel',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: const Text(
                        'Uses live road routes instead of straight-line estimates.',
                        style: TextStyle(
                          fontSize: 12,
                          color: LakbayColors.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    _sectionTitle('4. Cost & Budget Scope'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          key: const ValueKey('preflight-scope-fees-only'),
                          label: const Text('Entrance & tour fees only'),
                          selected: _attractionsOnlyBudget,
                          onSelected: (_) =>
                              setState(() => _attractionsOnlyBudget = true),
                        ),
                        ChoiceChip(
                          key: const ValueKey(
                            'preflight-scope-include-allowances',
                          ),
                          label: const Text('Include food & transit allowance'),
                          selected: !_attractionsOnlyBudget,
                          onSelected: (_) =>
                              setState(() => _attractionsOnlyBudget = false),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_attractionsOnlyBudget)
                      const Text(
                        'Meals and fuel/fares are excluded by choice — only verified attraction and tour fees count toward your subtotal.',
                        style: TextStyle(
                          fontSize: 12,
                          color: LakbayColors.textSecondary,
                        ),
                      )
                    else
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _foodCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: const InputDecoration(
                                labelText: 'Food budget (₱)',
                                hintText: 'e.g. 800',
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _transportCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: const InputDecoration(
                                labelText: 'Transit / Fuel (₱)',
                                hintText: 'e.g. 600',
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(
                    top: BorderSide(color: LakbayColors.cardBorder),
                  ),
                ),
                child: Row(
                  children: [
                    TextButton(
                      key: const ValueKey('preflight-cancel-btn'),
                      onPressed: () => Navigator.of(context).pop(false),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        key: const ValueKey('preflight-confirm-btn'),
                        onPressed: _confirm,
                        icon: const Icon(Icons.route_rounded),
                        label: const Text('Confirm & Build Itinerary'),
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

  /// "1 place" next to "3 days" reads like a mistake. The planner adds nearby places
  /// when there are fewer picks than days, so say so.
  String _placesText(int picks, int days) {
    final noun = picks == 1 ? 'place' : 'places';
    return picks < days
        ? '$picks $noun picked, more added to fill $days days'
        : '$picks $noun';
  }

  Widget _sectionTitle(String text) => Text(
    text,
    style: const TextStyle(
      fontFamily: 'FigGrotesk',
      fontSize: 13.5,
      fontWeight: FontWeight.w700,
      color: LakbayColors.tealDeep,
    ),
  );
}

class _SummaryTag extends StatelessWidget {
  final IconData icon;
  final String text;

  const _SummaryTag({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: LakbayColors.primary),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: LakbayColors.tealDeep,
            ),
          ),
        ),
      ],
    );
  }
}
