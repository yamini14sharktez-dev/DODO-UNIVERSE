import 'package:flutter/material.dart';
import '../core/theme.dart';

class AdminBadge extends StatelessWidget {
  final String? label;
  final String status;
  final Color? color;
  final Color? backgroundColor;

  const AdminBadge({
    super.key,
    this.label,
    required this.status,
    this.color,
    this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    Color bg = AdminTheme.white;
    Color fg = AdminTheme.black;
    Color borderCol = AdminTheme.black;

    final s = status.toLowerCase();
    if ([
      'approved',
      'active',
      'completed',
      'successful',
      'published',
      'open',
      'success',
      'live',
      'paid',
    ].contains(s)) {
      bg = AdminTheme.successBg;
      fg = AdminTheme.success;
      borderCol = AdminTheme.successBorder;
    } else if ([
      'pending',
      'under_review',
      'info_requested',
      'under_investigation',
      'warning',
      'changes_requested',
      'waiting',
    ].contains(s)) {
      bg = AdminTheme.warningBg;
      fg = AdminTheme.warning;
      borderCol = AdminTheme.warningBorder;
    } else if ([
      'rejected',
      'cancelled',
      'disputed',
      'failed',
      'suspended',
      'hidden',
      'flagged',
      'error',
      'inactive',
    ].contains(s)) {
      bg = AdminTheme.errorBg;
      fg = AdminTheme.error;
      borderCol = AdminTheme.errorBorder;
    } else if ([
      'super_admin',
      'operations_admin',
      'finance_admin',
      'in_progress',
      'draft',
      'info',
    ].contains(s)) {
      bg = AdminTheme.infoBg;
      fg = AdminTheme.info;
      borderCol = AdminTheme.infoBorder;
    }

    final resolvedBg = backgroundColor ?? bg;
    final resolvedFg = color ?? fg;
    final resolvedBorder = color ?? borderCol;
    final displayText = label ?? status.toUpperCase();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: resolvedBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: resolvedBorder,
          width: 1.0,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: resolvedFg,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            displayText,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: resolvedFg,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}
