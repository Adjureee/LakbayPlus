import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/lakbay_motion.dart';
import '../../theme/lakbay_theme.dart';

/// Calm, high-craft planning transition shown while Lakbay+ AI drafts the
/// traveler's first Davao Region itinerary. Uses canonical Teal, Cocoa Orange,
/// and White/Mist tones with honest real-stage progress indicators and full
/// `MediaQuery.disableAnimations` support.
class FirstPlanLoadingView extends StatefulWidget {
  final int progressPercent;
  final String routeSummary;

  const FirstPlanLoadingView({
    super.key,
    required this.progressPercent,
    required this.routeSummary,
  });

  @override
  State<FirstPlanLoadingView> createState() => _FirstPlanLoadingViewState();
}

class _FirstPlanLoadingViewState extends State<FirstPlanLoadingView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (LakbayMotion.reduced(context)) {
      _controller.stop();
      _controller.value = 0.65;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int get _activeStage {
    if (widget.progressPercent >= 72) return 2;
    if (widget.progressPercent >= 36) return 1;
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    const stages = [
      'Matching your Davao preferences',
      'Calculating routes & transit times',
      'Organizing your day-by-day plan',
    ];
    final activeIdx = _activeStage;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: LakbayColors.surfaceWhite,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: LakbayColors.cardBorder),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedBuilder(
            animation: _controller,
            builder: (_, _) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 112,
                  height: 112,
                  child: CustomPaint(
                    painter: _CompassRoutePainter(progress: _controller.value),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  widget.routeSummary,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    color: LakbayColors.tealDeep,
                  ),
                ),
                const SizedBox(height: 16),
                for (var i = 0; i < stages.length; i++) ...[
                  _StageRow(
                    label: stages[i],
                    isDone: i < activeIdx,
                    isActive: i == activeIdx,
                    pulse: 0.5 + 0.5 * math.sin(_controller.value * math.pi * 2),
                  ),
                  if (i < stages.length - 1) const SizedBox(height: 10),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StageRow extends StatelessWidget {
  final String label;
  final bool isDone;
  final bool isActive;
  final double pulse;

  const _StageRow({
    required this.label,
    required this.isDone,
    required this.isActive,
    this.pulse = 0.5,
  });

  @override
  Widget build(BuildContext context) {
    final Color iconColor = isDone
        ? LakbayColors.successGreen
        : (isActive ? LakbayColors.cocoaOrange : LakbayColors.textMuted);

    return AnimatedContainer(
      duration: LakbayMotion.standard,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: isActive
            ? LakbayColors.primarySoft.withValues(alpha: 0.85)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isActive
              ? LakbayColors.primary.withValues(alpha: 0.2 + 0.25 * pulse)
              : Colors.transparent,
        ),
      ),
      child: Row(
        children: [
          AnimatedContainer(
            duration: LakbayMotion.standard,
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: isDone
                  ? LakbayColors.successGreen.withValues(alpha: 0.14)
                  : (isActive
                      ? LakbayColors.cocoaOrange
                          .withValues(alpha: 0.12 + 0.1 * pulse)
                      : LakbayColors.canvasBg),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isDone
                  ? Icons.check_rounded
                  : (isActive ? Icons.explore_rounded : Icons.circle_outlined),
              size: 14,
              color: iconColor,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: isActive || isDone ? FontWeight.w600 : FontWeight.w500,
                color: isActive || isDone
                    ? LakbayColors.tealDeep
                    : LakbayColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CompassRoutePainter extends CustomPainter {
  final double progress;

  const _CompassRoutePainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerRadius = size.width * 0.44;
    final innerRadius = size.width * 0.30;
    final pulse = 0.5 + 0.5 * math.sin(progress * math.pi * 2);

    // Breathing ripple halo around outer ring
    canvas.drawCircle(
      center,
      outerRadius + (4.5 * pulse),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = LakbayColors.primary.withValues(alpha: 0.22 * (1.0 - pulse)),
    );

    // Outer subtle compass ring
    canvas.drawCircle(
      center,
      outerRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = LakbayColors.cardBorder,
    );

    // Sweeping Teal progress arc + secondary warm counter-arc
    final sweepRect = Rect.fromCircle(center: center, radius: outerRadius);
    final startAngle = -math.pi / 2 + (progress * math.pi * 2);
    canvas.drawArc(
      sweepRect,
      startAngle,
      math.pi * 1.15,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round
        ..color = LakbayColors.primary,
    );
    canvas.drawArc(
      sweepRect,
      startAngle + math.pi * 1.25,
      math.pi * 0.35,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..color = LakbayColors.cocoaOrange.withValues(alpha: 0.72),
    );

    // Inner dashed route ring
    const tickCount = 12;
    final tickPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..color = LakbayColors.primaryLight;
    for (var i = 0; i < tickCount; i++) {
      final a = (i / tickCount) * math.pi * 2;
      final p1 = Offset(
        center.dx + math.cos(a) * (innerRadius - 3),
        center.dy + math.sin(a) * (innerRadius - 3),
      );
      final p2 = Offset(
        center.dx + math.cos(a) * (innerRadius + 3),
        center.dy + math.sin(a) * (innerRadius + 3),
      );
      canvas.drawLine(p1, p2, tickPaint);
    }

    // Center compass needle (gentle rhythmic sway)
    final sway = math.sin(progress * math.pi * 2) * 0.28;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-math.pi / 4 + sway);

    final northPath = Path()
      ..moveTo(0, -18)
      ..lineTo(6, 0)
      ..lineTo(-6, 0)
      ..close();
    canvas.drawPath(northPath, Paint()..color = LakbayColors.cocoaOrange);

    final southPath = Path()
      ..moveTo(0, 18)
      ..lineTo(6, 0)
      ..lineTo(-6, 0)
      ..close();
    canvas.drawPath(southPath, Paint()..color = LakbayColors.tealDeep);

    canvas.drawCircle(Offset.zero, 3.2, Paint()..color = Colors.white);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CompassRoutePainter oldDelegate) =>
      oldDelegate.progress != progress;
}
