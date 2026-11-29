import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/lakbay_motion.dart';
import '../../theme/lakbay_theme.dart';

/// Bespoke editorial launch sequence in canonical Lakbay Deep Teal (#0D2E32),
/// Dark Cyan Teal (#20878E), Cocoa Orange (#D66F29), and Crisp White.
///
/// Renders subtle Davao topographic contour lines, a sweeping S-curve route
/// drawn progressively via PathMetric, and a custom-drawn vector travel cruiser
/// rotating along the curve tangent before revealing the Lakbay+ wordmark.
class LakbayLaunchSplash extends StatefulWidget {
  final VoidCallback? onFinished;

  const LakbayLaunchSplash({super.key, this.onFinished});

  @override
  State<LakbayLaunchSplash> createState() => _LakbayLaunchSplashState();
}

class _LakbayLaunchSplashState extends State<LakbayLaunchSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _notified = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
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
    Future<void>.delayed(const Duration(milliseconds: 120), () {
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
      body: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final v = _controller.value;
          final contourOpacity = Curves.easeOut.transform(
            (v / 0.22).clamp(0.0, 1.0),
          );
          final journeyT = LakbayMotion.enter.transform(
            ((v - 0.05) / 0.72).clamp(0.0, 1.0),
          );
          final arrivalT = Curves.easeOutCubic.transform(
            ((v - 0.72) / 0.24).clamp(0.0, 1.0),
          );
          final wordmarkT = LakbayMotion.enter.transform(
            ((v - 0.50) / 0.36).clamp(0.0, 1.0),
          );
          final parallaxX = (journeyT - 0.5) * -18.0;

          return Stack(
            fit: StackFit.expand,
            children: [
              // Subtle architectural Davao topographic contour rings with parallax depth
              IgnorePointer(
                child: CustomPaint(
                  painter: _TopoContourPainter(
                    opacity: contourOpacity,
                    parallaxX: parallaxX,
                  ),
                ),
              ),
              SafeArea(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          key: const ValueKey('lakbay-launch-vehicle'),
                          width: 280,
                          height: 124,
                          child: CustomPaint(
                            painter: _RouteJourneyPainter(
                              journeyProgress: journeyT,
                              arrivalProgress: arrivalT,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Opacity(
                          opacity: wordmarkT,
                          child: Transform.translate(
                            offset: Offset(0, 12 * (1 - wordmarkT)),
                            child: Transform.scale(
                              scale: 0.94 + 0.06 * wordmarkT,
                              child: const FittedBox(
                                fit: BoxFit.scaleDown,
                                child: LakbayBrandWordmark(
                                  fontSize: 32,
                                  lightText: true,
                                  showTagline: true,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TopoContourPainter extends CustomPainter {
  final double opacity;
  final double parallaxX;

  const _TopoContourPainter({required this.opacity, this.parallaxX = 0.0});

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0.01) return;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = Colors.white.withValues(alpha: 0.065 * opacity);

    final center = Offset(size.width * 0.52 + parallaxX, size.height * 0.44);
    for (var i = 1; i <= 5; i++) {
      final rx = size.width * (0.20 + i * 0.13);
      final ry = size.height * (0.10 + i * 0.085);
      final path = Path();
      const steps = 48;
      for (var s = 0; s <= steps; s++) {
        final a = (s / steps) * math.pi * 2;
        final wobble = 1.0 + 0.06 * math.sin(a * 3 + i) + 0.04 * math.cos(a * 2 - i);
        final x = center.dx + math.cos(a) * rx * wobble;
        final y = center.dy + math.sin(a) * ry * wobble;
        if (s == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      path.close();
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _TopoContourPainter oldDelegate) =>
      oldDelegate.opacity != opacity || oldDelegate.parallaxX != parallaxX;
}

class _RouteJourneyPainter extends CustomPainter {
  final double journeyProgress;
  final double arrivalProgress;

  const _RouteJourneyPainter({
    required this.journeyProgress,
    required this.arrivalProgress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final start = Offset(24, size.height * 0.78);
    final end = Offset(size.width - 28, size.height * 0.28);

    // Sweeping coastal-to-highland S-curve
    final routePath = Path()
      ..moveTo(start.dx, start.dy)
      ..cubicTo(
        size.width * 0.34,
        size.height * 0.88,
        size.width * 0.56,
        size.height * 0.14,
        end.dx,
        end.dy,
      );

    final metrics = routePath.computeMetrics().toList();
    if (metrics.isEmpty) return;
    final metric = metrics.first;
    final totalLen = metric.length;

    // 1) Faint dashed guide road ahead
    final guidePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: 0.16);

    const dashLen = 6.0;
    const gapLen = 7.0;
    var dist = 0.0;
    while (dist < totalLen) {
      final next = math.min(dist + dashLen, totalLen);
      canvas.drawPath(metric.extractPath(dist, next), guidePaint);
      dist += dashLen + gapLen;
    }

    // 2) Active Cocoa Orange journey trail behind vehicle
    final currentDist = (totalLen * journeyProgress).clamp(0.0, totalLen);
    if (currentDist > 1.0) {
      final activePath = metric.extractPath(0, currentDist);

      // Soft ambient teal-orange glow under active route
      canvas.drawPath(
        activePath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7.0
          ..strokeCap = StrokeCap.round
          ..color = LakbayColors.cocoaOrange.withValues(alpha: 0.22),
      );

      // Crisp primary route stroke
      canvas.drawPath(
        activePath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..strokeCap = StrokeCap.round
          ..color = LakbayColors.cocoaOrange,
      );
    }

    // 3) Origin anchor dot (Davao start)
    canvas.drawCircle(
      start,
      4.5,
      Paint()..color = LakbayColors.cocoaOrange,
    );
    canvas.drawCircle(
      start,
      4.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = Colors.white,
    );

    // 4) Destination beacon at end
    if (arrivalProgress > 0.01) {
      canvas.drawCircle(
        end,
        6 + 14 * arrivalProgress,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = LakbayColors.cocoaOrange
              .withValues(alpha: (1 - arrivalProgress) * 0.65),
      );
    }
    canvas.drawCircle(
      end,
      5.0,
      Paint()
        ..color = arrivalProgress > 0.1
            ? Colors.white
            : Colors.white.withValues(alpha: 0.35),
    );
    if (arrivalProgress > 0.1) {
      canvas.drawCircle(
        end,
        2.4,
        Paint()..color = LakbayColors.cocoaOrange,
      );
    }

    // 5) Custom vector travel cruiser gliding & rotating along curve tangent
    final tangent = metric.getTangentForOffset(currentDist);
    if (tangent != null) {
      canvas.save();
      canvas.translate(tangent.position.dx, tangent.position.dy);
      // Tangent angle points in direction of travel; flip Y for screen coords.
      canvas.rotate(-tangent.angle);

      // Subtle headlight beam cone ahead of the vehicle
      if (journeyProgress > 0.04 && journeyProgress < 0.96) {
        final beamPath = Path()
          ..moveTo(15, -4)
          ..lineTo(44, -14)
          ..lineTo(44, 4)
          ..lineTo(15, -1)
          ..close();
        canvas.drawPath(
          beamPath,
          Paint()
            ..shader = LinearGradient(
              colors: [
                LakbayColors.cocoaOrange.withValues(alpha: 0.42),
                LakbayColors.cocoaOrange.withValues(alpha: 0.0),
              ],
            ).createShader(const Rect.fromLTWH(15, -14, 30, 18)),
        );
      }

      // Offset slightly above the route line so wheels ride the track
      canvas.translate(0, -10);

      // Sleek minimalist tour van / cruiser body
      final bodyPath = Path()
        ..moveTo(-16, 4)
        ..lineTo(-16, -4)
        ..quadraticBezierTo(-16, -10, -10, -10)
        ..lineTo(4, -10)
        ..quadraticBezierTo(10, -10, 13, -4)
        ..lineTo(16, -2)
        ..quadraticBezierTo(18, -1, 18, 2)
        ..lineTo(18, 4)
        ..quadraticBezierTo(18, 6, 15, 6)
        ..lineTo(-14, 6)
        ..quadraticBezierTo(-16, 6, -16, 4)
        ..close();

      canvas.drawPath(bodyPath, Paint()..color = Colors.white);

      // Roof travel rack accent
      canvas.drawLine(
        const Offset(-11, -12.2),
        const Offset(2, -12.2),
        Paint()
          ..color = LakbayColors.cocoaOrange
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round,
      );

      // Cabin window cutout (Deep Teal)
      final windowPath = Path()
        ..moveTo(-11, -3.2)
        ..lineTo(-11, -7.2)
        ..lineTo(3.5, -7.2)
        ..lineTo(9.2, -3.2)
        ..close();
      canvas.drawPath(windowPath, Paint()..color = LakbayColors.tealDeep);

      // Front & rear wheels
      for (final wx in const [-9.5, 9.5]) {
        canvas.drawCircle(
          Offset(wx, 6.2),
          3.6,
          Paint()..color = LakbayColors.tealDeep,
        );
        canvas.drawCircle(
          Offset(wx, 6.2),
          1.8,
          Paint()..color = Colors.white,
        );
      }

      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _RouteJourneyPainter oldDelegate) =>
      oldDelegate.journeyProgress != journeyProgress ||
      oldDelegate.arrivalProgress != arrivalProgress;
}
