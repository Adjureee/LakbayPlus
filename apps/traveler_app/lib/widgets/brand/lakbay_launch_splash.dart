import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/lakbay_motion.dart';
import '../../theme/lakbay_theme.dart';

/// Branded launch splash in canonical Lakbay Deep Teal, Dark Cyan Teal,
/// Cocoa Orange, and White. Animates a moving travel vehicle gliding forward
/// along a Davao route line toward a destination pin before transitioning into
/// the app.
class LakbayLaunchSplash extends StatefulWidget {
  final VoidCallback? onFinished;

  const LakbayLaunchSplash({super.key, this.onFinished});

  @override
  State<LakbayLaunchSplash> createState() => _LakbayLaunchSplashState();
}

class _LakbayLaunchSplashState extends State<LakbayLaunchSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _progress;
  bool _notified = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1450),
    );
    _progress = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOutCubic,
    );
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _notifyOnce();
      }
    });
  }

  void _notifyOnce() {
    if (_notified) return;
    _notified = true;
    final cb = widget.onFinished;
    if (cb == null) return;
    Future<void>.delayed(const Duration(milliseconds: 180), () {
      if (mounted) cb();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (LakbayMotion.reduced(context)) {
      _controller.value = 1.0;
      _notifyOnce();
    } else if (!_controller.isAnimating && _controller.value == 0.0) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: LakbayColors.tealDeep,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedBuilder(
                  animation: _progress,
                  builder: (_, _) {
                    final t = _progress.value;
                    final bounce = math.sin(t * math.pi * 6) * 1.4;
                    return SizedBox(
                      width: 260,
                      height: 92,
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: [
                          // Road surface track
                          Positioned(
                            left: 16,
                            right: 16,
                            bottom: 18,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(999),
                              child: Stack(
                                children: [
                                  Container(
                                    height: 6,
                                    color: Colors.white.withValues(alpha: 0.16),
                                  ),
                                  FractionallySizedBox(
                                    widthFactor: t.clamp(0.06, 1.0),
                                    child: Container(
                                      height: 6,
                                      decoration: BoxDecoration(
                                        color: LakbayColors.cocoaOrange,
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          // Start dot
                          Positioned(
                            left: 12,
                            bottom: 16,
                            child: Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                color: LakbayColors.cocoaOrange,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                          // Destination pin
                          Positioned(
                            right: 8,
                            bottom: 16,
                            child: Icon(
                              Icons.location_on_rounded,
                              size: 20,
                              color: t > 0.88
                                  ? LakbayColors.cocoaOrange
                                  : Colors.white.withValues(alpha: 0.55),
                            ),
                          ),
                          // Moving travel vehicle gliding left -> right
                          Align(
                            alignment: Alignment(-0.82 + (1.58 * t), -0.18),
                            child: Transform.translate(
                              offset: Offset(0, bounce),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // Subtle speed streaks behind vehicle
                                  if (t > 0.05 && t < 0.96)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 4),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          Container(
                                            width: 12,
                                            height: 2,
                                            decoration: BoxDecoration(
                                              color: LakbayColors.cocoaOrange
                                                  .withValues(alpha: 0.85),
                                              borderRadius:
                                                  BorderRadius.circular(2),
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Container(
                                            width: 7,
                                            height: 2,
                                            decoration: BoxDecoration(
                                              color: Colors.white
                                                  .withValues(alpha: 0.55),
                                              borderRadius:
                                                  BorderRadius.circular(2),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  Container(
                                    width: 48,
                                    height: 48,
                                    decoration: BoxDecoration(
                                      color: LakbayColors.primary,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: Colors.white.withValues(
                                          alpha: 0.28,
                                        ),
                                        width: 1.5,
                                      ),
                                    ),
                                    child: const Icon(
                                      Icons.directions_car_filled_rounded,
                                      color: Colors.white,
                                      size: 26,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 16),
                const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: LakbayBrandWordmark(
                    fontSize: 30,
                    lightText: true,
                    showTagline: true,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
