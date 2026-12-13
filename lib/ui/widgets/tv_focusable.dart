import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Card/tile wrapper with clear high-contrast focus highlight for Android TV D-Pad navigation
class TvFocusableCard extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final bool selected;
  final bool autofocus;
  final EdgeInsetsGeometry padding;
  final BorderRadius borderRadius;

  const TvFocusableCard({
    super.key,
    required this.child,
    this.onTap,
    this.selected = false,
    this.autofocus = false,
    this.padding = const EdgeInsets.all(14),
    this.borderRadius = const BorderRadius.all(Radius.circular(14)),
  });

  @override
  State<TvFocusableCard> createState() => _TvFocusableCardState();
}

class _TvFocusableCardState extends State<TvFocusableCard> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderColor = _focused
        ? cs.primary
        : widget.selected
            ? cs.primary.withValues(alpha: 0.75)
            : (_hovered
                ? cs.primary.withValues(alpha: 0.4)
                : (isDark ? const Color(0xFF2B3B54) : Colors.grey.shade200));

    final bgColor = widget.selected
        ? cs.primary.withValues(alpha: isDark ? 0.18 : 0.1)
        : (_focused
            ? cs.primary.withValues(alpha: isDark ? 0.14 : 0.08)
            : (isDark ? const Color(0xFF162032) : Colors.white));

    return FocusableActionDetector(
      autofocus: widget.autofocus,
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap?.call();
            return null;
          },
        ),
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: widget.borderRadius,
          border: Border.all(
            color: borderColor,
            width: _focused ? 2.5 : (widget.selected ? 1.8 : 1.0),
          ),
          boxShadow: _focused
              ? [
                  BoxShadow(
                    color: cs.primary.withValues(alpha: 0.32),
                    blurRadius: 12,
                    spreadRadius: 1,
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: widget.borderRadius,
            child: Padding(
              padding: widget.padding,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
