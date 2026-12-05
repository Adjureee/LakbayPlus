import 'package:flutter/material.dart';

import '../../models/travel_models.dart';
import '../../services/travel_repository.dart';
import '../../theme/lakbay_theme.dart';

/// Non-destructive scoped AI refinement sheet with before/after preview and
/// strict pinned-stop protection.
class AiRefineDiffSheet extends StatefulWidget {
  final TravelRepository repo;
  final ItineraryTrip trip;
  final String? initialInstruction;

  const AiRefineDiffSheet({
    super.key,
    required this.repo,
    required this.trip,
    this.initialInstruction,
  });

  static Future<ItineraryTrip?> show(
    BuildContext context, {
    required TravelRepository repo,
    required ItineraryTrip trip,
    String? initialInstruction,
  }) {
    return showModalBottomSheet<ItineraryTrip>(
      context: context,
      isScrollControlled: true,
      backgroundColor: LakbayColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => AiRefineDiffSheet(
        repo: repo,
        trip: trip,
        initialInstruction: initialInstruction,
      ),
    );
  }

  @override
  State<AiRefineDiffSheet> createState() => _AiRefineDiffSheetState();
}

class _AiRefineDiffSheetState extends State<AiRefineDiffSheet> {
  late final TextEditingController _instructionCtrl;
  String _scope = 'day'; // day | pace | budget | instruction
  int _targetDayNumber = 1;
  String _pace = 'balanced';
  bool _loading = false;
  String? _error;

  String? _changeSummary;
  ItineraryTrip? _previewTrip;
  double _beforeCostPhp = 0;
  double _afterCostPhp = 0;
  double _costDeltaPhp = 0;
  List<String> _preservedPins = const [];

  @override
  void initState() {
    super.initState();
    _instructionCtrl = TextEditingController(
      text: widget.initialInstruction ?? '',
    );
    _pace = widget.trip.pace;
    if (widget.trip.days.isNotEmpty) {
      _targetDayNumber = widget.trip.days.first.dayNumber;
    }
    if (widget.initialInstruction != null &&
        widget.initialInstruction!.trim().isNotEmpty) {
      _scope = 'instruction';
    }
  }

  @override
  void dispose() {
    _instructionCtrl.dispose();
    super.dispose();
  }

  int get _pinnedCount => widget.trip.days
      .expand((d) => d.stops)
      .where((s) => s.isPinned)
      .length;

  Future<void> _generatePreview() async {
    final text = _instructionCtrl.text.trim();
    final instruction = text.isNotEmpty
        ? text
        : switch (_scope) {
            'day' => 'Refresh Day $_targetDayNumber with better pacing and local food stops',
            'pace' => 'Adjust trip pace to $_pace with realistic transit buffers',
            'budget' => 'Lower estimated activity costs while keeping top highlights',
            _ => 'Improve timing and local tips across the itinerary',
          };

    setState(() {
      _loading = true;
      _error = null;
    });

    final res = await widget.repo.previewTripRefinement(
      widget.trip,
      scope: _scope,
      instruction: instruction,
      targetDayNumber: _scope == 'day' ? _targetDayNumber : null,
      pace: _scope == 'pace' ? _pace : null,
    );

    if (!mounted) return;
    setState(() {
      _loading = false;
      if (res.ok && res.previewTrip != null) {
        _changeSummary = res.changeSummary;
        _previewTrip = res.previewTrip;
        _beforeCostPhp = res.beforeCostPhp;
        _afterCostPhp = res.afterCostPhp;
        _costDeltaPhp = res.costDeltaPhp;
        _preservedPins = res.preservedPinnedTitles;
      } else {
        _error = res.error ?? 'Could not preview changes right now.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.82,
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 14, 20, 16 + bottomInset),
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
              Row(
                children: [
                  const Icon(Icons.auto_awesome_rounded,
                      color: LakbayColors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _previewTrip == null
                          ? 'Refine Itinerary with AI'
                          : 'Preview AI Changes',
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: LakbayColors.textPrimary,
                      ),
                    ),
                  ),
                  if (_pinnedCount > 0)
                    Chip(
                      visualDensity: VisualDensity.standard,
                      avatar: const Icon(Icons.push_pin_rounded,
                          size: 14, color: LakbayColors.primary),
                      label: Text(
                        '$_pinnedCount pinned',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: _previewTrip == null
                    ? _buildConfigForm()
                    : _buildDiffPreview(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConfigForm() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Scope',
            style: const TextStyle(
              fontFamily: 'FigGrotesk',
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: LakbayColors.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final item in const [
                ('day', 'Single Day'),
                ('pace', 'Adjust Pace'),
                ('budget', 'Adjust Budget'),
                ('instruction', 'Custom'),
              ])
                ChoiceChip(
                  label: Text(item.$2),
                  selected: _scope == item.$1,
                  onSelected: (_) => setState(() => _scope = item.$1),
                ),
            ],
          ),
          if (_scope == 'day' && widget.trip.days.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Which day to refine?',
              style: const TextStyle(
                fontFamily: 'FigGrotesk',
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: LakbayColors.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                for (final d in widget.trip.days)
                  ChoiceChip(
                    label: Text('Day ${d.dayNumber}'),
                    selected: _targetDayNumber == d.dayNumber,
                    onSelected: (_) =>
                        setState(() => _targetDayNumber = d.dayNumber),
                  ),
              ],
            ),
          ],
          if (_scope == 'pace') ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                for (final p in const ['relaxed', 'balanced', 'packed'])
                  ChoiceChip(
                    label: Text(p[0].toUpperCase() + p.substring(1)),
                    selected: _pace == p,
                    onSelected: (_) => setState(() => _pace = p),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _instructionCtrl,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'What should Lakbay AI change?',
              hintText:
                  'e.g. Add a shaded midday coffee break and keep morning waterfalls',
              border: OutlineInputBorder(),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12.5),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _loading ? null : _generatePreview,
              icon: _loading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.preview_rounded),
              label: Text(
                _loading ? 'Building preview...' : 'Preview changes (no overwrite)',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDiffPreview() {
    final preview = _previewTrip!;
    final deltaSign = _costDeltaPhp > 0 ? '+' : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: LakbayColors.primarySoft,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: LakbayColors.primary.withValues(alpha: 0.25),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _changeSummary ?? 'Refinement preview ready.',
                style: const TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: LakbayColors.tealDeep,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Est. activity cost: ₱${_beforeCostPhp.round()} → ₱${_afterCostPhp.round()} ($deltaSign₱${_costDeltaPhp.round()}) • AI draft estimate',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: LakbayColors.textSecondary,
                ),
              ),
              if (_preservedPins.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'Pinned stops preserved: ${_preservedPins.join(", ")}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: LakbayColors.primaryDark,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: ListView.separated(
            itemCount: preview.days.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (_, i) {
              final afterDay = preview.days[i];
              final beforeDay =
                  i < widget.trip.days.length ? widget.trip.days[i] : null;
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
                      'Day ${afterDay.dayNumber} • ${afterDay.cityTitle}',
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: LakbayColors.textPrimary,
                      ),
                    ),
                    if (beforeDay != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Before: ${beforeDay.stops.map((s) => s.title).join(" → ")}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: LakbayColors.textMuted,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      'After: ${afterDay.stops.map((s) => '${s.time} ${s.title}${s.isPinned ? ' 📌' : ''}').join(" → ")}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => setState(() => _previewTrip = null),
                child: const Text('Back'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: FilledButton.icon(
                onPressed: () {
                  widget.repo.loadLiveDetailsForTrip(preview);
                  Navigator.of(context).pop(preview);
                },
                icon: const Icon(Icons.check_rounded),
                label: const Text('Apply changes'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
