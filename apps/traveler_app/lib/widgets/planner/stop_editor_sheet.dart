import 'package:flutter/material.dart';

import '../../models/travel_models.dart';
import '../../theme/lakbay_theme.dart';

/// Bottom sheet for editing a single itinerary stop's time, duration, category,
/// PHP cost, notes, local tip, and AI pin-lock state.
class StopEditorSheet extends StatefulWidget {
  final ItineraryStop stop;
  final double phpPerUsd;
  final int currentDayIndex;
  final int totalDays;
  /// Moves the stop to another day; gets the stop with the edits made so far,
  /// so typing a change and then picking a day keeps the change.
  final void Function(int dayIndex, ItineraryStop editedStop)? onMoveToDay;

  const StopEditorSheet({
    super.key,
    required this.stop,
    this.phpPerUsd = 57.0,
    required this.currentDayIndex,
    required this.totalDays,
    this.onMoveToDay,
  });

  static Future<ItineraryStop?> show(
    BuildContext context, {
    required ItineraryStop stop,
    double phpPerUsd = 57.0,
    required int currentDayIndex,
    required int totalDays,
    void Function(int dayIndex, ItineraryStop editedStop)? onMoveToDay,
  }) {
    return showModalBottomSheet<ItineraryStop>(
      context: context,
      isScrollControlled: true,
      backgroundColor: LakbayColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => StopEditorSheet(
        stop: stop,
        phpPerUsd: phpPerUsd,
        currentDayIndex: currentDayIndex,
        totalDays: totalDays,
        onMoveToDay: onMoveToDay,
      ),
    );
  }

  @override
  State<StopEditorSheet> createState() => _StopEditorSheetState();
}

class _StopEditorSheetState extends State<StopEditorSheet> {
  static const _categories = <String>[
    'sightseeing',
    'food',
    'transit',
    'stay',
    'rest',
  ];

  late final TextEditingController _titleCtrl;
  late final TextEditingController _timeCtrl;
  late final TextEditingController _durationCtrl;
  late final TextEditingController _costPhpCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _notesCtrl;
  late final TextEditingController _tipCtrl;
  late String _category;
  late bool _isPinned;

  @override
  void initState() {
    super.initState();
    final s = widget.stop;
    _titleCtrl = TextEditingController(text: s.title);
    _timeCtrl = TextEditingController(text: s.time);
    _durationCtrl = TextEditingController(
      text: s.durationMinutes != null ? s.durationMinutes.toString() : '90',
    );
    final phpCost = (s.costEstimateUsd * widget.phpPerUsd).round();
    _costPhpCtrl = TextEditingController(text: phpCost > 0 ? '$phpCost' : '0');
    _descCtrl = TextEditingController(text: s.description);
    _notesCtrl = TextEditingController(text: s.notes ?? '');
    _tipCtrl = TextEditingController(text: s.localTip ?? '');
    final normalizedCat = s.category.toLowerCase();
    _category = _categories.contains(normalizedCat)
        ? normalizedCat
        : (normalizedCat.contains('food')
            ? 'food'
            : normalizedCat.contains('stay') || normalizedCat.contains('hotel')
                ? 'stay'
                : normalizedCat.contains('transit')
                    ? 'transit'
                    : 'sightseeing');
    _isPinned = s.isPinned;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _timeCtrl.dispose();
    _durationCtrl.dispose();
    _costPhpCtrl.dispose();
    _descCtrl.dispose();
    _notesCtrl.dispose();
    _tipCtrl.dispose();
    super.dispose();
  }

  void _save() {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) return;
    Navigator.of(context).pop(_edited(title));
  }

  /// The stop as the fields describe it now.
  ItineraryStop _edited(String title) {
    final duration = int.tryParse(_durationCtrl.text.trim());
    final costPhp = double.tryParse(_costPhpCtrl.text.trim()) ?? 0.0;
    return widget.stop.copyWith(
      title: title,
      time: _timeCtrl.text.trim().isNotEmpty
          ? _timeCtrl.text.trim()
          : widget.stop.time,
      durationMinutes: duration != null && duration >= 5
          ? duration.clamp(5, 1440)
          : widget.stop.durationMinutes,
      category: _category,
      costEstimateUsd: (costPhp / widget.phpPerUsd).clamp(0.0, 99999.0),
      description: _descCtrl.text.trim(),
      notes: _notesCtrl.text.trim(),
      localTip: _tipCtrl.text.trim(),
      isPinned: _isPinned,
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 14, 20, 16 + bottomInset),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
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
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Edit Stop',
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: LakbayColors.textPrimary,
                      ),
                    ),
                  ),
                  FilterChip(
                    selected: _isPinned,
                    label: Text(_isPinned ? 'Pinned' : 'Pin stop'),
                    avatar: Icon(
                      _isPinned ? Icons.push_pin : Icons.push_pin_outlined,
                      size: 16,
                    ),
                    onSelected: (v) => setState(() => _isPinned = v),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _titleCtrl,
                decoration: const InputDecoration(
                  labelText: 'Stop name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _timeCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Start time',
                        hintText: '09:00 AM',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _durationCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Duration (min)',
                        hintText: '90',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _costPhpCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Est. cost (₱)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Category',
                style: const TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: LakbayColors.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: _categories.map((cat) {
                  final selected = _category == cat;
                  return ChoiceChip(
                    label: Text(
                      cat[0].toUpperCase() + cat.substring(1),
                    ),
                    selected: selected,
                    onSelected: (_) => setState(() => _category = cat),
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _descCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Description',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _notesCtrl,
                decoration: const InputDecoration(
                  labelText: 'Personal notes (booking ref, reminders)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _tipCtrl,
                decoration: const InputDecoration(
                  labelText: 'Local tip (hours, rainy-day backup)',
                  border: OutlineInputBorder(),
                ),
              ),
              if (widget.totalDays > 1 && widget.onMoveToDay != null) ...[
                const SizedBox(height: 12),
                Text(
                  'Move to another day',
                  style: const TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: LakbayColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (var i = 0; i < widget.totalDays; i++)
                      if (i != widget.currentDayIndex)
                        ActionChip(
                          avatar: const Icon(Icons.drive_file_move_outline,
                              size: 16),
                          label: Text('Day ${i + 1}'),
                          onPressed: () {
                            final title = _titleCtrl.text.trim();
                            final edited = _edited(
                              title.isEmpty ? widget.stop.title : title,
                            );
                            Navigator.of(context).pop();
                            widget.onMoveToDay!(i, edited);
                          },
                        ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: _save,
                      child: const Text('Save changes'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
