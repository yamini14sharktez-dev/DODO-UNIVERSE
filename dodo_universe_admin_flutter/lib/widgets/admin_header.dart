import 'package:flutter/material.dart';
import '../core/models.dart';
import '../core/theme.dart';
import 'admin_badge.dart';

class AdminHeader extends StatelessWidget {
  final String title;
  final AdminUser? admin;
  final VoidCallback onLogout;
  final bool showMenuButton;
  final VoidCallback? onMenuPressed;
  final int unreadNotifications;
  final VoidCallback? onOpenNotifications;

  const AdminHeader({
    super.key,
    required this.title,
    this.admin,
    required this.onLogout,
    this.showMenuButton = false,
    this.onMenuPressed,
    this.unreadNotifications = 0,
    this.onOpenNotifications,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 640;

        return Container(
          height: 70,
          padding: EdgeInsets.symmetric(horizontal: isCompact ? 12 : 24),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(bottom: BorderSide(color: AdminTheme.border)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    if (showMenuButton) ...[
                      IconButton(
                        icon: const Icon(Icons.menu, color: AdminTheme.pine700),
                        onPressed: onMenuPressed,
                        tooltip: 'Toggle Navigation',
                      ),
                      const SizedBox(width: 4),
                    ],
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              fontSize: isCompact ? 15 : 18,
                              fontWeight: FontWeight.w800,
                              color: AdminTheme.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (!isCompact)
                            const Text(
                              'Live PostgreSQL records synchronized',
                              style: TextStyle(
                                fontSize: 11,
                                color: AdminTheme.textSecondary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (onOpenNotifications != null) ...[
                    Tooltip(
                      message: unreadNotifications > 0
                          ? '$unreadNotifications unread notifications'
                          : 'Notifications',
                      child: InkWell(
                        onTap: onOpenNotifications,
                        borderRadius: BorderRadius.circular(10),
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: AdminTheme.pine50,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: AdminTheme.border),
                              ),
                              child: const Icon(
                                Icons.notifications_none_rounded,
                                color: AdminTheme.pine700,
                                size: 18,
                              ),
                            ),
                            if (unreadNotifications > 0)
                              Positioned(
                                right: -4,
                                top: -4,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AdminTheme.error,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: Colors.white,
                                      width: 1.5,
                                    ),
                                  ),
                                  child: Text(
                                    unreadNotifications > 99
                                        ? '99+'
                                        : '$unreadNotifications',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 9,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(width: isCompact ? 6 : 12),
                  ],
                  if (admin != null) ...[
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: AdminTheme.pine50,
                        shape: BoxShape.circle,
                        border: Border.all(color: AdminTheme.border),
                      ),
                      child: const Icon(
                        Icons.admin_panel_settings,
                        color: AdminTheme.pine700,
                        size: 16,
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (!isCompact) ...[
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            admin!.fullName,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AdminTheme.textPrimary,
                            ),
                          ),
                          Text(
                            admin!.email,
                            style: const TextStyle(
                              fontSize: 10,
                              color: AdminTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 8),
                    ],
                    AdminBadge(status: admin!.role),
                    const SizedBox(width: 12),
                  ],
                  if (isCompact)
                    IconButton(
                      icon: const Icon(Icons.logout,
                          size: 18, color: AdminTheme.error),
                      onPressed: onLogout,
                      tooltip: 'Logout',
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: onLogout,
                      icon: const Icon(Icons.logout, size: 14),
                      label:
                          const Text('Logout', style: TextStyle(fontSize: 12)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AdminTheme.error,
                        side: const BorderSide(color: AdminTheme.border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
