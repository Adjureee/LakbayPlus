import 'package:flutter/material.dart';

/// The smallest comfortable touch target on a phone, in logical pixels.
const double kMinTapTarget = 48;

/// Makes the control it sits in at least [kMinTapTarget] tall, with [child] centred.
///
/// Put it inside the tappable widget (the `InkWell`/`GestureDetector`), where a
/// small vertical `Padding` used to be, so the whole 48 px band takes the tap and
/// is announced as one control.
class MinTapHeight extends StatelessWidget {
  final Widget child;
  final AlignmentGeometry alignment;

  const MinTapHeight({
    super.key,
    required this.child,
    this.alignment = Alignment.center,
  });

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: kMinTapTarget),
      child: Align(
        alignment: alignment,
        widthFactor: 1,
        heightFactor: 1,
        child: child,
      ),
    );
  }
}
