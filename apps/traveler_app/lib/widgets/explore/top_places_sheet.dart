import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/travel_models.dart';
import '../../screens/trip_detail_screen.dart';
import '../../services/travel_repository.dart';
import '../../theme/lakbay_theme.dart';

/// Opens the "Personalized Top 5" sheet. [onServerRanked] receives the live
/// ranking so Discover's Top 5 filter shows the same places.
Future<void> showTopPlacesSheet(
  BuildContext context, {
  required TravelRepository repo,
  required ValueChanged<List<int>> onServerRanked,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) =>
        TopPlacesSheet(repo: repo, onServerRanked: onServerRanked),
  );
}

class TopPlacesSheet extends StatefulWidget {
  final TravelRepository repo;
  final ValueChanged<List<int>> onServerRanked;

  const TopPlacesSheet({
    super.key,
    required this.repo,
    required this.onServerRanked,
  });

  @override
  State<TopPlacesSheet> createState() => _TopPlacesSheetState();
}

class _TopPlacesSheetState extends State<TopPlacesSheet> {
  // Start from the traveler's saved preferences; nothing else is pre-selected.
  late final Set<String> _selected = {...widget.repo.selectedVibes};
  final TextEditingController _budgetCtrl = TextEditingController();
  Timer? _debounce;
  int _requestSeq = 0;
  bool _loading = false;
  String? _message;
  TopPlacesResult? _result;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_runMatch());
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _budgetCtrl.dispose();
    super.dispose();
  }

  // Chip taps and budget typing wait briefly, so a run of quick taps sends one
  // request for the final choice instead of one per tap.
  void _scheduleMatch() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) unawaited(_runMatch());
    });
  }

  Future<void> _runMatch() async {
    final repo = widget.repo;
    final seq = ++_requestSeq;
    final budgetVal = double.tryParse(_budgetCtrl.text.trim());
    if (!repo.isSignedIn ||
        repo.authSession == null ||
        !repo.apiCatalog.isConfigured) {
      final localItems = repo.computeGuestTop5Places(
        interests: _selected,
        budgetPhp: budgetVal,
        limit: 5,
      );
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _loading = false;
        _result = TopPlacesResult(
          method: 'simple_additive_weighting',
          items: localItems,
        );
        _message = localItems.isEmpty
            ? 'Catalog places are still loading. Try again in a moment.'
            : 'Ranked locally from verified catalog data & your vibes (sign in for live route scoring).';
      });
      return;
    }
    setState(() {
      _loading = true;
      if (_result == null) _message = null;
    });
    final live = await repo.apiCatalog.fetchTopPlaces(
      repo.authSession!.accessToken,
      interests: _selected.toList(),
      travelMode: repo.preferredTravelMode,
      // Empty means no budget limit; no amount is assumed.
      totalBudgetPhp: budgetVal,
      originLat: repo.originLat,
      originLng: repo.originLng,
    );
    if (seq != _requestSeq) return;
    if (live != null && live.items.isNotEmpty) {
      widget.onServerRanked([for (final item in live.items) item.destinationId]);
    }
    if (!mounted) return;
    if (live == null) {
      final fallback = repo.computeGuestTop5Places(
        interests: _selected,
        budgetPhp: budgetVal,
        limit: 5,
      );
      setState(() {
        _loading = false;
        _result = TopPlacesResult(
          method: 'simple_additive_weighting',
          items: fallback,
        );
        _message = fallback.isEmpty
            ? "Lakbay couldn't rank places right now. Please try again."
            : 'Showing offline Top 5 match from cached places while server is busy.';
      });
      return;
    }
    setState(() {
      _result = live;
      _message = null;
      _loading = false;
    });
  }

  void _toggle(String key, bool on, {Iterable<String> alsoRemove = const []}) {
    setState(() {
      if (on) {
        _selected.add(key);
      } else {
        _selected.remove(key);
        _selected.removeAll(alsoRemove);
      }
    });
    _scheduleMatch();
  }

  void _openPlace(TopPlaceRecommendation item) {
    final repo = widget.repo;
    final navigator = Navigator.of(context);
    navigator.pop();
    // The real place, not a generated template trip.
    final place = repo.resolveExploreTripForRecommendation(item);
    navigator.push(
      MaterialPageRoute(
        builder: (_) => TripDetailScreen(
          trip: repo.buildDetailedItineraryFromExplore(place),
          repo: repo,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = widget.repo;
    final result = _result;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.82,
      maxChildSize: 0.94,
      builder: (_, scrollCtrl) => ListView(
        controller: scrollCtrl,
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.of(context).viewInsets.bottom + 24,
        ),
        children: [
          const Text(
            'Personalized Top 5',
            style: TextStyle(
              fontFamily: 'FigGrotesk',
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: LakbayColors.tealDeep,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'The places that best fit what you like, your budget and where you start.',
            style: TextStyle(fontSize: 13, color: LakbayColors.textSecondary),
          ),
          const SizedBox(height: 10),
          if (repo.preferenceGroups.isEmpty)
            const Text(
              'Preferences load from Lakbay when you are online.',
              style: TextStyle(
                fontSize: 12.5,
                color: LakbayColors.textSecondary,
              ),
            )
          else ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final group in repo.preferenceGroups)
                  FilterChip(
                    label: Text(group.label),
                    selected: _selected.contains(group.key),
                    onSelected: (sel) => _toggle(
                      group.key,
                      sel,
                      alsoRemove: group.subtypes.map((s) => s.key),
                    ),
                  ),
              ],
            ),
            for (final group in repo.preferenceGroups)
              if (_selected.contains(group.key) &&
                  group.subtypes.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final sub in group.subtypes)
                      FilterChip(
                        label: Text(sub.label),
                        visualDensity: VisualDensity.standard,
                        selected: _selected.contains(sub.key),
                        onSelected: (sel) => _toggle(sub.key, sel),
                      ),
                  ],
                ),
              ],
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _budgetCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => _scheduleMatch(),
                  decoration: InputDecoration(
                    labelText: 'Budget (₱, optional)',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              ElevatedButton.icon(
                onPressed: _loading ? null : _runMatch,
                icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                label: const Text('Show my Top 5'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (_loading && result != null)
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (_loading && result == null)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: CircularProgressIndicator(),
              ),
            )
          else ...[
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _message!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: LakbayColors.textSecondary,
                  ),
                ),
              ),
            if (result != null) ...[
              if (result.items.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'No places match yet. Try another preference.',
                    style: TextStyle(color: LakbayColors.textSecondary),
                  ),
                ),
              for (final item in result.items)
                Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: LakbayColors.tealDeep,
                      foregroundColor: Colors.white,
                      child: Text('#${item.rank}'),
                    ),
                    title: Text(item.name),
                    subtitle: Text(
                      [
                        [
                          if (item.district != null) item.district!,
                          'Match ${item.score.toStringAsFixed(1)}/100',
                        ].join(' • '),
                        ...item.reasons.take(2),
                      ].join('\n'),
                      style: TextStyle(
                        color: item.matchTier > 1
                            ? const Color(0xFFB45309)
                            : null,
                      ),
                    ),
                    isThreeLine: true,
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _openPlace(item),
                  ),
                ),
            ],
          ],
        ],
      ),
    );
  }
}
