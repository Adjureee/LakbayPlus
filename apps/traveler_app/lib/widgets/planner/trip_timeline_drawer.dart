import 'package:flutter/material.dart';

import '../../models/timeline_models.dart';
import '../../services/travel_repository.dart';
import '../../theme/lakbay_theme.dart';

/// Unified revision-history sheet connecting `TripTimelineRevision` directly to
/// `TripDetailScreen` so travelers can inspect saved snapshots and restore one.
class TripTimelineDrawer extends StatefulWidget {
  final TravelRepository repo;
  final int backendTripId;
  final VoidCallback? onRestored;

  const TripTimelineDrawer({
    super.key,
    required this.repo,
    required this.backendTripId,
    this.onRestored,
  });

  static Future<void> show(
    BuildContext context, {
    required TravelRepository repo,
    required int backendTripId,
    VoidCallback? onRestored,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: LakbayColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => TripTimelineDrawer(
        repo: repo,
        backendTripId: backendTripId,
        onRestored: onRestored,
      ),
    );
  }

  @override
  State<TripTimelineDrawer> createState() => _TripTimelineDrawerState();
}

class _TripTimelineDrawerState extends State<TripTimelineDrawer> {
  List<TimelineRevisionSummary>? _revisions;
  bool _loading = true;
  int? _restoringRev;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final token = widget.repo.authSession?.accessToken;
    if (token == null || token.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Sign in to view saved trip revision history.';
      });
      return;
    }
    final items = await widget.repo.apiCatalog.fetchTripTimelineHistory(
      token,
      widget.backendTripId,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      _revisions = items ?? const [];
      if (items == null) {
        _error = 'Could not load revision history right now.';
      }
    });
  }

  Future<void> _restore(int revision) async {
    final token = widget.repo.authSession?.accessToken;
    if (token == null || token.isEmpty) return;
    setState(() => _restoringRev = revision);
    final res = await widget.repo.apiCatalog.restoreTripTimelineRevision(
      token,
      widget.backendTripId,
      revision,
    );
    if (!mounted) return;
    setState(() => _restoringRev = null);
    if (res.ok) {
      widget.onRestored?.call();
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Restored revision #$revision.')),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not restore that revision. Please try again.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.62,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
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
                  const Icon(Icons.history_rounded, color: LakbayColors.primary),
                  const SizedBox(width: 8),
                  // Wraps rather than overflowing at large text sizes.
                  Expanded(
                    child: Text(
                      'Timeline Revisions',
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: LakbayColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Go back to an earlier version of this plan anytime.',
                style: const TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontSize: 12.5,
                  color: LakbayColors.textSecondary,
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                        ? Center(
                            child: Text(
                              _error!,
                              style: const TextStyle(
                                fontFamily: 'FigGrotesk',
                                fontSize: 13,
                                color: LakbayColors.textSecondary,
                              ),
                            ),
                          )
                        : (_revisions == null || _revisions!.isEmpty)
                            ? Center(
                                child: Text(
                                  'No timeline revisions saved yet for this trip.',
                                  style: const TextStyle(
                                    fontFamily: 'FigGrotesk',
                                    fontSize: 13,
                                    color: LakbayColors.textSecondary,
                                  ),
                                ),
                              )
                            : ListView.separated(
                                itemCount: _revisions!.length,
                                separatorBuilder: (_, _) =>
                                    const Divider(height: 1),
                                itemBuilder: (_, i) {
                                  final rev = _revisions![i];
                                  final isLatest = i == 0;
                                  final busy = _restoringRev == rev.revision;
                                  return ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(
                                      'Revision #${rev.revision}${isLatest ? ' (Current)' : ''}',
                                      style: const TextStyle(
                                        fontFamily: 'FigGrotesk',
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: Text(
                                      rev.changes.isNotEmpty
                                          ? rev.changes.join(' • ')
                                          : 'Saved itinerary snapshot',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontFamily: 'FigGrotesk',
                                        fontSize: 12,
                                        color: LakbayColors.textSecondary,
                                      ),
                                    ),
                                    trailing: isLatest
                                        ? const Chip(label: Text('Active'))
                                        : TextButton(
                                            onPressed: busy
                                                ? null
                                                : () => _restore(rev.revision),
                                            child: busy
                                                ? const SizedBox(
                                                    width: 16,
                                                    height: 16,
                                                    child:
                                                        CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                    ),
                                                  )
                                                : const Text('Restore'),
                                          ),
                                  );
                                },
                              ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
