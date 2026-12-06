import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';

import '../../models/travel_models.dart';
import '../../services/travel_repository.dart';
import '../../theme/lakbay_theme.dart';

/// Unified modal sheet for map style presets, live traffic, and trip overlays
/// so all map chrome stays consolidated behind one calm `Layers` control.
Future<void> showMapLayersSheet(
  BuildContext context, {
  required TravelRepository repo,
  bool showTrafficToggle = false,
  ValueChanged<bool>? onTrafficChanged,
  String? trafficStatusSummary,
  bool? showStays,
  ValueChanged<bool>? onToggleStays,
  int nearbyCount = 0,
  bool? showNearby,
  ValueChanged<bool>? onToggleNearby,
  VoidCallback? onConfigureToken,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: LakbayColors.surfaceWhite,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => MapLayersSheet(
      repo: repo,
      showTrafficToggle: showTrafficToggle,
      onTrafficChanged: onTrafficChanged,
      trafficStatusSummary: trafficStatusSummary,
      showStays: showStays,
      onToggleStays: onToggleStays,
      nearbyCount: nearbyCount,
      showNearby: showNearby,
      onToggleNearby: onToggleNearby,
      onConfigureToken: onConfigureToken,
    ),
  );
}

class MapLayersSheet extends StatefulWidget {
  final TravelRepository repo;
  final bool showTrafficToggle;
  final ValueChanged<bool>? onTrafficChanged;
  final String? trafficStatusSummary;
  final bool? showStays;
  final ValueChanged<bool>? onToggleStays;
  final int nearbyCount;
  final bool? showNearby;
  final ValueChanged<bool>? onToggleNearby;
  final VoidCallback? onConfigureToken;

  const MapLayersSheet({
    super.key,
    required this.repo,
    this.showTrafficToggle = false,
    this.onTrafficChanged,
    this.trafficStatusSummary,
    this.showStays,
    this.onToggleStays,
    this.nearbyCount = 0,
    this.showNearby,
    this.onToggleNearby,
    this.onConfigureToken,
  });

  @override
  State<MapLayersSheet> createState() => _MapLayersSheetState();
}

class _MapLayersSheetState extends State<MapLayersSheet> {
  late bool _stays = widget.showStays ?? false;
  late bool _nearby = widget.showNearby ?? false;

  static const _styleOptions = <(MapboxStylePreset, String, IconData)>[
    (MapboxStylePreset.outdoors, 'Outdoors', Icons.terrain_rounded),
    (MapboxStylePreset.coastalLight, 'Streets', Icons.map_outlined),
    (MapboxStylePreset.satelliteStreets, 'Satellite', Icons.satellite_alt_rounded),
    (MapboxStylePreset.navigationNight, 'Dark', Icons.dark_mode_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.repo,
      builder: (context, _) {
        final activeStyle = widget.repo.activeMapStyle;
        final trafficOn = widget.repo.showLiveTraffic;
        final canTraffic = widget.repo.canToggleLiveTraffic;
        final showTraffic = widget.showTrafficToggle || widget.onTrafficChanged != null;

        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: LakbayColors.cardBorder,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Map Layers',
                        style: TextStyle(
                          fontFamily: 'FigGrotesk',
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: LakbayColors.tealDeep,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: LakbayColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Map Style',
                  style: TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: LakbayColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (context, constraints) {
                    const spacing = 10.0;
                    final itemWidth = (constraints.maxWidth - spacing) / 2;
                    return Wrap(
                      spacing: spacing,
                      runSpacing: spacing,
                      children: [
                        for (final (preset, label, icon) in _styleOptions)
                          SizedBox(
                            width: itemWidth,
                            child: _buildStyleTile(
                              preset: preset,
                              label: label,
                              icon: icon,
                              selected: activeStyle == preset ||
                                  (preset == MapboxStylePreset.outdoors &&
                                      activeStyle ==
                                          MapboxStylePreset.navigationDay),
                            ),
                          ),
                      ],
                    );
                  },
                ),
                if (showTraffic) ...[
                  const SizedBox(height: 18),
                  const Text(
                    'Conditions & Overlays',
                    style: TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: LakbayColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: LakbayColors.canvasBg,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: trafficOn && canTraffic
                            ? LakbayColors.tealDeep.withValues(alpha: 0.45)
                            : LakbayColors.cardBorder,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: Center(
                                child: FilterChip(
                                  key: const ValueKey('traffic-toggle-chip'),
                                  visualDensity: VisualDensity.standard,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.padded,
                                  showCheckmark: false,
                                  selected: trafficOn,
                                  selectedColor: LakbayColors.tealDeep,
                                  backgroundColor: Colors.white,
                                  disabledColor:
                                      Colors.white.withValues(alpha: 0.72),
                                  side: BorderSide(
                                    color: trafficOn && canTraffic
                                        ? LakbayColors.tealDeep
                                        : LakbayColors.cardBorder,
                                  ),
                                  tooltip: !canTraffic
                                      ? 'Traffic is unavailable on Satellite view.'
                                      : trafficOn
                                          ? 'Hide live traffic'
                                          : 'Show live traffic',
                                  avatar: Icon(
                                    Icons.traffic_rounded,
                                    size: 16,
                                    color: !canTraffic
                                        ? LakbayColors.textSecondary
                                        : trafficOn
                                            ? Colors.white
                                            : LakbayColors.tealDeep,
                                  ),
                                  label: Text(
                                    'Traffic',
                                    style: TextStyle(
                                      fontFamily: 'FigGrotesk',
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13,
                                      color: !canTraffic
                                          ? LakbayColors.textSecondary
                                          : trafficOn
                                              ? Colors.white
                                              : LakbayColors.tealDeep,
                                    ),
                                  ),
                                  onSelected: canTraffic
                                      ? (value) {
                                          if (widget.onTrafficChanged != null) {
                                            widget.onTrafficChanged!(value);
                                          } else {
                                            widget.repo
                                                .setLiveTrafficEnabled(value);
                                          }
                                        }
                                      : null,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                !canTraffic
                                    ? 'Traffic is unavailable on Satellite view.'
                                    : (trafficOn
                                        ? (widget.trafficStatusSummary ??
                                            'Live traffic enabled')
                                        : 'Overlay road congestion and delays'),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: LakbayColors.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
                if (widget.onToggleStays != null) ...[
                  const SizedBox(height: 8),
                  SwitchListTile.adaptive(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    secondary: const Icon(
                      Icons.hotel_outlined,
                      color: LakbayColors.tealDeep,
                    ),
                    title: const Text(
                      'Show stays',
                      style: TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                    value: _stays,
                    activeTrackColor: LakbayColors.primary,
                    onChanged: (val) {
                      setState(() => _stays = val);
                      widget.onToggleStays!(val);
                    },
                  ),
                ],
                if (widget.onToggleNearby != null && widget.nearbyCount > 0) ...[
                  const SizedBox(height: 4),
                  SwitchListTile.adaptive(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    secondary: const Icon(
                      Icons.travel_explore_rounded,
                      color: LakbayColors.tealDeep,
                    ),
                    title: Text(
                      'Nearby places (${widget.nearbyCount})',
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                    value: _nearby,
                    activeTrackColor: LakbayColors.primary,
                    onChanged: (val) {
                      setState(() => _nearby = val);
                      widget.onToggleNearby!(val);
                    },
                  ),
                ],
                if (kDebugMode && widget.onConfigureToken != null) ...[
                  const Divider(height: 22),
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: Icon(
                      widget.repo.mapbox.hasValidToken
                          ? Icons.verified_rounded
                          : Icons.key_rounded,
                      color: widget.repo.mapbox.hasValidToken
                          ? LakbayColors.successGreen
                          : LakbayColors.cocoaOrange,
                    ),
                    title: Text(
                      widget.repo.mapbox.hasValidToken
                          ? 'Map Tile Key (Live)'
                          : 'Set Map Access Key',
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                        color: LakbayColors.tealDeep,
                      ),
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      widget.onConfigureToken!();
                    },
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildStyleTile({
    required MapboxStylePreset preset,
    required String label,
    required IconData icon,
    required bool selected,
  }) {
    return Material(
      color: selected ? LakbayColors.tealWash : LakbayColors.canvasBg,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        key: ValueKey('map-style-${preset.id}'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => widget.repo.setMapboxStyle(preset),
        child: Container(
          constraints: const BoxConstraints(minHeight: 54),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? LakbayColors.tealDeep : LakbayColors.cardBorder,
              width: selected ? 2 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: selected ? LakbayColors.tealDeep : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  icon,
                  size: 18,
                  color: selected ? Colors.white : LakbayColors.tealDeep,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    color: LakbayColors.tealDeep,
                  ),
                ),
              ),
              if (selected)
                const Icon(
                  Icons.check_circle_rounded,
                  size: 18,
                  color: LakbayColors.tealDeep,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
