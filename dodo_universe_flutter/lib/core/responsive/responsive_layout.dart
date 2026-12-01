import 'package:flutter/material.dart';

/// Centralized responsive design breakpoints and layout helpers for DODO Universe.
class ResponsiveLayout {
  /// Mobile phones (portrait and small landscape)
  static const double mobileBreakpoint = 600.0;

  /// Tablets, foldables, and small laptops
  static const double tabletBreakpoint = 1024.0;

  /// Standard desktop monitors and wide screens
  static const double desktopBreakpoint = 1440.0;

  static bool isMobile(BuildContext context) =>
      MediaQuery.sizeOf(context).width < mobileBreakpoint;

  static bool isTablet(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= mobileBreakpoint &&
      MediaQuery.sizeOf(context).width < tabletBreakpoint;

  static bool isDesktop(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= tabletBreakpoint;

  static bool isWide(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= mobileBreakpoint;
}

/// Adaptive layout builder that inspects parent constraints and selects
/// the optimal layout: mobile, tablet, or desktop.
class ResponsiveBuilder extends StatelessWidget {
  final Widget Function(BuildContext context, BoxConstraints constraints)
      mobile;
  final Widget Function(BuildContext context, BoxConstraints constraints)?
      tablet;
  final Widget Function(BuildContext context, BoxConstraints constraints)?
      desktop;

  const ResponsiveBuilder({
    super.key,
    required this.mobile,
    this.tablet,
    this.desktop,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= ResponsiveLayout.tabletBreakpoint &&
            desktop != null) {
          return desktop!(context, constraints);
        }
        if (constraints.maxWidth >= ResponsiveLayout.mobileBreakpoint &&
            tablet != null) {
          return tablet!(context, constraints);
        }
        return mobile(context, constraints);
      },
    );
  }
}

/// Container that applies sensible responsive padding and maximum width
/// to prevent visual stretching on widescreen monitors.
class ResponsiveContainer extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  final EdgeInsetsGeometry? padding;

  const ResponsiveContainer({
    super.key,
    required this.child,
    this.maxWidth = 1100,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final defaultPadding = EdgeInsets.symmetric(
      horizontal: width >= ResponsiveLayout.tabletBreakpoint
          ? 32
          : (width >= ResponsiveLayout.mobileBreakpoint ? 24 : 16),
      vertical: width >= ResponsiveLayout.mobileBreakpoint ? 24 : 16,
    );

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(
          padding: padding ?? defaultPadding,
          child: child,
        ),
      ),
    );
  }
}

/// Responsive row or column: renders children side-by-side in a Row
/// when wide, and stacked in a Column when narrow.
class ResponsiveRowColumn extends StatelessWidget {
  final List<Widget> children;
  final double breakpoint;
  final CrossAxisAlignment crossAxisAlignment;
  final MainAxisAlignment mainAxisAlignment;
  final double spacing;
  final bool? isColumn;

  const ResponsiveRowColumn({
    super.key,
    required this.children,
    this.breakpoint = ResponsiveLayout.mobileBreakpoint,
    this.crossAxisAlignment = CrossAxisAlignment.start,
    this.mainAxisAlignment = MainAxisAlignment.start,
    this.spacing = 16,
    this.isColumn,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide =
            isColumn != null ? !isColumn! : constraints.maxWidth >= breakpoint;
        if (isWide) {
          return Row(
            crossAxisAlignment: crossAxisAlignment,
            mainAxisAlignment: mainAxisAlignment,
            children: _buildSpacedChildren(true),
          );
        }
        return Column(
          crossAxisAlignment: crossAxisAlignment,
          mainAxisAlignment: mainAxisAlignment,
          children: _buildSpacedChildren(false),
        );
      },
    );
  }

  List<Widget> _buildSpacedChildren(bool isHorizontal) {
    if (children.isEmpty) return [];
    final List<Widget> spaced = [];
    for (int i = 0; i < children.length; i++) {
      final child = children[i];
      if (isHorizontal) {
        spaced.add(child);
      } else {
        if (child is Expanded) {
          spaced.add(child.child);
        } else if (child is Flexible) {
          spaced.add(child.child);
        } else {
          spaced.add(child);
        }
      }
      if (i < children.length - 1) {
        spaced.add(
          isHorizontal ? SizedBox(width: spacing) : SizedBox(height: spacing),
        );
      }
    }
    return spaced;
  }
}
