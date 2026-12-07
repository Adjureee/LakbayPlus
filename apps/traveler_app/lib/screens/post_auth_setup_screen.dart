import 'package:flutter/material.dart';

import '../services/route_optimizer.dart' show TripPace;
import '../services/travel_repository.dart';
import '../theme/lakbay_theme.dart';
import '../widgets/brand/lakbay_compass_mark.dart';
import '../widgets/onboarding_preferences.dart';

/// Step-by-step post-Google Sign-In setup flow:
/// 1) Location permission (with manual-origin fallback)
/// 2) Notifications permission (with graceful skip)
/// 3) Traveler preferences (pace, travel mode, catalog interests)
///
/// Ensures new Google accounts personalize Explore, Top Davao Picks, and AI
/// itineraries before landing on the main dashboard.
class PostAuthSetupScreen extends StatefulWidget {
  final TravelRepository repo;
  final VoidCallback onFinished;

  const PostAuthSetupScreen({
    super.key,
    required this.repo,
    required this.onFinished,
  });

  @override
  State<PostAuthSetupScreen> createState() => _PostAuthSetupScreenState();
}

class _PostAuthSetupScreenState extends State<PostAuthSetupScreen> {
  int _step = 0; // 0: location, 1: notifications, 2: preferences
  bool _locBusy = false;
  String? _locFeedback;
  bool _notifBusy = false;
  String? _notifFeedback;

  /// Asks the phone for permission and moves on only when it is given; a
  /// refusal is explained, and "Skip for now" stays available.
  Future<void> _enableNotifications() async {
    if (_notifBusy) return;
    setState(() {
      _notifBusy = true;
      _notifFeedback = null;
    });
    final granted = await widget.repo.requestDeviceNotificationPermission();
    if (!mounted) return;
    setState(() {
      _notifBusy = false;
      if (granted) {
        _step = 2;
      } else {
        _notifFeedback =
            'Notifications are not allowed on this device. You can turn them on later in Settings.';
      }
    });
  }

  Future<void> _requestLocation() async {
    setState(() {
      _locBusy = true;
      _locFeedback = null;
    });
    final res = await widget.repo.requestAndSaveCurrentLocation();
    if (!mounted) return;
    setState(() {
      _locBusy = false;
      _locFeedback = res.granted
          ? 'Location ready (${widget.repo.effectiveOriginLabel}).'
          : res.statusMessage;
    });
    if (res.granted) {
      setState(() => _step = 1);
    }
  }

  void _finish() {
    widget.repo.completeOnboarding();
    widget.onFinished();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: LakbayColors.canvasBg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: Row(
                children: [
                  const LakbayCompassMark(
                    size: 28,
                    primaryColor: LakbayColors.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Semantics(
                      label: 'Step ${_step + 1} of 3',
                      excludeSemantics: true,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: (_step + 1) / 3,
                          minHeight: 6,
                          color: LakbayColors.primary,
                          backgroundColor: LakbayColors.primaryLight,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'Step ${_step + 1} of 3',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: LakbayColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                child: switch (_step) {
                  0 => _buildLocationStep(),
                  1 => _buildNotificationsStep(),
                  _ => _buildPreferencesStep(),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLocationStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: LakbayColors.primaryLight,
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Icon(
            Icons.my_location_rounded,
            color: LakbayColors.primary,
            size: 26,
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Set your starting point',
          style: TextStyle(
            fontFamily: 'FigGrotesk',
            fontSize: 24,
            fontWeight: FontWeight.w700,
            color: LakbayColors.tealDeep,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Allow location so Lakbay can calculate accurate Davao Region travel times, nearby stops, and ferry routes from where you are.',
          style: TextStyle(
            fontSize: 14,
            height: 1.45,
            color: LakbayColors.textSecondary,
          ),
        ),
        if (_locFeedback != null) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: LakbayColors.surfaceWhite,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: LakbayColors.cardBorder),
            ),
            child: Text(
              _locFeedback!,
              style: const TextStyle(
                fontSize: 12.5,
                color: LakbayColors.textPrimary,
              ),
            ),
          ),
        ],
        const SizedBox(height: 24),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: LakbayColors.primary,
            ),
            onPressed: _locBusy ? null : _requestLocation,
            icon: _locBusy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.location_on_outlined),
            label: const Text('Allow location access'),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          height: 46,
          child: OutlinedButton(
            onPressed: () => setState(() => _step = 1),
            child: const Text('Not now — I will pick my origin manually'),
          ),
        ),
      ],
    );
  }

  Widget _buildNotificationsStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: LakbayColors.primaryLight,
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Icon(
            Icons.notifications_active_outlined,
            color: LakbayColors.primary,
            size: 26,
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Stay updated on your trips',
          style: TextStyle(
            fontFamily: 'FigGrotesk',
            fontSize: 24,
            fontWeight: FontWeight.w700,
            color: LakbayColors.tealDeep,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Turn on notifications for group trip invitations, itinerary changes, and weather or route reminders.',
          style: TextStyle(
            fontSize: 14,
            height: 1.45,
            color: LakbayColors.textSecondary,
          ),
        ),
        const SizedBox(height: 24),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: LakbayColors.primary,
            ),
            onPressed: _notifBusy ? null : _enableNotifications,
            icon: const Icon(Icons.notifications_outlined),
            label: const Text('Enable notifications'),
          ),
        ),
        if (_notifFeedback != null) ...[
          const SizedBox(height: 10),
          Text(
            _notifFeedback!,
            key: const ValueKey('post-auth-notif-feedback'),
            style: const TextStyle(
              fontSize: 13,
              color: LakbayColors.textSecondary,
            ),
          ),
        ],
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          height: 46,
          child: OutlinedButton(
            onPressed: () {
              widget.repo.setNotificationsEnabled(false);
              setState(() => _step = 2);
            },
            child: const Text('Skip for now'),
          ),
        ),
      ],
    );
  }

  Widget _buildPreferencesStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Personalize your Davao trips',
          style: TextStyle(
            fontFamily: 'FigGrotesk',
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: LakbayColors.tealDeep,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Your picks tailor Explore, Top Davao Picks, and AI itinerary pacing.',
          style: TextStyle(
            fontSize: 13.5,
            color: LakbayColors.textSecondary,
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Default pace',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 13,
            color: LakbayColors.tealDeep,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          children: [
            // Saved as the planner's default pace, used when a plan sets none.
            for (final p in TripPace.values)
              ChoiceChip(
                key: ValueKey('post-auth-pace-${p.key}'),
                label: Text(p.label),
                selected: widget.repo.builderPace == p,
                onSelected: (_) {
                  widget.repo.setBuilderPace(p);
                  setState(() {});
                },
              ),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          'Preferred travel mode',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 13,
            color: LakbayColors.tealDeep,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          children: [
            for (final mode in const [
              ('driving', 'Drive'),
              ('public_transport', 'Commute'),
              ('cycling', 'Cycling'),
            ])
              ChoiceChip(
                label: Text(mode.$2),
                selected: widget.repo.preferredTravelMode == mode.$1,
                onSelected: (_) {
                  widget.repo.setPreferredTravelMode(mode.$1);
                  setState(() {});
                },
              ),
          ],
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 360,
          child: OnboardingPreferencesStep(
            repo: widget.repo,
            onContinue: _finish,
          ),
        ),
      ],
    );
  }
}
