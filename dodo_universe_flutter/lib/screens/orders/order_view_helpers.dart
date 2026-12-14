import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

Map<String, dynamic> asJsonMap(dynamic raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) return Map<String, dynamic>.from(raw);
  if (raw is String && raw.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
  }
  return const {};
}

/// High-level lifecycle phase derived strictly from actual backend order and
/// service-booking statuses (used to gate list & detail actions consistently).
enum OrderActionPhase {
  pendingConfirmation,
  confirmed,
  inProgress,
  completed,
  cancelledOrRejected,
}

OrderActionPhase classifyOrderActionPhase(
  String rawOrderStatus, {
  String rawBookingStatus = '',
  bool isBooking = false,
}) {
  final o = rawOrderStatus.trim().toLowerCase();
  final b = rawBookingStatus.trim().toLowerCase();

  // Order-level terminal/rejection always takes precedence (e.g., declined booking
  // sets order.status='rejected' and booking_status='cancelled').
  if (o == 'cancelled' ||
      o == 'rejected' ||
      o == 'declined' ||
      o == 'no_show' ||
      b == 'cancelled' ||
      b == 'no_show') {
    return OrderActionPhase.cancelledOrRejected;
  }

  if (o == 'completed' || o == 'delivered' || (isBooking && b == 'completed')) {
    return OrderActionPhase.completed;
  }

  const inProgressStatuses = {
    'processing',
    'in_progress',
    'ready_for_delivery',
    'dispatched',
    'in_transit',
    'out_for_delivery',
    'in_service',
  };
  if (inProgressStatuses.contains(o) || (isBooking && b == 'in_service')) {
    return OrderActionPhase.inProgress;
  }

  if (o == 'confirmed' ||
      o == 'accepted' ||
      (isBooking && (b == 'confirmed' || b == 'rescheduled'))) {
    return OrderActionPhase.confirmed;
  }

  return OrderActionPhase.pendingConfirmation;
}

bool canCustomerCancelOrder(OrderActionPhase phase) {
  return phase == OrderActionPhase.pendingConfirmation ||
      phase == OrderActionPhase.confirmed;
}

bool canCustomerTrackOrder(OrderActionPhase phase) {
  return phase == OrderActionPhase.confirmed ||
      phase == OrderActionPhase.inProgress;
}

class OrderPaymentView {
  final String methodCode;
  final String methodLabel;
  final bool hasMethod;
  final String statusCode;
  final String statusLabel;
  final bool isVerifiedPaid;
  final double paidAmount;

  const OrderPaymentView({
    required this.methodCode,
    required this.methodLabel,
    required this.hasMethod,
    required this.statusCode,
    required this.statusLabel,
    required this.isVerifiedPaid,
    required this.paidAmount,
  });

  Color get badgeBackground {
    if (isVerifiedPaid) {
      return AppTheme.successBg;
    }
    if (statusCode == 'refunded') {
      return AppTheme.infoBg;
    }
    if (statusCode == 'failed') {
      return AppTheme.errorBg;
    }
    return AppTheme.surfaceMuted;
  }

  Color get badgeForeground {
    if (isVerifiedPaid) {
      return AppTheme.successGreen;
    }
    if (statusCode == 'refunded') {
      return AppTheme.infoBlue;
    }
    if (statusCode == 'failed') {
      return AppTheme.errorRed;
    }
    return AppTheme.textSecondary;
  }
}

class OrderItemView {
  final String listingId;
  final String title;
  final String? imageUrl;
  final List<String> images;
  final double quantity;
  final String pricingUnit;
  final double? unitPrice;
  final double? regularPrice;
  final double? discountValue;
  final String discountType;
  final double? baseSubtotal;
  final Map<String, double> componentCosts;
  final Map<String, double> surcharges;
  final double? taxAmount;
  final double? platformFee;
  final double? grandTotal;

  const OrderItemView({
    required this.listingId,
    required this.title,
    this.imageUrl,
    this.images = const [],
    required this.quantity,
    required this.pricingUnit,
    this.unitPrice,
    this.regularPrice,
    this.discountValue,
    this.discountType = '',
    this.baseSubtotal,
    this.componentCosts = const {},
    this.surcharges = const {},
    this.taxAmount,
    this.platformFee,
    this.grandTotal,
  });

  String get formattedQuantity {
    final qText = quantity == quantity.roundToDouble()
        ? quantity.toInt().toString()
        : quantity.toStringAsFixed(2);
    if (pricingUnit.trim().isEmpty) return qText;
    final unit = pricingUnit.trim();
    return '$qText $unit';
  }
}

class OrderBreakdownView {
  final double authoritativeTotal;
  final bool hasBaseSubtotal;
  final double baseSubtotal;
  final double componentOrDeliveryCharges;
  final double surcharges;
  final double platformFee;
  final double taxes;
  final double discountSavings;
  final bool isDirectOrderBreakdown;

  const OrderBreakdownView({
    required this.authoritativeTotal,
    required this.hasBaseSubtotal,
    required this.baseSubtotal,
    required this.componentOrDeliveryCharges,
    required this.surcharges,
    required this.platformFee,
    required this.taxes,
    required this.discountSavings,
    required this.isDirectOrderBreakdown,
  });
}

String extractVendorBusinessName(Map<String, dynamic> order) {
  final biz = order['vendor_business_name']?.toString().trim() ?? '';
  if (biz.isNotEmpty) return biz;
  final name = order['vendor_name']?.toString().trim() ?? '';
  if (name.isNotEmpty) return name;
  return 'Vendor';
}

String formatPaymentMethodLabel(String rawMethod) {
  final normalized = rawMethod.trim().toUpperCase();
  switch (normalized) {
    case 'UPI':
      return 'UPI';
    case 'CARD':
      return 'Card';
    case 'NET_BANKING':
      return 'Net Banking';
    case 'ESCROW_WALLET':
    case 'WALLET':
      return 'Escrow Wallet';
    default:
      return rawMethod.trim();
  }
}

OrderPaymentView extractOrderPaymentInfo(Map<String, dynamic> order) {
  final snapshot = asJsonMap(order['configuration_snapshot']);
  final details = asJsonMap(order['order_details']);

  String rawMethod = order['payment_method']?.toString().trim() ?? '';
  if (rawMethod.isEmpty) {
    rawMethod = snapshot['payment_method']?.toString().trim() ?? '';
  }
  if (rawMethod.isEmpty) {
    rawMethod = details['payment_method']?.toString().trim() ?? '';
  }

  final hasMethod = rawMethod.isNotEmpty;
  final methodLabel = hasMethod
      ? formatPaymentMethodLabel(rawMethod)
      : 'Payment method not recorded';

  final verified = order['payment_verified'] == true;
  final rawStatus = order['payment_status']?.toString().trim().toLowerCase() ??
      'not_recorded';
  final paidAmount = (order['paid_amount'] as num?)?.toDouble() ?? 0.0;

  String statusCode = rawStatus.isEmpty ? 'not_recorded' : rawStatus;
  String statusLabel;
  bool isVerifiedPaid = false;

  if (verified && statusCode == 'paid') {
    statusLabel = 'Paid';
    isVerifiedPaid = true;
  } else if (verified && statusCode == 'refunded') {
    statusLabel = 'Refunded';
  } else if (statusCode == 'pending') {
    statusLabel = 'Payment Pending';
  } else if (statusCode == 'failed') {
    statusLabel = 'Payment Failed';
  } else {
    statusCode = 'not_recorded';
    statusLabel = 'Payment Not Recorded';
  }

  return OrderPaymentView(
    methodCode: rawMethod,
    methodLabel: methodLabel,
    hasMethod: hasMethod,
    statusCode: statusCode,
    statusLabel: statusLabel,
    isVerifiedPaid: isVerifiedPaid,
    paidAmount: isVerifiedPaid ? paidAmount : 0.0,
  );
}

List<String> _parseStringList(dynamic raw) {
  if (raw is! List) return const [];
  return raw
      .map((e) => e?.toString().trim() ?? '')
      .where((e) => e.isNotEmpty)
      .toList();
}

Map<String, double> _parseDoubleMap(dynamic raw) {
  if (raw is! Map) return const {};
  final out = <String, double>{};
  raw.forEach((k, v) {
    if (v is num) {
      out[k.toString()] = v.toDouble();
    }
  });
  return out;
}

List<OrderItemView> extractOrderItems(Map<String, dynamic> order) {
  final snapshot = asJsonMap(order['configuration_snapshot']);
  final details = asJsonMap(order['order_details']);
  final fallbackImages = _parseStringList(order['listing_images']);
  final fallbackPrimaryImg =
      (order['listing_image']?.toString().trim().isNotEmpty ?? false)
          ? order['listing_image'].toString().trim()
          : (fallbackImages.isNotEmpty ? fallbackImages.first : null);

  final rawSnapItems = snapshot['items'];
  if (rawSnapItems is List && rawSnapItems.isNotEmpty) {
    final parsed = <OrderItemView>[];
    for (int i = 0; i < rawSnapItems.length; i++) {
      final rawIt = asJsonMap(rawSnapItems[i]);
      if (rawIt.isEmpty) continue;
      final qty = (rawIt['quantity'] as num?)?.toDouble() ?? 1.0;
      final base = (rawIt['base_material_price'] as num?)?.toDouble();
      double? unitPrice = (rawIt['unit_price'] as num?)?.toDouble();
      if ((unitPrice == null || unitPrice == 0) && base != null && qty > 0) {
        unitPrice = base / qty;
      }
      final imgs = _parseStringList(rawIt['listing_images']);
      final img =
          (rawIt['listing_image']?.toString().trim().isNotEmpty ?? false)
              ? rawIt['listing_image'].toString().trim()
              : (imgs.isNotEmpty
                  ? imgs.first
                  : (i == 0 ? fallbackPrimaryImg : null));

      parsed.add(
        OrderItemView(
          listingId: rawIt['listing_id']?.toString() ?? '',
          title: rawIt['listing_title']?.toString().trim().isNotEmpty == true
              ? rawIt['listing_title'].toString().trim()
              : (i == 0
                  ? (order['listing_title']?.toString() ?? 'Order Item')
                  : 'Additional Item'),
          imageUrl: img,
          images: imgs.isNotEmpty ? imgs : (i == 0 ? fallbackImages : const []),
          quantity: qty,
          pricingUnit: rawIt['pricing_unit']?.toString().trim() ??
              (i == 0
                  ? (details['pricing_unit']?.toString().trim() ?? '')
                  : ''),
          unitPrice: unitPrice,
          baseSubtotal: base,
          componentCosts: _parseDoubleMap(rawIt['component_costs']),
          surcharges: _parseDoubleMap(rawIt['surcharges']),
          taxAmount: (rawIt['tax_amount'] as num?)?.toDouble(),
          platformFee: (rawIt['platform_fee'] as num?)?.toDouble(),
          grandTotal: (rawIt['grand_total'] as num?)?.toDouble() ??
              (rawIt['total_amount'] as num?)?.toDouble(),
        ),
      );
    }
    if (parsed.isNotEmpty) return parsed;
  }

  final qty = (details['quantity'] as num?)?.toDouble() ??
      (order['quantity'] as num?)?.toDouble() ??
      1.0;
  final unit = details['pricing_unit']?.toString().trim() ??
      order['pricing_unit']?.toString().trim() ??
      '';
  final unitPrice = (details['final_price'] as num?)?.toDouble() ??
      (details['unit_price'] as num?)?.toDouble();
  final regPrice = (details['regular_price'] as num?)?.toDouble();
  final discVal = (details['discount_value'] as num?)?.toDouble();
  final discType = details['discount_type']?.toString() ?? '';
  final sub = (details['subtotal'] as num?)?.toDouble() ??
      (unitPrice != null ? unitPrice * qty : null);

  return [
    OrderItemView(
      listingId: order['listing_id']?.toString() ?? '',
      title: order['listing_title']?.toString().trim().isNotEmpty == true
          ? order['listing_title'].toString().trim()
          : 'Order Item',
      imageUrl: fallbackPrimaryImg,
      images: fallbackImages,
      quantity: qty,
      pricingUnit: unit,
      unitPrice: unitPrice,
      regularPrice: regPrice,
      discountValue: discVal,
      discountType: discType,
      baseSubtotal: sub,
    ),
  ];
}

OrderBreakdownView extractReliableBreakdown(
  Map<String, dynamic> order,
  List<OrderItemView> items,
) {
  final authoritativeTotal = (order['total_amount'] as num?)?.toDouble() ?? 0.0;
  final snapshot = asJsonMap(order['configuration_snapshot']);
  final details = asJsonMap(order['order_details']);
  final isCartSnapshot =
      snapshot['items'] is List && (snapshot['items'] as List).isNotEmpty;

  if (isCartSnapshot) {
    double baseSum = 0;
    bool hasBase = false;
    double compSum = 0;
    double surchargeSum = 0;
    double feeSum = 0;
    double taxSum = 0;

    for (final it in items) {
      if (it.baseSubtotal != null) {
        baseSum += it.baseSubtotal!;
        hasBase = true;
      }
      for (final c in it.componentCosts.values) {
        compSum += c;
      }
      for (final s in it.surcharges.values) {
        surchargeSum += s;
      }
      if (it.platformFee != null) feeSum += it.platformFee!;
      if (it.taxAmount != null) taxSum += it.taxAmount!;
    }

    return OrderBreakdownView(
      authoritativeTotal: authoritativeTotal,
      hasBaseSubtotal: hasBase,
      baseSubtotal: baseSum,
      componentOrDeliveryCharges: compSum,
      surcharges: surchargeSum,
      platformFee: feeSum,
      taxes: taxSum,
      discountSavings: 0.0,
      isDirectOrderBreakdown: false,
    );
  }

  // Direct single product order or service booking from order_details
  final sub = (details['subtotal'] as num?)?.toDouble();
  final hasTransport = details['has_transportation'] == true;
  final transportFee = hasTransport
      ? ((details['transportation_fee'] as num?)?.toDouble() ?? 0.0)
      : 0.0;
  final regPrice = (details['regular_price'] as num?)?.toDouble() ?? 0.0;
  final unitPrice = (details['final_price'] as num?)?.toDouble() ??
      (details['unit_price'] as num?)?.toDouble() ??
      0.0;
  final qty = (details['quantity'] as num?)?.toDouble() ?? 1.0;
  double savings = 0.0;
  if (regPrice > unitPrice && regPrice > 0 && unitPrice > 0) {
    savings = (regPrice - unitPrice) * qty;
  }

  return OrderBreakdownView(
    authoritativeTotal: authoritativeTotal,
    hasBaseSubtotal: sub != null,
    baseSubtotal: sub ?? 0.0,
    componentOrDeliveryCharges: transportFee,
    surcharges: 0.0,
    platformFee: 0.0,
    taxes: 0.0,
    discountSavings: savings,
    isDirectOrderBreakdown: true,
  );
}

String _formatAddressRaw(dynamic raw) {
  if (raw == null) return '';
  if (raw is String) return raw.trim();
  final m = asJsonMap(raw);
  if (m.isEmpty) return '';
  final full = m['full_address']?.toString().trim() ?? '';
  if (full.isNotEmpty) return full;

  final parts = <String>[];
  for (final k in [
    'address_line1',
    'street_area',
    'street',
    'city',
    'state',
    'postal_code'
  ]) {
    final v = m[k]?.toString().trim() ?? '';
    if (v.isNotEmpty) parts.add(v);
  }
  return parts.join(', ');
}

String extractOrderOrBookingAddress(
  Map<String, dynamic> order,
  Map<String, dynamic>? booking,
) {
  final isBooking =
      booking != null || order['order_type']?.toString() == 'service_booking';
  final snapshot = asJsonMap(order['configuration_snapshot']);
  final details = asJsonMap(order['order_details']);

  if (isBooking) {
    final fromBooking = _formatAddressRaw(booking?['service_address']);
    if (fromBooking.isNotEmpty) return fromBooking;
    final fromDetailsService = _formatAddressRaw(details['service_address']);
    if (fromDetailsService.isNotEmpty) return fromDetailsService;
  }

  final fromSnap = _formatAddressRaw(snapshot['delivery_address']);
  if (fromSnap.isNotEmpty) return fromSnap;

  final fromDetails = _formatAddressRaw(details['delivery_address']);
  if (fromDetails.isNotEmpty) return fromDetails;

  return 'Address not provided';
}

String formatOrderDateShort(String? iso) {
  if (iso == null || iso.trim().isEmpty) return '';
  final parsed = DateTime.tryParse(iso.trim());
  if (parsed != null) {
    final local = parsed.toLocal();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final m = months[(local.month - 1).clamp(0, 11)];
    return '${local.day.toString().padLeft(2, '0')} $m ${local.year}';
  }
  return iso.replaceAll('T', ' ').split('.').first;
}

String formatTimeHHMM(String? iso) {
  if (iso == null || iso.trim().isEmpty) return '';
  final parsed = DateTime.tryParse(iso.trim());
  if (parsed != null) {
    final local = parsed.toLocal();
    return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }
  if (iso.length >= 16) return iso.substring(11, 16);
  return '';
}

String formatBookingScheduleText(Map<String, dynamic> order) {
  final booking = asJsonMap(order['booking']);
  final details = asJsonMap(order['order_details']);
  final date = (booking['service_date']?.toString().trim().isNotEmpty ?? false)
      ? booking['service_date'].toString().trim()
      : (details['service_date']?.toString().trim() ?? '');
  final start = formatTimeHHMM(
    booking['start_at']?.toString() ?? details['start_at']?.toString(),
  );
  final end = formatTimeHHMM(
    booking['end_at']?.toString() ?? details['end_at']?.toString(),
  );
  final dur = (booking['duration_minutes'] as num?)?.toInt() ??
      (details['duration_minutes'] as num?)?.toInt();

  final parts = <String>[];
  if (date.isNotEmpty) parts.add(formatOrderDateShort(date));
  if (start.isNotEmpty && end.isNotEmpty) parts.add('$start - $end');
  if (dur != null && dur > 0) parts.add('${dur}m');
  return parts.isEmpty ? 'Schedule details unavailable' : parts.join(' • ');
}

String formatOrderStatusLabel(String status) {
  switch (status.toLowerCase().trim()) {
    case 'pending':
      return 'Pending Confirmation';
    case 'requested':
      return 'Requested';
    case 'confirmed':
      return 'Confirmed';
    case 'rescheduled':
      return 'Rescheduled';
    case 'processing':
      return 'Processing';
    case 'in_service':
      return 'In Service';
    case 'ready_for_delivery':
      return 'Ready for Delivery';
    case 'out_for_delivery':
    case 'shipped':
      return 'Out for Delivery';
    case 'completed':
      return 'Completed';
    case 'cancelled':
      return 'Cancelled';
    case 'rejected':
      return 'Declined by Vendor';
    case 'no_show':
      return 'No Show';
    default:
      return status.replaceAll('_', ' ').toUpperCase();
  }
}

({Color bg, Color fg, IconData icon}) orderStatusVisuals(String status) {
  switch (status.toLowerCase().trim()) {
    case 'confirmed':
    case 'accepted':
    case 'completed':
    case 'delivered':
      return (
        bg: AppTheme.successBg,
        fg: AppTheme.successGreen,
        icon: status.toLowerCase().trim() == 'completed' ||
                status.toLowerCase().trim() == 'delivered'
            ? Icons.verified_outlined
            : Icons.check_circle_outline_rounded,
      );
    case 'processing':
    case 'in_service':
    case 'in_progress':
    case 'ready_for_delivery':
    case 'out_for_delivery':
    case 'shipped':
    case 'dispatched':
      return (
        bg: AppTheme.infoBg,
        fg: AppTheme.infoBlue,
        icon: status.toLowerCase().trim() == 'out_for_delivery' ||
                status.toLowerCase().trim() == 'shipped' ||
                status.toLowerCase().trim() == 'dispatched'
            ? Icons.local_shipping_outlined
            : Icons.sync_rounded,
      );
    case 'cancelled':
    case 'rejected':
    case 'declined':
    case 'no_show':
      return (
        bg: AppTheme.errorBg,
        fg: AppTheme.errorRed,
        icon: Icons.cancel_outlined,
      );
    case 'rescheduled':
      return (
        bg: AppTheme.warningBg,
        fg: AppTheme.warningAmber,
        icon: Icons.event_repeat_outlined,
      );
    default:
      return (
        bg: AppTheme.warningBg,
        fg: AppTheme.warningAmber,
        icon: Icons.hourglass_top_rounded,
      );
  }
}
