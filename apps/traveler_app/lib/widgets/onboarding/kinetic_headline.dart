import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/lakbay_motion.dart';
import '../../theme/lakbay_theme.dart';

/// Editorial kinetic headline for the Lakbay main intro screen.
/// Uses a clean masked vertical transition for the emphasis word, stays
/// Wrap-safe on 360px phones, and respects `MediaQuery.disableAnimationsOf`.
class KineticHeadline extends StatefulWidget {
  final Color textColor;

  const KineticHeadline({
    super.key,
    this.textColor = Colors.white,
  });

  @override
  State<KineticHeadline> createState() => _KineticHeadlineState();
}

class _KineticHeadlineState extends State<KineticHeadline> {
  static const _words = ['unforgettable.', 'effortless.', 'truly local.'];
  Timer? _timer;
  int _wordIndex = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _timer?.cancel();
    if (!LakbayMotion.reduced(context)) {
      _timer = Timer.periodic(const Duration(milliseconds: 2600), (_) {
        if (!mounted) return;
        setState(() => _wordIndex = (_wordIndex + 1) % _words.length);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = LakbayMotion.reduced(context);
    final baseStyle = TextStyle(
      fontFamily: 'FigGrotesk',
      fontSize: 28,
      height: 1.15,
      fontWeight: FontWeight.w700,
      color: widget.textColor,
      letterSpacing: -0.5,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('AI plans it.', style: baseStyle),
        Text('Your Davao guide makes it', style: baseStyle),
        const SizedBox(height: 2),
        ClipRect(
          child: AnimatedSwitcher(
            duration: reduced ? Duration.zero : LakbayMotion.page,
            switchInCurve: LakbayMotion.enter,
            switchOutCurve: LakbayMotion.exit,
            transitionBuilder: (child, animation) {
              if (reduced) return child;
              final slide = Tween<Offset>(
                begin: const Offset(0, 0.45),
                end: Offset.zero,
              ).animate(animation);
              return SlideTransition(
                position: slide,
                child: FadeTransition(opacity: animation, child: child),
              );
            },
            child: Align(
              key: ValueKey(_words[_wordIndex]),
              alignment: Alignment.centerLeft,
              child: Text(
                _words[_wordIndex],
                style: baseStyle.copyWith(
                  color: LakbayColors.cocoaOrange,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
