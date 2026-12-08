import 'dart:convert';
import 'package:flutter/material.dart';
import '../api/api_client.dart';
import '../auth/go_auth_service.dart';
import '../theme/app_theme.dart';
import '../../screens/orders/order_details_screen.dart';
import '../../screens/provider/vendor_orders_screen.dart';

/// Shared helper to resolve an order/booking ID from a notification payload
/// and navigate directly to the corresponding Customer or Vendor order screen.
class NotificationNavigationHelper {
  static const Set<String> _vendorTypes = {
    'incoming_order',
    'booking_requested',
    'trip_assigned',
    'vendor_dispatch',
    'incident_fee_approved',
    'incident_fee_declined',
  };

  /// Parses `metadata` (Map or JSON String) and extracts `order_id` if present.
  static Map<String, dynamic> parseMetadata(dynamic rawMeta) {
    if (rawMeta is Map<String, dynamic>) return rawMeta;
    if (rawMeta is Map) return Map<String, dynamic>.from(rawMeta);
    if (rawMeta is String && rawMeta.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawMeta);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return const {};
  }

  /// Returns the target `order_id` (or `null` if the notification is not order-linked).
  static String? extractOrderId(Map<String, dynamic> notification) {
    final meta = parseMetadata(notification['metadata']);
    final candidates = [
      meta['order_id'],
      meta['orderId'],
      notification['order_id'],
      notification['orderId'],
    ];
    for (final c in candidates) {
      final val = c?.toString().trim() ?? '';
      if (val.isNotEmpty && val != 'null') return val;
    }
    return null;
  }

  /// Returns whether this notification belongs to the vendor view.
  static bool isVendorNotification(Map<String, dynamic> notification) {
    final meta = parseMetadata(notification['metadata']);
    final role = meta['recipient_role']?.toString().toLowerCase().trim() ?? '';
    if (role == 'vendor') return true;
    if (role == 'customer') return false;

    final category =
        notification['category']?.toString().toLowerCase().trim() ?? '';
    if (category == 'vendor') return true;

    final type =
        notification['notification_type']?.toString().toLowerCase().trim() ??
            '';
    return _vendorTypes.contains(type);
  }

  /// Opens the exact Customer `OrderDetailScreen` or Vendor `VendorOrdersScreen`
  /// for [notification], showing a clear SnackBar if the order is missing or inaccessible.
  static Future<void> openNotificationTarget(
    BuildContext context,
    Map<String, dynamic> notification, {
    ApiClient? apiClient,
    bool forceVendor = false,
    Future<Map<String, dynamic>?> Function(String orderId)? fetchOrder,
    Widget Function(String orderId)? vendorOrdersBuilder,
    Widget Function(Map<String, dynamic> order)? customerOrderBuilder,
  }) async {
    final orderId = extractOrderId(notification);
    if (orderId == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content:
                Text('This notification is not linked to a specific order.'),
          ),
        );
      }
      return;
    }

    if (forceVendor || isVendorNotification(notification)) {
      if (!context.mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              vendorOrdersBuilder?.call(orderId) ??
              VendorOrdersScreen(initialOrderId: orderId),
        ),
      );
      return;
    }

    try {
      Map<String, dynamic>? orderMap;
      if (fetchOrder != null) {
        orderMap = await fetchOrder(orderId);
      } else {
        final client = apiClient ?? GoAuthService.instance.apiClient;
        final res = await client.getOrderDetails(orderId);
        if (res is Map) {
          if (res['order'] is Map) {
            orderMap = Map<String, dynamic>.from(res['order'] as Map);
          } else if (res['id'] != null) {
            orderMap = Map<String, dynamic>.from(res);
          }
        }
      }

      if (!context.mounted) return;
      if (orderMap == null || orderMap.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Unable to open order: it may have been removed or belongs to another account.',
            ),
            backgroundColor: AppTheme.errorRed,
          ),
        );
        return;
      }

      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              customerOrderBuilder?.call(orderMap!) ??
              OrderDetailScreen(initialOrder: orderMap!),
        ),
      );
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Unable to open order: it may have been removed or belongs to another account.',
          ),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    }
  }
}
