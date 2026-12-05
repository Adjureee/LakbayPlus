import 'package:flutter/material.dart';

import '../../services/location_service.dart';
import '../../services/travel_repository.dart';
import '../../theme/lakbay_theme.dart';
import '../origin_picker_sheet.dart';

enum PermissionPromptAction {
  enabled,
  openedSettings,
  useManualLocation,
  dismissed,
  alreadyGranted,
  skippedCooldown,
}

/// Shows an explanatory Location permission modal when GPS permission or device
/// location services are off/denied, respecting dismissal cooldown unless [force]
/// is true (explicit user tap).
Future<PermissionPromptAction> showLocationPermissionModal(
  BuildContext context, {
  required TravelRepository repo,
  VoidCallback? onUseManualLocation,
  bool force = false,
}) async {
  if (!force && !repo.canPromptLocationPermission) {
    return PermissionPromptAction.skippedCooldown;
  }
  final outcome = await repo.locationService.checkPermissionOutcome();
  if (outcome == LocationPermissionOutcome.granted) {
    return PermissionPromptAction.alreadyGranted;
  }
  if (!context.mounted) return PermissionPromptAction.dismissed;

  final action = await showModalBottomSheet<PermissionPromptAction>(
    context: context,
    isScrollControlled: true,
    backgroundColor: LakbayColors.surfaceWhite,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _LocationPermissionSheet(
      repo: repo,
      initialOutcome: outcome,
      hasCustomManualFallback: onUseManualLocation != null,
    ),
  );

  final resolved = action ?? PermissionPromptAction.dismissed;
  if (resolved == PermissionPromptAction.useManualLocation) {
    if (onUseManualLocation != null) {
      onUseManualLocation();
    } else if (context.mounted) {
      await showOriginPickerSheet(context, repo);
    }
  }
  return resolved;
}

/// Shows an explanatory Notification permission modal when device notification
/// permission is off/denied, respecting dismissal cooldown unless [force] is true.
Future<PermissionPromptAction> showNotificationPermissionModal(
  BuildContext context, {
  required TravelRepository repo,
  bool force = false,
}) async {
  if (!force && !repo.canPromptNotificationPermission) {
    return PermissionPromptAction.skippedCooldown;
  }
  final enabled = await repo.checkDeviceNotificationPermission();
  if (enabled == true) {
    repo.setNotificationsEnabled(true);
    return PermissionPromptAction.alreadyGranted;
  }
  if (enabled == null && !force) {
    return PermissionPromptAction.skippedCooldown;
  }
  if (!context.mounted) return PermissionPromptAction.dismissed;

  final action = await showModalBottomSheet<PermissionPromptAction>(
    context: context,
    isScrollControlled: true,
    backgroundColor: LakbayColors.surfaceWhite,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _NotificationPermissionSheet(repo: repo),
  );
  return action ?? PermissionPromptAction.dismissed;
}

class _LocationPermissionSheet extends StatefulWidget {
  final TravelRepository repo;
  final LocationPermissionOutcome initialOutcome;
  final bool hasCustomManualFallback;

  const _LocationPermissionSheet({
    required this.repo,
    required this.initialOutcome,
    required this.hasCustomManualFallback,
  });

  @override
  State<_LocationPermissionSheet> createState() =>
      _LocationPermissionSheetState();
}

class _LocationPermissionSheetState extends State<_LocationPermissionSheet> {
  late LocationPermissionOutcome _outcome;
  bool _busy = false;
  String? _errorNote;

  @override
  void initState() {
    super.initState();
    _outcome = widget.initialOutcome;
  }

  Future<void> _handleEnable() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _errorNote = null;
    });

    if (_outcome == LocationPermissionOutcome.serviceDisabled ||
        _outcome == LocationPermissionOutcome.deniedForever) {
      await widget.repo.openLocationAppSettings(
        openLocationMenu: _outcome == LocationPermissionOutcome.serviceDisabled,
      );
      if (mounted) {
        Navigator.of(context).pop(PermissionPromptAction.openedSettings);
      }
      return;
    }

    final result = await widget.repo.requestAndSaveCurrentLocation();
    if (!mounted) return;
    if (result.granted) {
      Navigator.of(context).pop(PermissionPromptAction.enabled);
      return;
    }

    if (result.isPermanentlyDenied || result.isServiceDisabled) {
      await widget.repo.openLocationAppSettings(
        openLocationMenu: result.isServiceDisabled,
      );
      if (mounted) {
        Navigator.of(context).pop(PermissionPromptAction.openedSettings);
      }
      return;
    }

    setState(() {
      _busy = false;
      _outcome = result.effectiveOutcome;
      _errorNote = result.statusMessage;
    });
  }

  @override
  Widget build(BuildContext context) {
    final primaryLabel = switch (_outcome) {
      LocationPermissionOutcome.serviceDisabled => 'Open Location Settings',
      LocationPermissionOutcome.deniedForever => 'Open App Settings',
      _ => 'Enable Location',
    };
    final statusBadge = switch (_outcome) {
      LocationPermissionOutcome.serviceDisabled =>
        'Device location services are off',
      LocationPermissionOutcome.deniedForever =>
        'Location permission blocked in system settings',
      _ => null,
    };

    return SafeArea(
      child: Padding(
        key: const ValueKey('location-permission-modal'),
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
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
            const SizedBox(height: 16),
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: LakbayColors.primaryLight,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(
                Icons.my_location_rounded,
                color: LakbayColors.primary,
                size: 24,
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Use your location for Davao routes',
              style: TextStyle(
                fontFamily: 'FigGrotesk',
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: LakbayColors.tealDeep,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Allow location so Lakbay+ can set your starting point automatically and compute road times and nearby stops.',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: LakbayColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            const _BenefitRow(
              icon: Icons.route_outlined,
              title: 'Accurate Davao travel times',
              subtitle:
                  'Measure drive and commute routes directly from where you are.',
            ),
            const SizedBox(height: 8),
            const _BenefitRow(
              icon: Icons.explore_outlined,
              title: 'Nearby attractions & piers',
              subtitle: 'Spot beaches, parks, and Samal connections closest to you.',
            ),
            if (statusBadge != null) ...[
              const SizedBox(height: 12),
              _PermissionStatusBanner(text: statusBadge),
            ],
            if (_errorNote != null) ...[
              const SizedBox(height: 10),
              _PermissionStatusBanner(text: _errorNote!),
            ],
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('permission-enable-location-btn'),
                onPressed: _busy ? null : _handleEnable,
                icon: _busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.location_on_outlined),
                label: Text(primaryLabel),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                key: const ValueKey('permission-manual-location-btn'),
                onPressed: _busy
                    ? null
                    : () => Navigator.of(context)
                        .pop(PermissionPromptAction.useManualLocation),
                child: Text(
                  widget.hasCustomManualFallback
                      ? 'Use manual location instead'
                      : 'Use manual location',
                ),
              ),
            ),
            Center(
              child: TextButton(
                key: const ValueKey('permission-location-not-now-btn'),
                onPressed: _busy
                    ? null
                    : () {
                        widget.repo.dismissLocationPermissionPrompt();
                        Navigator.of(context)
                            .pop(PermissionPromptAction.dismissed);
                      },
                child: const Text('Not now'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NotificationPermissionSheet extends StatefulWidget {
  final TravelRepository repo;

  const _NotificationPermissionSheet({required this.repo});

  @override
  State<_NotificationPermissionSheet> createState() =>
      _NotificationPermissionSheetState();
}

class _NotificationPermissionSheetState
    extends State<_NotificationPermissionSheet> {
  bool _busy = false;

  Future<void> _handleEnable() async {
    if (_busy) return;
    setState(() => _busy = true);
    final granted = await widget.repo.requestDeviceNotificationPermission();
    if (!mounted) return;
    if (granted) {
      Navigator.of(context).pop(PermissionPromptAction.enabled);
      return;
    }
    await widget.repo.openNotificationAppSettings();
    if (mounted) {
      Navigator.of(context).pop(PermissionPromptAction.openedSettings);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        key: const ValueKey('notification-permission-modal'),
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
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
            const SizedBox(height: 16),
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: LakbayColors.primaryLight,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(
                Icons.notifications_active_outlined,
                color: LakbayColors.primary,
                size: 24,
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Stay updated on trips & AI plans',
              style: TextStyle(
                fontFamily: 'FigGrotesk',
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: LakbayColors.tealDeep,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Enable notifications so Lakbay+ can alert you when itineraries finish building, friends invite you, or trip details change.',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: LakbayColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            const _BenefitRow(
              icon: Icons.auto_awesome_outlined,
              title: 'Background AI alerts',
              subtitle:
                  'Get notified right away if you leave Lakbay+ while a plan is generating.',
            ),
            const SizedBox(height: 8),
            const _BenefitRow(
              icon: Icons.group_outlined,
              title: 'Friends & shared trips',
              subtitle:
                  'See friend requests, trip invites, and schedule updates in real time.',
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('permission-enable-notifications-btn'),
                onPressed: _busy ? null : _handleEnable,
                icon: _busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.notifications_none_rounded),
                label: const Text('Enable Notifications'),
              ),
            ),
            const SizedBox(height: 6),
            Center(
              child: TextButton(
                key: const ValueKey('permission-notifications-not-now-btn'),
                onPressed: _busy
                    ? null
                    : () {
                        widget.repo.dismissNotificationPermissionPrompt();
                        Navigator.of(context)
                            .pop(PermissionPromptAction.dismissed);
                      },
                child: const Text('Not now'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BenefitRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _BenefitRow({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 18, color: LakbayColors.primary),
        ),
        const SizedBox(width: 10),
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
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: LakbayColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PermissionStatusBanner extends StatelessWidget {
  final String text;

  const _PermissionStatusBanner({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8ED),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: LakbayColors.cocoaOrange.withValues(alpha: 0.45),
        ),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: LakbayColors.tealDeep,
        ),
      ),
    );
  }
}
