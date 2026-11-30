import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/lakbay_theme.dart';
import '../brand/lakbay_compass_mark.dart';

/// Calm, editorial "Generating Itinerary" progress card for AI chat.
///
/// Uses subtle Lakbay compass rotation and a 3-node route rail in the
/// canonical Teal / Cocoa Orange / White palette with zero neon glows,
/// honoring [MediaQuery.disableAnimationsOf].
class LakbayGeneratingCard extends StatefulWidget {
  final String? statusText;

  const LakbayGeneratingCard({super.key, this.statusText});

  @override
  State<LakbayGeneratingCard> createState() => _LakbayGeneratingCardState();
}

class _LakbayGeneratingCardState extends State<LakbayGeneratingCard>
    with SingleTickerProviderStateMixin {
  static const _stages = <String>[
    'Reading your Davao stops',
    'Checking routes & pacing',
    'Building your day-by-day plan',
  ];

  late final AnimationController _controller;
  Timer? _stageTimer;
  int _stageIndex = 0;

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
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (disableAnim) {
      _controller.stop();
      _stageTimer?.cancel();
      _stageTimer = null;
    } else {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
      _stageTimer ??= Timer.periodic(const Duration(milliseconds: 2200), (_) {
        if (!mounted) return;
        setState(() {
          if (_stageIndex < _stages.length - 1) {
            _stageIndex++;
          }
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
    final headline = (widget.statusText ?? '').trim().isNotEmpty
        ? widget.statusText!.trim()
        : '${_stages[_stageIndex]}...';

    return Container(
      key: const ValueKey('lakbay-generating-card'),
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: LakbayColors.cardBorder),
        boxShadow: [
          BoxShadow(
            color: LakbayColors.tealDeep.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _controller,
                builder: (_, child) {
                  final angle = reduced
                      ? 0.0
                      : math.sin(_controller.value * 2 * math.pi) * 0.22;
                  return Transform.rotate(angle: angle, child: child);
                },
                child: const LakbayCompassMark(size: 20),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  headline,
                  style: const TextStyle(
                    fontFamily: 'FigGrotesk',
                    color: LakbayColors.tealDeep,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              for (var i = 0; i < _stages.length; i++) ...[
                _StageNode(
                  active: i <= _stageIndex,
                  current: i == _stageIndex,
                  reduced: reduced,
                ),
                if (i < _stages.length - 1)
                  Expanded(
                    child: Container(
                      height: 2,
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: i < _stageIndex
                            ? LakbayColors.primary
                            : LakbayColors.cardBorder,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _stages[_stageIndex],
            style: const TextStyle(
              fontSize: 11.5,
              color: LakbayColors.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _StageNode extends StatelessWidget {
  final bool active;
  final bool current;
  final bool reduced;

  const _StageNode({
    required this.active,
    required this.current,
    required this.reduced,
  });

  @override
  Widget build(BuildContext context) {
    final color = current
        ? LakbayColors.cocoaOrange
        : (active ? LakbayColors.primary : LakbayColors.cardBorder);
    return AnimatedContainer(
      duration: reduced ? Duration.zero : const Duration(milliseconds: 240),
      width: current ? 10 : 8,
      height: current ? 10 : 8,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
      ),
    );
  }
}
