import 'package:flutter/material.dart';

class HomeCard extends StatefulWidget {
  const HomeCard({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.highlightOnHover = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool highlightOnHover;

  static const curve = Cubic(.2, .8, .2, 1);

  static Duration duration(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200);

  @override
  State<HomeCard> createState() => _HomeCardState();
}

class _HomeCardState extends State<HomeCard> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final active = _focused || _hovered;
    final edge = colors.onSurface.withValues(
        alpha: _focused
            ? .6
            : _hovered
                ? .32
                : .12);
    return MouseRegion(
      onEnter: widget.highlightOnHover
          ? (_) => setState(() => _hovered = true)
          : null,
      onExit: widget.highlightOnHover
          ? (_) => setState(() => _hovered = false)
          : null,
      child: Focus(
        canRequestFocus: false,
        includeSemantics: false,
        onFocusChange: (focused) => setState(() => _focused = focused),
        child: AnimatedContainer(
          duration: HomeCard.duration(context),
          curve: HomeCard.curve,
          padding: widget.padding,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.alphaBlend(
                    colors.onSurface.withValues(alpha: active ? .055 : .012),
                    colors.surface),
                colors.surface,
              ],
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: edge),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? .22 : .07),
                blurRadius: active ? 12 : 6,
                offset: Offset(0, active ? 4 : 2),
              ),
              BoxShadow(
                color: colors.onSurface
                    .withValues(alpha: active && dark ? .05 : 0),
                blurRadius: 8,
              ),
            ],
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
