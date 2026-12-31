class AdminUser {
  final String id;
  final String email;
  final String phone;
  final String fullName;
  final String role;
  final bool isActive;
  final String? lastLoginAt;
  final String createdAt;

  AdminUser({
    required this.id,
    required this.email,
    required this.phone,
    required this.fullName,
    required this.role,
    required this.isActive,
    this.lastLoginAt,
    required this.createdAt,
  });

  factory AdminUser.fromJson(Map<String, dynamic> json) {
    return AdminUser(
      id: json['id'] ?? '',
      email: json['email'] ?? '',
      phone: json['phone'] ?? '',
      fullName: json['full_name'] ?? '',
      role: json['role'] ?? 'operations_admin',
      isActive: json['is_active'] ?? true,
      lastLoginAt: json['last_login_at'],
      createdAt: json['created_at'] ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'email': email,
        'phone': phone,
        'full_name': fullName,
        'role': role,
        'is_active': isActive,
        'last_login_at': lastLoginAt,
        'created_at': createdAt,
      };
}

class DashboardMetrics {
  final int totalPeople;
  final int activeVendors;
  final int pendingVendorApplications;
  final int pendingCategorySuggestions;
  final int pendingListingUpdates;
  final int totalServices;
  final int totalCategories;
  final int totalListings;
  final int totalOrders;
  final int pendingOrders;
  final int completedOrders;
  final int cancelledOrders;
  final int pendingQuoteRequests;
  final int unreadNotifications;
  final double totalPaymentVolume;
  final List<AuditLogItem> recentActivity;

  DashboardMetrics({
    required this.totalPeople,
    required this.activeVendors,
    required this.pendingVendorApplications,
    this.pendingCategorySuggestions = 0,
    this.pendingListingUpdates = 0,
    required this.totalServices,
    required this.totalCategories,
    required this.totalListings,
    required this.totalOrders,
    required this.pendingOrders,
    required this.completedOrders,
    required this.cancelledOrders,
    required this.pendingQuoteRequests,
    this.unreadNotifications = 0,
    required this.totalPaymentVolume,
    required this.recentActivity,
  });

  factory DashboardMetrics.fromJson(Map<String, dynamic> json) {
    return DashboardMetrics(
      totalPeople: json['total_people'] ?? 0,
      activeVendors: json['active_vendors'] ?? 0,
      pendingVendorApplications: json['pending_vendor_applications'] ?? 0,
      pendingCategorySuggestions: json['pending_category_suggestions'] ?? 0,
      pendingListingUpdates: json['pending_listing_updates'] ?? 0,
      totalServices: json['total_services'] ?? 0,
      totalCategories: json['total_categories'] ?? 0,
      totalListings: json['total_listings'] ?? 0,
      totalOrders: json['total_orders'] ?? 0,
      pendingOrders: json['pending_orders'] ?? 0,
      completedOrders: json['completed_orders'] ?? 0,
      cancelledOrders: json['cancelled_orders'] ?? 0,
      pendingQuoteRequests: json['pending_quote_requests'] ?? 0,
      unreadNotifications: json['unread_notifications'] ?? 0,
      totalPaymentVolume:
          (json['total_payment_volume'] as num?)?.toDouble() ?? 0.0,
      recentActivity: (json['recent_activity'] as List<dynamic>?)
              ?.map((e) => AuditLogItem.fromJson(e))
              .toList() ??
          [],
    );
  }
}

class Person {
  final String id;
  final String phone;
  final String? email;
  final String fullName;
  final String role;
  final bool isRegistrationComplete;
  final String createdAt;

  Person({
    required this.id,
    required this.phone,
    this.email,
    required this.fullName,
    required this.role,
    required this.isRegistrationComplete,
    required this.createdAt,
  });

  factory Person.fromJson(Map<String, dynamic> json) {
    return Person(
      id: json['id'] ?? '',
      phone: json['phone'] ?? '',
      email: json['email'],
      fullName: json['full_name'] ?? '',
      role: json['role'] ?? 'user',
      isRegistrationComplete: json['is_registration_complete'] ?? false,
      createdAt: json['created_at'] ?? '',
    );
  }
}

class VendorApplicationItem {
  final String id;
  final String userId;
  final String userFullName;
  final String userPhone;
  final String? userEmail;
  final String? categoryId;
  final String categoryName;
  final String businessName;
  final String? businessType;
  final String status;
  final Map<String, dynamic> submittedData;
  final List<dynamic> documents;
  final String? rejectionReason;
  final String? infoRequestNotes;
  final String createdAt;

  VendorApplicationItem({
    required this.id,
    required this.userId,
    required this.userFullName,
    required this.userPhone,
    this.userEmail,
    this.categoryId,
    this.categoryName = '',
    required this.businessName,
    this.businessType,
    required this.status,
    required this.submittedData,
    required this.documents,
    this.rejectionReason,
    this.infoRequestNotes,
    required this.createdAt,
  });

  factory VendorApplicationItem.fromJson(Map<String, dynamic> json) {
    return VendorApplicationItem(
      id: json['id'] ?? '',
      userId: json['user_id'] ?? '',
      userFullName: json['user_full_name'] ?? '',
      userPhone: json['user_phone'] ?? '',
      userEmail: json['user_email'],
      categoryId: json['category_id']?.toString(),
      categoryName: json['category_name']?.toString() ?? '',
      businessName: json['business_name'] ?? '',
      businessType: json['business_type'],
      status: json['status'] ?? 'pending',
      submittedData: json['submitted_data'] is Map<String, dynamic>
          ? json['submitted_data']
          : {},
      documents: json['documents'] is List ? json['documents'] : [],
      rejectionReason: json['rejection_reason'],
      infoRequestNotes: json['info_request_notes'],
      createdAt: json['created_at'] ?? '',
    );
  }
}

class ServiceCategoryItem {
  final String id;
  final String? parentId;
  final String name;
  final String slug;
  final String? description;
  final String? iconUrl;
  final bool isActive;
  final int sortOrder;
  final String categoryType;
  final List<String> permittedListingTypes;
  final bool allowListings;
  final Map<String, dynamic>? bookingRules;
  final DateTime? archivedAt;
  final List<ServiceCategoryItem> children;

  bool get isArchived => archivedAt != null;

  String? get effectiveImageUrl {
    final icon = iconUrl?.trim() ?? '';
    if (icon.isNotEmpty) return icon;
    final br = bookingRules?['image_url']?.toString().trim() ?? '';
    return br.isNotEmpty ? br : null;
  }

  ServiceCategoryItem({
    required this.id,
    this.parentId,
    required this.name,
    required this.slug,
    this.description,
    this.iconUrl,
    required this.isActive,
    required this.sortOrder,
    required this.categoryType,
    this.permittedListingTypes = const [],
    required this.allowListings,
    this.bookingRules,
    this.archivedAt,
    this.children = const [],
  });

  factory ServiceCategoryItem.fromJson(Map<String, dynamic> json) {
    return ServiceCategoryItem(
      id: json['id'] ?? '',
      parentId: json['parent_id'],
      name: json['name'] ?? '',
      slug: json['slug'] ?? '',
      description: json['description'],
      iconUrl: json['icon_url']?.toString(),
      isActive: json['is_active'] ?? true,
      sortOrder: json['sort_order'] ?? 0,
      categoryType: json['category_type'] ?? 'container',
      permittedListingTypes: (json['permitted_listing_types'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      allowListings: json['allow_listings'] ?? false,
      bookingRules: json['booking_rules'] is Map<String, dynamic>
          ? json['booking_rules']
          : null,
      archivedAt: json['archived_at'] != null
          ? DateTime.tryParse(json['archived_at'].toString())
          : null,
      children: (json['children'] as List<dynamic>?)
              ?.map((e) => ServiceCategoryItem.fromJson(e))
              .toList() ??
          [],
    );
  }
}

class CategoryDeleteImpact {
  final String categoryId;
  final String categoryName;
  final int subcategoriesCount;
  final int predefinedServicesCount;
  final int componentMappingsCount;
  final int formDefinitionsCount;
  final int pricingCommissionCount;
  final int vendorListingsCount;
  final int vendorApplicationsCount;
  final int suggestionsCount;
  final int quotationRequestsCount;
  final int disputeTicketsCount;
  final int ordersCount;
  final int bookingsCount;
  final int paymentRecordsCount;
  final bool hasBusinessRecords;
  final String deletionMode;

  const CategoryDeleteImpact({
    required this.categoryId,
    required this.categoryName,
    required this.subcategoriesCount,
    required this.predefinedServicesCount,
    required this.componentMappingsCount,
    required this.formDefinitionsCount,
    required this.pricingCommissionCount,
    required this.vendorListingsCount,
    required this.vendorApplicationsCount,
    required this.suggestionsCount,
    required this.quotationRequestsCount,
    required this.disputeTicketsCount,
    required this.ordersCount,
    required this.bookingsCount,
    required this.paymentRecordsCount,
    required this.hasBusinessRecords,
    required this.deletionMode,
  });

  factory CategoryDeleteImpact.fromJson(Map<String, dynamic> json) {
    return CategoryDeleteImpact(
      categoryId: json['category_id']?.toString() ?? '',
      categoryName: json['category_name']?.toString() ?? '',
      subcategoriesCount: (json['subcategories_count'] as num?)?.toInt() ?? 0,
      predefinedServicesCount:
          (json['predefined_services_count'] as num?)?.toInt() ?? 0,
      componentMappingsCount:
          (json['component_mappings_count'] as num?)?.toInt() ?? 0,
      formDefinitionsCount:
          (json['form_definitions_count'] as num?)?.toInt() ?? 0,
      pricingCommissionCount:
          (json['pricing_commission_count'] as num?)?.toInt() ?? 0,
      vendorListingsCount:
          (json['vendor_listings_count'] as num?)?.toInt() ?? 0,
      vendorApplicationsCount:
          (json['vendor_applications_count'] as num?)?.toInt() ?? 0,
      suggestionsCount: (json['suggestions_count'] as num?)?.toInt() ?? 0,
      quotationRequestsCount:
          (json['quotation_requests_count'] as num?)?.toInt() ?? 0,
      disputeTicketsCount:
          (json['dispute_tickets_count'] as num?)?.toInt() ?? 0,
      ordersCount: (json['orders_count'] as num?)?.toInt() ?? 0,
      bookingsCount: (json['bookings_count'] as num?)?.toInt() ?? 0,
      paymentRecordsCount:
          (json['payment_records_count'] as num?)?.toInt() ?? 0,
      hasBusinessRecords: json['has_business_records'] == true,
      deletionMode: json['deletion_mode']?.toString() ?? 'soft_delete',
    );
  }
}

class FormFieldItem {
  final String id;
  final String type;
  final String label;
  final String? placeholder;
  final bool required;
  final List<String>? options;
  final String? dependsOnFieldId;
  final String? dependsOnValue;
  final bool allowMultiple;
  final String? addButtonLabel;
  final String? countFieldId;
  final List<FormFieldItem>? subFields;

  FormFieldItem({
    required this.id,
    required this.type,
    required this.label,
    this.placeholder,
    this.required = false,
    this.options,
    this.dependsOnFieldId,
    this.dependsOnValue,
    this.allowMultiple = false,
    this.addButtonLabel,
    this.countFieldId,
    this.subFields,
  });

  FormFieldItem copyWith({
    String? id,
    String? type,
    String? label,
    String? placeholder,
    bool? required,
    List<String>? options,
    String? dependsOnFieldId,
    bool clearDependsOn = false,
    String? dependsOnValue,
    bool? allowMultiple,
    String? addButtonLabel,
    String? countFieldId,
    bool clearCountField = false,
    List<FormFieldItem>? subFields,
  }) {
    return FormFieldItem(
      id: id ?? this.id,
      type: type ?? this.type,
      label: label ?? this.label,
      placeholder: placeholder ?? this.placeholder,
      required: required ?? this.required,
      options: options ?? this.options,
      dependsOnFieldId:
          clearDependsOn ? null : (dependsOnFieldId ?? this.dependsOnFieldId),
      dependsOnValue:
          clearDependsOn ? null : (dependsOnValue ?? this.dependsOnValue),
      allowMultiple: allowMultiple ?? this.allowMultiple,
      addButtonLabel: addButtonLabel ?? this.addButtonLabel,
      countFieldId:
          clearCountField ? null : (countFieldId ?? this.countFieldId),
      subFields: subFields ?? this.subFields,
    );
  }

  factory FormFieldItem.fromJson(Map<String, dynamic> json) {
    final rawSubs = json['sub_fields'] as List<dynamic>?;
    return FormFieldItem(
      id: json['id'] ?? '',
      type: json['type'] ?? 'text',
      label: json['label'] ?? '',
      placeholder: json['placeholder'],
      required: json['required'] ?? false,
      options: (json['options'] as List<dynamic>?)
          ?.map((e) => e.toString())
          .toList(),
      dependsOnFieldId: json['depends_on_field_id']?.toString(),
      dependsOnValue: json['depends_on_value']?.toString(),
      allowMultiple: json['allow_multiple'] == true,
      addButtonLabel: json['add_button_label']?.toString(),
      countFieldId: json['count_field_id']?.toString(),
      subFields: rawSubs
          ?.whereType<Map>()
          .map((e) => FormFieldItem.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'label': label,
        'placeholder': placeholder,
        'required': required,
        if (options != null) 'options': options,
        if (dependsOnFieldId != null) 'depends_on_field_id': dependsOnFieldId,
        if (dependsOnValue != null) 'depends_on_value': dependsOnValue,
        if (allowMultiple) 'allow_multiple': true,
        if (addButtonLabel != null && addButtonLabel!.isNotEmpty)
          'add_button_label': addButtonLabel,
        if (countFieldId != null && countFieldId!.isNotEmpty)
          'count_field_id': countFieldId,
        if (subFields != null && subFields!.isNotEmpty)
          'sub_fields': subFields!.map((s) => s.toJson()).toList(),
      };
}

class FormDefinitionListItem {
  final String id;
  final String? categoryId;
  final String? categoryName;
  final String formType;
  final String title;
  final String? description;
  final String status;
  final int version;
  final String createdAt;
  final String updatedAt;

  FormDefinitionListItem({
    required this.id,
    this.categoryId,
    this.categoryName,
    required this.formType,
    required this.title,
    this.description,
    required this.status,
    required this.version,
    required this.createdAt,
    required this.updatedAt,
  });

  factory FormDefinitionListItem.fromJson(Map<String, dynamic> json) {
    return FormDefinitionListItem(
      id: json['id'] ?? '',
      categoryId: json['category_id']?.toString(),
      categoryName: json['category_name']?.toString(),
      formType: json['form_type'] ?? 'service_qualification',
      title: json['title'] ?? '',
      description: json['description'],
      status: json['status'] ?? 'draft',
      version: json['version'] is int ? json['version'] as int : 1,
      createdAt: json['created_at'] ?? '',
      updatedAt: json['updated_at'] ?? '',
    );
  }
}

class ProductListingItem {
  final String id;
  final String vendorId;
  final String? vendorName;
  final String categoryId;
  final String? categoryName;
  final String title;
  final String? description;
  final String listingType;
  final double unitPrice;
  final double? regularPrice;
  final String? discountType;
  final double? discountValue;
  final double? finalPrice;
  final String pricingUnit;
  final double minOrderQuantity;
  final double? maxOrderQuantity;
  final double? minOrderValue;
  final double? availableStock;
  final double reservedStock;
  final String stockTrackingMode;
  final double? lowStockThreshold;
  final double? effectiveLowStockThreshold;
  final double quantityStep;
  final int stockVersion;
  final String? availabilityStatus;
  final bool hasTransportation;
  final double transportationFee;
  final bool isActive;
  final String approvalStatus;
  final String? reviewNotes;
  final Map<String, dynamic>? serviceRules;
  final List<String> images;
  final String? deletedAt;

  ProductListingItem({
    required this.id,
    required this.vendorId,
    this.vendorName,
    required this.categoryId,
    this.categoryName,
    required this.title,
    this.description,
    required this.listingType,
    required this.unitPrice,
    this.regularPrice,
    this.discountType,
    this.discountValue,
    this.finalPrice,
    required this.pricingUnit,
    required this.minOrderQuantity,
    this.maxOrderQuantity,
    this.minOrderValue,
    this.availableStock,
    this.reservedStock = 0.0,
    this.stockTrackingMode = 'tracked',
    this.lowStockThreshold,
    this.effectiveLowStockThreshold,
    this.quantityStep = 1.0,
    this.stockVersion = 1,
    this.availabilityStatus,
    required this.hasTransportation,
    required this.transportationFee,
    required this.isActive,
    required this.approvalStatus,
    this.reviewNotes,
    this.serviceRules,
    this.images = const [],
    this.deletedAt,
  });

  factory ProductListingItem.fromJson(Map<String, dynamic> json) {
    final uPrice = (json['unit_price'] as num?)?.toDouble() ?? 0.0;
    final rPrice = (json['regular_price'] as num?)?.toDouble();
    final fPrice = (json['final_price'] as num?)?.toDouble();
    Map<String, dynamic>? sRules;
    if (json['service_rules'] is Map) {
      sRules = Map<String, dynamic>.from(json['service_rules']);
    }

    final rawImages = json['images'];
    List<String> parsedImages = [];
    if (rawImages is List) {
      parsedImages = rawImages.map((e) => e.toString()).toList();
    }

    return ProductListingItem(
      id: json['id'] ?? '',
      vendorId: json['vendor_id'] ?? '',
      vendorName: json['vendor_name'],
      categoryId: json['category_id'] ?? '',
      categoryName: json['category_name'],
      title: json['title'] ?? '',
      description: json['description'],
      listingType: json['listing_type'] ?? 'direct_order',
      unitPrice: fPrice ?? (rPrice ?? uPrice),
      regularPrice: rPrice,
      discountType: json['discount_type']?.toString(),
      discountValue: (json['discount_value'] as num?)?.toDouble(),
      finalPrice: fPrice,
      pricingUnit: json['pricing_unit'] ?? 'piece',
      minOrderQuantity: (json['min_order_quantity'] as num?)?.toDouble() ?? 1.0,
      maxOrderQuantity: (json['max_order_quantity'] as num?)?.toDouble(),
      minOrderValue: (json['min_order_value'] as num?)?.toDouble(),
      availableStock: (json['available_stock'] as num?)?.toDouble(),
      reservedStock: (json['reserved_stock'] as num?)?.toDouble() ?? 0.0,
      stockTrackingMode: json['stock_tracking_mode']?.toString() ?? 'tracked',
      lowStockThreshold: (json['low_stock_threshold'] as num?)?.toDouble(),
      effectiveLowStockThreshold:
          (json['effective_low_stock_threshold'] as num?)?.toDouble(),
      quantityStep: (json['quantity_step'] as num?)?.toDouble() ?? 1.0,
      stockVersion: (json['stock_version'] as num?)?.toInt() ?? 1,
      availabilityStatus: json['availability_status']?.toString(),
      hasTransportation: json['has_transportation'] ?? false,
      transportationFee:
          (json['transportation_fee'] as num?)?.toDouble() ?? 0.0,
      isActive: json['is_active'] ?? true,
      approvalStatus: json['approval_status'] ?? 'pending',
      reviewNotes: json['review_notes']?.toString(),
      serviceRules: sRules,
      images: parsedImages,
      deletedAt: json['deleted_at']?.toString(),
    );
  }
}

class ListingUpdateRequestItem {
  final String id;
  final String listingId;
  final String vendorId;
  final String? vendorName;
  final String? listingTitle;
  final Map<String, dynamic> oldValues;
  final Map<String, dynamic> proposedValues;
  final String status;
  final String? adminNotes;
  final String? reviewedBy;
  final String? reviewedAt;
  final String createdAt;

  ListingUpdateRequestItem({
    required this.id,
    required this.listingId,
    required this.vendorId,
    this.vendorName,
    this.listingTitle,
    required this.oldValues,
    required this.proposedValues,
    required this.status,
    this.adminNotes,
    this.reviewedBy,
    this.reviewedAt,
    required this.createdAt,
  });

  factory ListingUpdateRequestItem.fromJson(Map<String, dynamic> json) {
    return ListingUpdateRequestItem(
      id: json['id'] ?? '',
      listingId: json['listing_id'] ?? '',
      vendorId: json['vendor_id'] ?? '',
      vendorName: json['vendor_name'],
      listingTitle: json['listing_title'],
      oldValues: json['old_values'] is Map<String, dynamic>
          ? json['old_values'] as Map<String, dynamic>
          : {},
      proposedValues: json['proposed_values'] is Map<String, dynamic>
          ? json['proposed_values'] as Map<String, dynamic>
          : {},
      status: json['status'] ?? 'pending',
      adminNotes: json['admin_notes'],
      reviewedBy: json['reviewed_by'],
      reviewedAt: json['reviewed_at'],
      createdAt: json['created_at'] ?? '',
    );
  }
}

class AdminNotificationItem {
  final String id;
  final String title;
  final String message;
  final String notificationType;
  final String? referenceType;
  final String? referenceId;
  final bool isRead;
  final String createdAt;

  AdminNotificationItem({
    required this.id,
    required this.title,
    required this.message,
    required this.notificationType,
    this.referenceType,
    this.referenceId,
    required this.isRead,
    required this.createdAt,
  });

  factory AdminNotificationItem.fromJson(Map<String, dynamic> json) {
    return AdminNotificationItem(
      id: json['id'] ?? '',
      title: json['title'] ?? '',
      message: json['message'] ?? '',
      notificationType: json['notification_type'] ?? 'info',
      referenceType: json['reference_type'],
      referenceId: json['reference_id'],
      isRead: json['is_read'] ?? false,
      createdAt: json['created_at'] ?? '',
    );
  }
}

class AdminOrderItem {
  final String id;
  final String orderType;
  final String customerId;
  final String? customerName;
  final String? customerPhone;
  final String vendorId;
  final String? vendorName;
  final String? vendorPhone;
  final String status;
  final double totalAmount;
  final double commissionAmount;
  final Map<String, dynamic> orderDetails;
  final ServiceBookingItem? booking;
  final String? disputeReason;
  final String? disputeResolution;
  final String? masterOrderId;
  final Map<String, dynamic>? configurationSnapshot;
  final String createdAt;

  AdminOrderItem({
    required this.id,
    this.orderType = 'product_order',
    required this.customerId,
    this.customerName,
    this.customerPhone,
    required this.vendorId,
    this.vendorName,
    this.vendorPhone,
    required this.status,
    required this.totalAmount,
    required this.commissionAmount,
    required this.orderDetails,
    this.booking,
    this.disputeReason,
    this.disputeResolution,
    this.masterOrderId,
    this.configurationSnapshot,
    required this.createdAt,
  });

  factory AdminOrderItem.fromJson(Map<String, dynamic> json) {
    return AdminOrderItem(
      id: json['id'] ?? '',
      orderType: json['order_type'] ?? 'product_order',
      customerId: json['customer_id'] ?? '',
      customerName: json['customer_name'],
      customerPhone: json['customer_phone'],
      vendorId: json['vendor_id'] ?? '',
      vendorName: json['vendor_name'],
      vendorPhone: json['vendor_phone'],
      status: json['status'] ?? 'pending',
      totalAmount: (json['total_amount'] as num?)?.toDouble() ?? 0.0,
      commissionAmount: (json['commission_amount'] as num?)?.toDouble() ?? 0.0,
      orderDetails: json['order_details'] is Map<String, dynamic>
          ? json['order_details']
          : {},
      booking:
          json['booking'] != null && json['booking'] is Map<String, dynamic>
              ? ServiceBookingItem.fromJson(json['booking'])
              : null,
      disputeReason: json['dispute_reason'],
      disputeResolution: json['dispute_resolution'],
      masterOrderId: json['master_order_id']?.toString(),
      configurationSnapshot:
          json['configuration_snapshot'] is Map<String, dynamic>
              ? json['configuration_snapshot']
              : null,
      createdAt: json['created_at'] ?? '',
    );
  }
}

class QuotationRequestItem {
  final String id;
  final String customerId;
  final String? customerName;
  final String? categoryName;
  final String title;
  final Map<String, dynamic> details;
  final String status;
  final List<dynamic> quotations;
  final String createdAt;

  QuotationRequestItem({
    required this.id,
    required this.customerId,
    this.customerName,
    this.categoryName,
    required this.title,
    required this.details,
    required this.status,
    required this.quotations,
    required this.createdAt,
  });

  factory QuotationRequestItem.fromJson(Map<String, dynamic> json) {
    return QuotationRequestItem(
      id: json['id'] ?? '',
      customerId: json['customer_id'] ?? '',
      customerName: json['customer_name'],
      categoryName: json['category_name'],
      title: json['title'] ?? '',
      details: json['details'] is Map<String, dynamic> ? json['details'] : {},
      status: json['status'] ?? 'open',
      quotations: json['quotations'] is List ? json['quotations'] : [],
      createdAt: json['created_at'] ?? '',
    );
  }
}

class PaymentRecordItem {
  final String id;
  final String? orderId;
  final String? payerName;
  final double amount;
  final String paymentType;
  final String status;
  final String? referenceNumber;
  final String createdAt;

  PaymentRecordItem({
    required this.id,
    this.orderId,
    this.payerName,
    required this.amount,
    required this.paymentType,
    required this.status,
    this.referenceNumber,
    required this.createdAt,
  });

  factory PaymentRecordItem.fromJson(Map<String, dynamic> json) {
    return PaymentRecordItem(
      id: json['id'] ?? '',
      orderId: json['order_id'],
      payerName: json['payer_name'],
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      paymentType: json['payment_type'] ?? 'order_payment',
      status: json['status'] ?? 'pending',
      referenceNumber: json['reference_number'],
      createdAt: json['created_at'] ?? '',
    );
  }
}

class CommissionRuleItem {
  final String id;
  final String? categoryId;
  final String? categoryName;
  final double commissionPercent;
  final double fixedFee;
  final bool isActive;

  CommissionRuleItem({
    required this.id,
    this.categoryId,
    this.categoryName,
    required this.commissionPercent,
    required this.fixedFee,
    required this.isActive,
  });

  factory CommissionRuleItem.fromJson(Map<String, dynamic> json) {
    return CommissionRuleItem(
      id: json['id'] ?? '',
      categoryId: json['category_id'],
      categoryName: json['category_name'],
      commissionPercent:
          (json['commission_percent'] as num?)?.toDouble() ?? 10.0,
      fixedFee: (json['fixed_fee'] as num?)?.toDouble() ?? 0.0,
      isActive: json['is_active'] ?? true,
    );
  }
}

class AuditLogItem {
  final String id;
  final String adminName;
  final String adminRole;
  final String action;
  final String entityType;
  final String entityId;
  final dynamic oldValues;
  final dynamic newValues;
  final String? ipAddress;
  final String createdAt;

  AuditLogItem({
    required this.id,
    required this.adminName,
    required this.adminRole,
    required this.action,
    required this.entityType,
    required this.entityId,
    this.oldValues,
    this.newValues,
    this.ipAddress,
    required this.createdAt,
  });

  factory AuditLogItem.fromJson(Map<String, dynamic> json) {
    return AuditLogItem(
      id: json['id'] ?? '',
      adminName: json['admin_name'] ?? 'System',
      adminRole: json['admin_role'] ?? 'operations_admin',
      action: json['action'] ?? '',
      entityType: json['entity_type'] ?? '',
      entityId: json['entity_id'] ?? '',
      oldValues: json['old_values'],
      newValues: json['new_values'],
      ipAddress: json['ip_address'],
      createdAt: json['created_at'] ?? '',
    );
  }
}

class GlobalVendorRegistrationItem {
  final String id;
  final String userId;
  final String? userFullName;
  final String? userPhone;
  final String? userEmail;
  final String legalName;
  final String businessName;
  final String businessType;
  final Map<String, dynamic> businessAddress;
  final List<String> operatingLocations;
  final String contactPhone;
  final String? contactEmail;
  final String? panNumber;
  final String? gstNumber;
  final String? aadhaarLast4;
  final List<dynamic> documents;
  final Map<String, dynamic> formData;
  final int formVersion;
  final String status;
  final String? rejectionReason;
  final String? reviewNotes;
  final String? submittedAt;
  final String? suspendedAt;
  final String? unsuspendedAt;
  final String? reverifiedAt;
  final String? correctionNotes;
  final int lastApprovedFormVersion;
  final String createdAt;

  GlobalVendorRegistrationItem({
    required this.id,
    required this.userId,
    this.userFullName,
    this.userPhone,
    this.userEmail,
    required this.legalName,
    required this.businessName,
    required this.businessType,
    required this.businessAddress,
    required this.operatingLocations,
    required this.contactPhone,
    this.contactEmail,
    this.panNumber,
    this.gstNumber,
    this.aadhaarLast4,
    required this.documents,
    this.formData = const {},
    this.formVersion = 1,
    required this.status,
    this.rejectionReason,
    this.reviewNotes,
    this.submittedAt,
    this.suspendedAt,
    this.unsuspendedAt,
    this.reverifiedAt,
    this.correctionNotes,
    this.lastApprovedFormVersion = 1,
    required this.createdAt,
  });

  factory GlobalVendorRegistrationItem.fromJson(Map<String, dynamic> json) {
    return GlobalVendorRegistrationItem(
      id: json['id'] ?? '',
      userId: json['user_id'] ?? '',
      userFullName: json['user_full_name'],
      userPhone: json['user_phone'],
      userEmail: json['user_email'],
      legalName: json['legal_name'] ?? json['legal_business_name'] ?? '',
      businessName: json['business_name'] ?? '',
      businessType: json['business_type'] ?? 'individual',
      businessAddress: json['business_address'] is Map<String, dynamic>
          ? json['business_address']
          : {},
      operatingLocations: (json['operating_locations'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      contactPhone: json['contact_phone'] ?? '',
      contactEmail: json['contact_email'],
      panNumber: json['pan_number'],
      gstNumber: json['gst_number'],
      aadhaarLast4: json['aadhaar_last4'],
      documents: json['documents'] is List ? json['documents'] : [],
      formData:
          json['form_data'] is Map<String, dynamic> ? json['form_data'] : {},
      formVersion: json['form_version'] is int ? json['form_version'] : 1,
      status: json['status'] ?? 'pending_review',
      rejectionReason: json['rejection_reason'],
      reviewNotes: json['review_notes'],
      submittedAt: json['submitted_at'],
      suspendedAt: json['suspended_at'],
      unsuspendedAt: json['unsuspended_at'],
      reverifiedAt: json['reverified_at'],
      correctionNotes: json['correction_notes'],
      lastApprovedFormVersion: json['last_approved_form_version'] is int
          ? json['last_approved_form_version']
          : 1,
      createdAt: json['created_at'] ?? '',
    );
  }
}

class GlobalVendorRegistrationHistoryItem {
  final String id;
  final String registrationId;
  final String userId;
  final String action;
  final String? previousStatus;
  final String newStatus;
  final String? reason;
  final String? notes;
  final int formVersion;
  final Map<String, dynamic> formDataSnapshot;
  final dynamic changedFields;
  final String actorType;
  final String? actorName;
  final String createdAt;

  GlobalVendorRegistrationHistoryItem({
    required this.id,
    required this.registrationId,
    required this.userId,
    required this.action,
    this.previousStatus,
    required this.newStatus,
    this.reason,
    this.notes,
    required this.formVersion,
    required this.formDataSnapshot,
    this.changedFields,
    required this.actorType,
    this.actorName,
    required this.createdAt,
  });

  factory GlobalVendorRegistrationHistoryItem.fromJson(
      Map<String, dynamic> json) {
    return GlobalVendorRegistrationHistoryItem(
      id: json['id'] ?? '',
      registrationId: json['registration_id'] ?? '',
      userId: json['user_id'] ?? '',
      action: json['action'] ?? '',
      previousStatus: json['previous_status'],
      newStatus: json['new_status'] ?? '',
      reason: json['reason'],
      notes: json['notes'],
      formVersion: json['form_version'] is int ? json['form_version'] : 1,
      formDataSnapshot: json['form_data_snapshot'] is Map<String, dynamic>
          ? json['form_data_snapshot']
          : {},
      changedFields: json['changed_fields'],
      actorType: json['actor_type'] ?? 'system',
      actorName: json['actor_name'],
      createdAt: json['created_at'] ?? '',
    );
  }
}

class GlobalVendorCorrectionRequestItem {
  final String id;
  final String registrationId;
  final String userId;
  final String adminId;
  final String fieldId;
  final String fieldLabel;
  final String reason;
  final String status;
  final dynamic previousValue;
  final dynamic proposedValue;
  final String? reviewedAt;
  final String createdAt;
  final String updatedAt;

  GlobalVendorCorrectionRequestItem({
    required this.id,
    required this.registrationId,
    required this.userId,
    required this.adminId,
    required this.fieldId,
    required this.fieldLabel,
    required this.reason,
    required this.status,
    this.previousValue,
    this.proposedValue,
    this.reviewedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  factory GlobalVendorCorrectionRequestItem.fromJson(
      Map<String, dynamic> json) {
    return GlobalVendorCorrectionRequestItem(
      id: json['id'] ?? '',
      registrationId: json['registration_id'] ?? '',
      userId: json['user_id'] ?? '',
      adminId: json['admin_id'] ?? '',
      fieldId: json['field_id'] ?? '',
      fieldLabel: json['field_label'] ?? '',
      reason: json['reason'] ?? '',
      status: json['status'] ?? 'pending',
      previousValue: json['previous_value'],
      proposedValue: json['proposed_value'],
      reviewedAt: json['reviewed_at'],
      createdAt: json['created_at'] ?? '',
      updatedAt: json['updated_at'] ?? '',
    );
  }
}

class VendorCategorySuggestionItem {
  final String id;
  final String applicationId;
  final String mainServiceId;
  final String? mainServiceName;
  final String? parentCategoryId;
  final String? parentCategoryName;
  final String name;
  final String slug;
  final String? description;
  final String offeringType;
  final String status;
  final String? adminNotes;
  final String? promotedCategoryId;
  final String createdAt;

  VendorCategorySuggestionItem({
    required this.id,
    required this.applicationId,
    required this.mainServiceId,
    this.mainServiceName,
    this.parentCategoryId,
    this.parentCategoryName,
    required this.name,
    required this.slug,
    this.description,
    required this.offeringType,
    required this.status,
    this.adminNotes,
    this.promotedCategoryId,
    required this.createdAt,
  });

  factory VendorCategorySuggestionItem.fromJson(Map<String, dynamic> json) {
    return VendorCategorySuggestionItem(
      id: json['id'] ?? '',
      applicationId: json['application_id'] ?? '',
      mainServiceId: json['main_service_id'] ?? '',
      mainServiceName: json['main_service_name'],
      parentCategoryId: json['parent_category_id'],
      parentCategoryName: json['parent_category_name'],
      name: json['name'] ?? '',
      slug: json['slug'] ?? '',
      description: json['description'],
      offeringType: json['offering_type'] ?? 'container',
      status: json['status'] ?? 'pending',
      adminNotes: json['admin_notes'],
      promotedCategoryId: json['promoted_category_id'],
      createdAt: json['created_at'] ?? '',
    );
  }
}

class ServiceBookingItem {
  final String id;
  final String orderId;
  final String vendorId;
  final String listingId;
  final String serviceDate;
  final String timezone;
  final String startAt;
  final String endAt;
  final int durationMinutes;
  final Map<String, dynamic> serviceAddress;
  final String bookingStatus;
  final int rescheduleCount;
  final String? specialInstructions;
  final String createdAt;

  ServiceBookingItem({
    required this.id,
    required this.orderId,
    required this.vendorId,
    required this.listingId,
    required this.serviceDate,
    required this.timezone,
    required this.startAt,
    required this.endAt,
    required this.durationMinutes,
    required this.serviceAddress,
    required this.bookingStatus,
    required this.rescheduleCount,
    this.specialInstructions,
    required this.createdAt,
  });

  factory ServiceBookingItem.fromJson(Map<String, dynamic> json) {
    return ServiceBookingItem(
      id: json['id'] ?? '',
      orderId: json['order_id'] ?? '',
      vendorId: json['vendor_id'] ?? '',
      listingId: json['listing_id'] ?? '',
      serviceDate: json['service_date'] ?? '',
      timezone: json['timezone'] ?? 'Asia/Kolkata',
      startAt: json['start_at'] ?? '',
      endAt: json['end_at'] ?? '',
      durationMinutes: json['duration_minutes'] ?? 0,
      serviceAddress: json['service_address'] is Map<String, dynamic>
          ? json['service_address']
          : {},
      bookingStatus: json['booking_status'] ?? 'confirmed',
      rescheduleCount: json['reschedule_count'] ?? 0,
      specialInstructions: json['special_instructions'],
      createdAt: json['created_at'] ?? '',
    );
  }
}

class OrderStatusHistoryItem {
  final String id;
  final String orderId;
  final String? bookingId;
  final String entityType;
  final String? previousStatus;
  final String newStatus;
  final String? changedByUserId;
  final String? actorType;
  final String? reason;
  final String createdAt;

  OrderStatusHistoryItem({
    required this.id,
    required this.orderId,
    this.bookingId,
    required this.entityType,
    this.previousStatus,
    required this.newStatus,
    this.changedByUserId,
    this.actorType,
    this.reason,
    required this.createdAt,
  });

  factory OrderStatusHistoryItem.fromJson(Map<String, dynamic> json) {
    return OrderStatusHistoryItem(
      id: json['id'] ?? '',
      orderId: json['order_id'] ?? '',
      bookingId: json['booking_id'],
      entityType: json['entity_type'] ?? 'order',
      previousStatus: json['previous_status'],
      newStatus: json['new_status'] ?? '',
      changedByUserId: json['changed_by_user_id'],
      actorType: json['actor_type'],
      reason: json['reason'],
      createdAt: json['created_at'] ?? '',
    );
  }
}

class PromotionalBannerItem {
  final String id;
  final String name;
  final String imageUrl;
  final String? title;
  final String? subtitle;
  final String? buttonText;
  final String destinationType;
  final String? destinationCategoryId;
  final String? destinationCategoryName;
  final bool destinationAvailable;
  final int displayOrder;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final bool isActive;
  final bool isPublished;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  PromotionalBannerItem({
    required this.id,
    required this.name,
    required this.imageUrl,
    this.title,
    this.subtitle,
    this.buttonText,
    required this.destinationType,
    this.destinationCategoryId,
    this.destinationCategoryName,
    this.destinationAvailable = true,
    this.displayOrder = 0,
    this.startsAt,
    this.endsAt,
    this.isActive = true,
    this.isPublished = false,
    this.createdAt,
    this.updatedAt,
  });

  bool get isScheduledFuture =>
      startsAt != null && DateTime.now().toUtc().isBefore(startsAt!.toUtc());

  bool get isExpired =>
      endsAt != null && !DateTime.now().toUtc().isBefore(endsAt!.toUtc());

  String get lifecycleLabel {
    if (!isActive) return 'Inactive';
    if (!isPublished) return 'Draft';
    if (!destinationAvailable && destinationType != 'none') {
      return 'Target Unavailable';
    }
    if (isExpired) return 'Expired';
    if (isScheduledFuture) return 'Scheduled';
    return 'Live';
  }

  factory PromotionalBannerItem.fromJson(Map<String, dynamic> json) {
    DateTime? parseDt(dynamic v) {
      if (v == null) return null;
      final s = v.toString().trim();
      if (s.isEmpty) return null;
      return DateTime.tryParse(s);
    }

    return PromotionalBannerItem(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      imageUrl: json['image_url']?.toString() ?? '',
      title: json['title']?.toString(),
      subtitle: json['subtitle']?.toString(),
      buttonText: json['button_text']?.toString(),
      destinationType: json['destination_type']?.toString() ?? 'none',
      destinationCategoryId: json['destination_category_id']?.toString(),
      destinationCategoryName: json['destination_category_name']?.toString(),
      destinationAvailable: json['destination_available'] as bool? ?? true,
      displayOrder: (json['display_order'] as num?)?.toInt() ?? 0,
      startsAt: parseDt(json['starts_at']),
      endsAt: parseDt(json['ends_at']),
      isActive: json['is_active'] as bool? ?? true,
      isPublished: json['is_published'] as bool? ?? false,
      createdAt: parseDt(json['created_at']),
      updatedAt: parseDt(json['updated_at']),
    );
  }
}

class BannerCarouselConfigModel {
  final bool autoRotateEnabled;
  final int rotationIntervalSeconds;
  final bool manualNavigationEnabled;

  const BannerCarouselConfigModel({
    this.autoRotateEnabled = true,
    this.rotationIntervalSeconds = 5,
    this.manualNavigationEnabled = true,
  });

  factory BannerCarouselConfigModel.fromJson(Map<String, dynamic> json) {
    final rawInterval =
        (json['rotation_interval_seconds'] as num?)?.toInt() ?? 5;
    return BannerCarouselConfigModel(
      autoRotateEnabled: json['auto_rotate_enabled'] as bool? ?? true,
      rotationIntervalSeconds: rawInterval.clamp(2, 60),
      manualNavigationEnabled:
          json['manual_navigation_enabled'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toJson() => {
        'auto_rotate_enabled': autoRotateEnabled,
        'rotation_interval_seconds': rotationIntervalSeconds,
        'manual_navigation_enabled': manualNavigationEnabled,
      };
}

class HomeServiceSectionEntry {
  final String id;
  final String sectionType;
  final String categoryId;
  final int displayOrder;
  final bool isActive;
  final String name;
  final String slug;
  final String? iconUrl;
  final Map<String, dynamic>? bookingRules;
  final bool categoryIsActive;

  const HomeServiceSectionEntry({
    this.id = '',
    required this.sectionType,
    required this.categoryId,
    required this.displayOrder,
    required this.isActive,
    required this.name,
    this.slug = '',
    this.iconUrl,
    this.bookingRules,
    this.categoryIsActive = true,
  });

  String? get effectiveImageUrl {
    final icon = iconUrl?.trim() ?? '';
    if (icon.isNotEmpty) return icon;
    final br = bookingRules?['image_url']?.toString().trim() ?? '';
    return br.isNotEmpty ? br : null;
  }

  HomeServiceSectionEntry copyWith({
    int? displayOrder,
    bool? isActive,
  }) {
    return HomeServiceSectionEntry(
      id: id,
      sectionType: sectionType,
      categoryId: categoryId,
      displayOrder: displayOrder ?? this.displayOrder,
      isActive: isActive ?? this.isActive,
      name: name,
      slug: slug,
      iconUrl: iconUrl,
      bookingRules: bookingRules,
      categoryIsActive: categoryIsActive,
    );
  }

  factory HomeServiceSectionEntry.fromJson(Map<String, dynamic> json) {
    return HomeServiceSectionEntry(
      id: json['id']?.toString() ?? '',
      sectionType: json['section_type']?.toString() ?? 'our_services',
      categoryId: json['category_id']?.toString() ?? '',
      displayOrder: (json['display_order'] as num?)?.toInt() ?? 0,
      isActive: json['is_active'] as bool? ?? true,
      name: json['name']?.toString() ?? '',
      slug: json['slug']?.toString() ?? '',
      iconUrl: json['icon_url']?.toString(),
      bookingRules: json['booking_rules'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(json['booking_rules'] as Map)
          : null,
      categoryIsActive: json['category_is_active'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toSavePayload(int order) => {
        if (id.isNotEmpty) 'id': id,
        'category_id': categoryId,
        'display_order': order,
        'is_active': isActive,
      };
}

class HomeServiceSectionsData {
  final List<HomeServiceSectionEntry> ourServices;
  final List<HomeServiceSectionEntry> popularServices;

  const HomeServiceSectionsData({
    this.ourServices = const [],
    this.popularServices = const [],
  });

  factory HomeServiceSectionsData.fromJson(Map<String, dynamic> json) {
    List<HomeServiceSectionEntry> parseList(dynamic raw) {
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map((e) =>
              HomeServiceSectionEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    return HomeServiceSectionsData(
      ourServices: parseList(json['our_services']),
      popularServices: parseList(json['popular_services']),
    );
  }
}
