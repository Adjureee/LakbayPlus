import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/lakbay_motion.dart';
import '../../models/travel_models.dart';
import '../../theme/lakbay_theme.dart';

/// Fluid, responsive animated AI chat showcase replacing static mockups.
/// Steps through: traveler brief -> AI thinking -> staggered real Davao stops.
/// Respects `MediaQuery.disableAnimationsOf` and fits cleanly on 360x640 phones.
class AnimatedAiChatShowcase extends StatefulWidget {
  final List<ExploreTrip> catalogPlaces;

  const AnimatedAiChatShowcase({
    super.key,
    required this.catalogPlaces,
  });

  @override
  State<AnimatedAiChatShowcase> createState() => _AnimatedAiChatShowcaseState();
}

class _AnimatedAiChatShowcaseState extends State<AnimatedAiChatShowcase> {
  int _phase = 0; // 0: user prompt, 1: thinking, 2: reply + stop 1, 3: stop 2
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _timer?.cancel();
    if (LakbayMotion.reduced(context)) {
      _phase = 3;
      return;
    }
    _phase = 0;
    _timer = Timer.periodic(const Duration(milliseconds: 950), (t) {
      if (!mounted) return;
      if (_phase < 3) {
        setState(() => _phase += 1);
      } else {
        t.cancel();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  List<ExploreTrip> get _sampleStops => widget.catalogPlaces.take(2).toList();

  @override
  Widget build(BuildContext context) {
    final stops = _sampleStops;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: LakbayColors.surfaceWhite,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: LakbayColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const LakbayAvatar(size: 28),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Lakbay AI Planner',
                  style: TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    color: LakbayColors.tealDeep,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: LakbayColors.primaryLight,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  'Davao Region',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: LakbayColors.primaryDark,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 260),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: LakbayColors.primary,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Text(
                'Plan a 2-day relaxed Davao trip with island beaches and cool highland cafes.',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  height: 1.35,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          AnimatedSwitcher(
            duration: LakbayMotion.standard,
            child: _phase == 0
                ? const SizedBox(height: 24)
                : _phase == 1
                    ? Row(
                        key: const ValueKey('thinking'),
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: LakbayColors.canvasBg,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: LakbayColors.cardBorder),
                            ),
                            child: const Text(
                              'Checking routes & catalog stops…',
                              style: TextStyle(
                                fontSize: 12,
                                color: LakbayColors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      )
                    : Column(
                        key: const ValueKey('reply'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: LakbayColors.canvasBg,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: LakbayColors.cardBorder),
                            ),
                            child: const Text(
                              'Here is a balanced 2-day draft grounded in verified Davao catalog stops:',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: LakbayColors.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          for (var i = 0; i < stops.length; i++)
                            if (_phase >= i + 2)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: LakbayColors.primarySoft,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: LakbayColors.primary
                                          .withValues(alpha: 0.25),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 12,
                                        backgroundColor: LakbayColors.primary,
                                        child: Text(
                                          'D${i + 1}',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              stops[i].title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 12.5,
                                                color: LakbayColors.tealDeep,
                                              ),
                                            ),
                                            Text(
                                              stops[i].municipalityLabel,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 11,
                                                color:
                                                    LakbayColors.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                        ],
                      ),
          ),
        ],
      ),
    );
  }
}
