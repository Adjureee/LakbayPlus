import 'package:flutter/material.dart';

import '../../core/lakbay_motion.dart';
import '../../theme/lakbay_theme.dart';
import 'lakbay_compass_mark.dart';

/// Icon-matched branded launch splash in canonical Lakbay Deep Teal,
/// Dark Cyan Teal, Cocoa Orange, and White. Animates the Lakbay vehicle
/// gliding forward along a crisp route path while initialization runs.
class LakbayLaunchSplash extends StatefulWidget {
  const LakbayLaunchSplash({super.key});

  @override
  State<LakbayLaunchSplash> createState() => _LakbayLaunchSplashState();
}

class _LakbayLaunchSplashState extends State<LakbayLaunchSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _progress;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    );
    _progress = CurvedAnimation(
      parent: _controller,
      curve: LakbayMotion.enter,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (LakbayMotion.reduced(context)) {
      _controller.value = 1.0;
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
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedBuilder(
                  animation: _progress,
                  builder: (_, _) {
                    final t = _progress.value;
                    return SizedBox(
                      width: 220,
                      height: 82,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Positioned(
                            left: 12,
                            right: 12,
                            bottom: 14,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(999),
                              child: Stack(
                                children: [
                                  Container(
                                    height: 4,
                                    color: Colors.white.withValues(alpha: 0.16),
                                  ),
                                  FractionallySizedBox(
                                    widthFactor: t.clamp(0.05, 1.0),
                                    child: Container(
                                      height: 4,
                                      color: LakbayColors.cocoaOrange,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Align(
                            alignment: Alignment(-0.75 + (1.50 * t), -0.15),
                            child: const LakbayCompassMark(
                              size: 56,
                              primaryColor: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 18),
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
