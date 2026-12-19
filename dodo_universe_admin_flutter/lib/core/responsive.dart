import 'package:flutter/material.dart';

/// Standard responsive design breakpoints and layout helpers for DODO Universe Admin.
class AdminResponsive {
  /// Mobile phones (portrait and small landscape)
  static const double mobileBreakpoint = 600.0;

  /// Compact screens / tablets / narrow laptop splits
  static const double tabletBreakpoint = 992.0;

  /// Standard desktop monitors
  static const double desktopBreakpoint = 1440.0;

  static bool isMobile(BuildContext context) =>
      MediaQuery.sizeOf(context).width < mobileBreakpoint;

  static bool isTablet(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= mobileBreakpoint &&
      MediaQuery.sizeOf(context).width < tabletBreakpoint;

  static bool isDesktop(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= tabletBreakpoint;

  static bool showSidebar(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= tabletBreakpoint;
}

/// Adaptive layout builder for admin modules
class AdminResponsiveBuilder extends StatelessWidget {
  final Widget Function(BuildContext context, BoxConstraints constraints)
      mobile;
  final Widget Function(BuildContext context, BoxConstraints constraints)?
      tablet;
  final Widget Function(BuildContext context, BoxConstraints constraints)?
      desktop;

  const AdminResponsiveBuilder({
    super.key,
    required this.mobile,
    this.tablet,
    this.desktop,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= AdminResponsive.tabletBreakpoint &&
            desktop != null) {
          return desktop!(context, constraints);
        }
        if (constraints.maxWidth >= AdminResponsive.mobileBreakpoint &&
            tablet != null) {
          return tablet!(context, constraints);
        }
        return mobile(context, constraints);
      },
    );
  }
}

/// Responsive row or column: renders children side-by-side when wide,
/// and stacked vertically when narrow.
class AdminResponsiveRowColumn extends StatelessWidget {
  final List<Widget> children;
  final double breakpoint;
  final CrossAxisAlignment crossAxisAlignment;
  final MainAxisAlignment mainAxisAlignment;
  final double spacing;
  final bool? isColumn;

  const AdminResponsiveRowColumn({
    super.key,
    required this.children,
    this.breakpoint = AdminResponsive.mobileBreakpoint,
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
