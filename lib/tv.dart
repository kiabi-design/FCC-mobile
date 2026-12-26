import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Margins for screens that cut their edges off, and arrows that can always
/// leave a text field.
class TvFrame extends StatelessWidget {
  const TvFrame(this.child, {super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) {
          final direction = switch (event.logicalKey) {
            LogicalKeyboardKey.arrowUp => TraversalDirection.up,
            LogicalKeyboardKey.arrowDown => TraversalDirection.down,
            _ => null,
          };
          if (direction == null || event is KeyUpEvent) {
            return KeyEventResult.ignored;
          }
          final focused = FocusManager.instance.primaryFocus;
          return focused != null && focused.focusInDirection(direction)
              ? KeyEventResult.handled
              : KeyEventResult.ignored;
        },
        child: ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 18),
            child: child,
          ),
        ),
      );
}
