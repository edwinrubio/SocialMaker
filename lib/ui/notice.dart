import 'package:flutter/material.dart';

import 'tokens.dart';

/// Short message in a dark rounded box over the camera (errors, progress,
/// "recording to replace..." banners).
class Notice extends StatelessWidget {
  const Notice({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Tokens.scrim,
        borderRadius: BorderRadius.all(Radius.circular(Tokens.radiusS)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Tokens.space3,
          vertical: Tokens.space1,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 32),
          child: Center(widthFactor: 1, child: child),
        ),
      ),
    );
  }
}
