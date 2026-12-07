import 'package:flutter/material.dart';

import '../../models/travel_models.dart';
import '../../theme/lakbay_theme.dart';

/// Two-tab bottom sheet to add either a curated Lakbay catalog destination
/// (with real coordinates, entrance fees, and hours) or a custom map pin.
class CatalogStopPickerSheet extends StatefulWidget {
  final List<ExploreTrip> catalog;
  final int dayNumber;
  final double defaultLat;
  final double defaultLng;
  final double phpPerUsd;

  /// When the new stop starts: it is added after the day's last stop.
  final String startTime;

  const CatalogStopPickerSheet({
    super.key,
    required this.catalog,
    required this.dayNumber,
    required this.defaultLat,
    required this.defaultLng,
    this.phpPerUsd = 57.0,
    required this.startTime,
  });

  static Future<ItineraryStop?> show(
    BuildContext context, {
    required List<ExploreTrip> catalog,
    required int dayNumber,
    required double defaultLat,
    required double defaultLng,
    double phpPerUsd = 57.0,
    required String startTime,
  }) {
    return showModalBottomSheet<ItineraryStop>(
      context: context,
      isScrollControlled: true,
      backgroundColor: LakbayColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => CatalogStopPickerSheet(
        catalog: catalog,
        dayNumber: dayNumber,
        defaultLat: defaultLat,
        defaultLng: defaultLng,
        phpPerUsd: phpPerUsd,
        startTime: startTime,
      ),
    );
  }

  @override
  State<CatalogStopPickerSheet> createState() => _CatalogStopPickerSheetState();
}

class _CatalogStopPickerSheetState extends State<CatalogStopPickerSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _searchCtrl = TextEditingController();
  final _customTitleCtrl = TextEditingController();
  late final _customTimeCtrl = TextEditingController(text: widget.startTime);
  final _customDurationCtrl = TextEditingController(text: '90');
  final _customCostPhpCtrl = TextEditingController(text: '0');
  final _customDescCtrl = TextEditingController();
  late final TextEditingController _customLatCtrl;
  late final TextEditingController _customLngCtrl;
  String _customCategory = 'sightseeing';
  String _selectedTag = 'All';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _customLatCtrl = TextEditingController(
      text: widget.defaultLat.toStringAsFixed(5),
    );
    _customLngCtrl = TextEditingController(
      text: widget.defaultLng.toStringAsFixed(5),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchCtrl.dispose();
    _customTitleCtrl.dispose();
    _customTimeCtrl.dispose();
    _customDurationCtrl.dispose();
    _customCostPhpCtrl.dispose();
    _customDescCtrl.dispose();
    _customLatCtrl.dispose();
    _customLngCtrl.dispose();
    super.dispose();
  }

  List<String> get _availableTags {
    final tags = <String>{'All'};
    for (final item in widget.catalog) {
      final t = (item.tag ?? '').trim();
      if (t.isNotEmpty) tags.add(t);
    }
    return tags.take(8).toList();
  }

  List<ExploreTrip> get _filteredCatalog {
    final q = _searchCtrl.text.trim().toLowerCase();
    return widget.catalog.where((item) {
      final tag = (item.tag ?? '').toLowerCase();
      if (_selectedTag != 'All' && tag != _selectedTag.toLowerCase()) {
        return false;
      }
      if (q.isEmpty) return true;
      return item.title.toLowerCase().contains(q) ||
          item.municipalityLabel.toLowerCase().contains(q) ||
          tag.contains(q);
    }).toList();
  }

  double _parseEntranceFeePhp(String? raw) {
    if (raw == null || raw.isEmpty) return 0;
    final match = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(raw.replaceAll(',', ''));
    return match != null ? (double.tryParse(match.group(1)!) ?? 0) : 0;
  }

  void _pickCatalogPlace(ExploreTrip place) {
    final feePhp = _parseEntranceFeePhp(place.entranceFee);
    final desc = (place.description ?? '').trim();
    final stop = ItineraryStop(
      time: widget.startTime,
      title: place.title,
      description: desc.isNotEmpty ? desc : place.municipalityLabel,
      category: _normalizeCategory(place.tag ?? ''),
      costEstimateUsd: feePhp / widget.phpPerUsd,
      lat: place.lat,
      lng: place.lng,
      destinationId: place.apiDestinationId,
      islandGroup: place.islandGroup,
      stayDurationType: place.stayDurationType,
      durationMinutes: 120,
      localTip: place.operatingHours != null && place.operatingHours!.isNotEmpty
          ? 'Hours: ${place.operatingHours}'
          : place.travelNotes,
    );
    Navigator.of(context).pop(stop);
  }

  String _normalizeCategory(String tag) {
    final lower = tag.toLowerCase();
    if (lower.contains('food') || lower.contains('cafe') || lower.contains('dining')) {
      return 'food';
    }
    if (lower.contains('hotel') || lower.contains('resort') || lower.contains('stay')) {
      return 'stay';
    }
    return 'sightseeing';
  }

  void _submitCustomPin() {
    final title = _customTitleCtrl.text.trim();
    if (title.isEmpty) return;
    final lat = double.tryParse(_customLatCtrl.text.trim()) ?? widget.defaultLat;
    final lng = double.tryParse(_customLngCtrl.text.trim()) ?? widget.defaultLng;
    final costPhp = double.tryParse(_customCostPhpCtrl.text.trim()) ?? 0.0;
    final duration = int.tryParse(_customDurationCtrl.text.trim()) ?? 90;
    Navigator.of(context).pop(
      ItineraryStop(
        time: _customTimeCtrl.text.trim().isNotEmpty
            ? _customTimeCtrl.text.trim()
            : widget.startTime,
        title: title,
        description: _customDescCtrl.text.trim().isNotEmpty
            ? _customDescCtrl.text.trim()
            : 'Custom stop added to Day ${widget.dayNumber}.',
        category: _customCategory,
        costEstimateUsd: (costPhp / widget.phpPerUsd).clamp(0.0, 99999.0),
        lat: lat.clamp(-90.0, 90.0),
        lng: lng.clamp(-180.0, 180.0),
        durationMinutes: duration.clamp(5, 1440),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.78,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, bottomInset),
          child: Column(
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: LakbayColors.cardBorder,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Add Stop to Day ${widget.dayNumber}',
                style: const TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: LakbayColors.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              TabBar(
                controller: _tabController,
                labelColor: LakbayColors.primary,
                unselectedLabelColor: LakbayColors.textSecondary,
                tabs: const [
                  Tab(text: 'Curated Places'),
                  Tab(text: 'Custom Pin'),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildCatalogTab(),
                    _buildCustomTab(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCatalogTab() {
    final places = _filteredCatalog;
    return Column(
      children: [
        TextField(
          controller: _searchCtrl,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Search beaches, viewpoints, cafes in Davao...',
            prefixIcon: const Icon(Icons.search),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _availableTags.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (_, i) {
              final tag = _availableTags[i];
              return ChoiceChip(
                label: Text(tag),
                selected: _selectedTag == tag,
                onSelected: (_) => setState(() => _selectedTag = tag),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: places.isEmpty
              ? Center(
                  child: Text(
                    'No matching places found. Try Custom Pin.',
                    style: const TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontSize: 13,
                      color: LakbayColors.textSecondary,
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: places.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final place = places[i];
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      title: Text(
                        place.title,
                        style: const TextStyle(
                          fontFamily: 'FigGrotesk',
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        [
                          place.municipalityLabel,
                          if (place.entranceFee != null &&
                              place.entranceFee!.isNotEmpty)
                            'Fee: ${place.entranceFee}',
                          if (place.operatingHours != null &&
                              place.operatingHours!.isNotEmpty)
                            place.operatingHours!,
                        ].join(' • '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'FigGrotesk',
                          fontSize: 12,
                          color: LakbayColors.textSecondary,
                        ),
                      ),
                      trailing: FilledButton.tonal(
                        onPressed: () => _pickCatalogPlace(place),
                        child: const Text('Add'),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildCustomTab() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _customTitleCtrl,
            decoration: const InputDecoration(
              labelText: 'Place or activity name',
              hintText: 'e.g. Roxas Night Market',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _customTimeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Start time',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _customDurationCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Duration (min)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _customCostPhpCtrl,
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
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: ['sightseeing', 'food', 'transit', 'stay', 'rest']
                .map(
                  (c) => ChoiceChip(
                    label: Text(c[0].toUpperCase() + c.substring(1)),
                    selected: _customCategory == c,
                    onSelected: (_) => setState(() => _customCategory = c),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _customDescCtrl,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Notes or details',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            "The pin starts in Day ${widget.dayNumber}'s area. Change the numbers only if you "
            'know the exact map coordinates.',
            key: const ValueKey('custom-pin-location-note'),
            style: const TextStyle(fontSize: 12.5, color: LakbayColors.textSecondary),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _customLatCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true, signed: true),
                  decoration: const InputDecoration(
                    labelText: 'Latitude',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _customLngCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true, signed: true),
                  decoration: const InputDecoration(
                    labelText: 'Longitude',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _submitCustomPin,
              icon: const Icon(Icons.add_location_alt_outlined),
              label: const Text('Add custom pin'),
            ),
          ),
        ],
      ),
    );
  }
}
