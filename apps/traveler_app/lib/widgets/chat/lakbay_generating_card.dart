import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/lakbay_motion.dart';
import '../../theme/lakbay_theme.dart';
import '../brand/lakbay_ai_avatar.dart';

/// Fluid route-pulse progress card for AI chat responses and itinerary builds.
///
/// Renders an upright [LakbayAiAvatar] inside a smooth orbiting progress halo,
/// cross-faded status updates with a 3-dot wave, and a gliding gradient beam
/// across the 3-stage Davao route rail, honoring [MediaQuery.disableAnimationsOf].
class LakbayGeneratingCard extends StatefulWidget {
  final String? statusText;
  final bool compact;

  const LakbayGeneratingCard({
    super.key,
    this.statusText,
    this.compact = false,
  });

  @override
  State<LakbayGeneratingCard> createState() => _LakbayGeneratingCardState();
}

class _LakbayGeneratingCardState extends State<LakbayGeneratingCard>
    with SingleTickerProviderStateMixin {
  static const _stages = <String>[
    'Reading your Davao picks',
    'Checking routes & travel times',
    'Crafting your tailored reply',
  ];

  late final AnimationController _controller;
  Timer? _stageTimer;
  int _stageIndex = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (disableAnim) {
      _controller.stop();
      _stageTimer?.cancel();
      _stageTimer = null;
    } else {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
      _stageTimer ??= Timer.periodic(const Duration(milliseconds: 2000), (_) {
        if (!mounted) return;
        setState(() {
          _stageIndex = (_stageIndex + 1) % _stages.length;
        });
      });
    }
  }

  @override
  void dispose() {
    _stageTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final customStatus = (widget.statusText ?? '').trim();
    final hasCustomStatus = customStatus.isNotEmpty;
    final headline =
        hasCustomStatus ? customStatus : _stages[_stageIndex];
    final subtitle = hasCustomStatus
        ? _stages[_stageIndex]
        : 'Verified Region XI catalog · zero invented details';
    final avatarDiameter = widget.compact ? 28.0 : 34.0;
    final haloSize = avatarDiameter + 10.0;

    return Container(
      key: const ValueKey('lakbay-generating-card'),
      constraints: BoxConstraints(maxWidth: widget.compact ? 290 : 324),
      padding: EdgeInsets.fromLTRB(
        widget.compact ? 12 : 14,
        widget.compact ? 10 : 12,
        widget.compact ? 14 : 16,
        widget.compact ? 10 : 13,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Colors.white.withValues(alpha: 0.98),
            LakbayColors.primarySoft.withValues(alpha: 0.95),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(widget.compact ? 18 : 20),
        border: Border.all(
          color: LakbayColors.primary.withValues(alpha: 0.24),
        ),
        boxShadow: [
          BoxShadow(
            color: LakbayColors.tealDeep.withValues(alpha: 0.12),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = reduced ? 0.35 : _controller.value;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: haloSize,
                    height: haloSize,
                    child: CustomPaint(
                      painter: _OrbitHaloPainter(
                        progress: t,
                        reduced: reduced,
                      ),
                      child: Center(
                        child: LakbayAiAvatar(diameter: avatarDiameter),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: AnimatedSwitcher(
                                duration: reduced
                                    ? Duration.zero
                                    : LakbayMotion.standard,
                                switchInCurve: LakbayMotion.enter,
                                transitionBuilder: (child, anim) =>
                                    FadeTransition(
                                  opacity: anim,
                                  child: SlideTransition(
                                    position: Tween<Offset>(
                                      begin: const Offset(0, 0.16),
                                      end: Offset.zero,
                                    ).animate(anim),
                                    child: child,
                                  ),
                                ),
                                child: Align(
                                  key: ValueKey(headline),
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    headline,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: 'FigGrotesk',
                                      color: LakbayColors.tealDeep,
                                      fontSize: widget.compact ? 13 : 13.8,
                                      fontWeight: FontWeight.w700,
                                      height: 1.25,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            _WaveDots(progress: t, reduced: reduced),
                          ],
                        ),
                        if (!widget.compact) ...[
                          const SizedBox(height: 2),
                          AnimatedSwitcher(
                            duration: reduced
                                ? Duration.zero
                                : LakbayMotion.quick,
                            child: Align(
                              key: ValueKey(subtitle),
                              alignment: Alignment.centerLeft,
                              child: Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: LakbayColors.textSecondary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: widget.compact ? 8 : 11),
              _RoutePulseRail(
                stageCount: _stages.length,
                activeIndex: _stageIndex,
                progress: t,
                reduced: reduced,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _OrbitHaloPainter extends CustomPainter {
  final double progress;
  final bool reduced;

  const _OrbitHaloPainter({
    required this.progress,
    required this.reduced,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) / 2) - 1.5;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = LakbayColors.primary.withValues(alpha: 0.16),
    );

    final rect = Rect.fromCircle(center: center, radius: radius);
    final startAngle = -math.pi / 2 + (progress * math.pi * 2);
    canvas.drawArc(
      rect,
      startAngle,
      math.pi * 0.9,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..shader = SweepGradient(
          startAngle: startAngle,
          endAngle: startAngle + math.pi * 0.9,
          colors: const [
            LakbayColors.primaryLight,
            LakbayColors.primary,
            LakbayColors.cocoaOrange,
          ],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _OrbitHaloPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.reduced != reduced;
}

class _WaveDots extends StatelessWidget {
  final double progress;
  final bool reduced;

  const _WaveDots({required this.progress, required this.reduced});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 3; i++) ...[
          if (i > 0) const SizedBox(width: 3.5),
          Transform.translate(
            offset: Offset(
              0,
              reduced
                  ? 0
                  : -2.4 *
                      math.max(
                        0.0,
                        math.sin((progress * math.pi * 2) - (i * 0.85)),
                      ),
            ),
            child: Container(
              width: 4.5,
              height: 4.5,
              decoration: BoxDecoration(
                color: i == 2
                    ? LakbayColors.cocoaOrange
                    : LakbayColors.primary,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _RoutePulseRail extends StatelessWidget {
  final int stageCount;
  final int activeIndex;
  final double progress;
  final bool reduced;

  const _RoutePulseRail({
    required this.stageCount,
    required this.activeIndex,
    required this.progress,
    required this.reduced,
  });

  @override
  Widget build(BuildContext context) {
    final beamX = reduced ? 0.5 : (progress * 1.4) - 0.2;
    return Row(
      children: [
        for (var i = 0; i < stageCount; i++) ...[
          _StageNode(
            active: i <= activeIndex,
            current: i == activeIndex,
            pulse: reduced ? 0.5 : (0.5 + 0.5 * math.sin(progress * math.pi * 2)),
            reduced: reduced,
          ),
          if (i < stageCount - 1)
            Expanded(
              child: Container(
                height: 3,
                margin: const EdgeInsets.symmetric(horizontal: 5),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(3),
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    stops: [
                      (beamX - 0.25).clamp(0.0, 1.0),
                      beamX.clamp(0.0, 1.0),
                      (beamX + 0.25).clamp(0.0, 1.0),
                    ],
                    colors: [
                      i < activeIndex
                          ? LakbayColors.primary.withValues(alpha: 0.72)
                          : LakbayColors.cardBorder.withValues(alpha: 0.65),
                      i == activeIndex
                          ? LakbayColors.cocoaOrange.withValues(alpha: 0.88)
                          : LakbayColors.primary,
                      i < activeIndex
                          ? LakbayColors.primary.withValues(alpha: 0.72)
                          : LakbayColors.cardBorder.withValues(alpha: 0.65),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _StageNode extends StatelessWidget {
  final bool active;
  final bool current;
  final double pulse;
  final bool reduced;

  const _StageNode({
    required this.active,
    required this.current,
    required this.pulse,
    required this.reduced,
  });

  @override
  Widget build(BuildContext context) {
    final color = current
        ? LakbayColors.cocoaOrange
        : (active ? LakbayColors.primary : LakbayColors.cardBorder);
    final size = current ? 10.0 : 8.0;
    return SizedBox(
      width: 16,
      height: 16,
      child: Center(
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (current && !reduced)
              Container(
                width: 10 + (6 * pulse),
                height: 10 + (6 * pulse),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: LakbayColors.cocoaOrange
                      .withValues(alpha: 0.28 * (1.0 - pulse * 0.65)),
                ),
              ),
            AnimatedContainer(
              duration:
                  reduced ? Duration.zero : const Duration(milliseconds: 240),
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
