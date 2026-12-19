import 'package:flutter/material.dart';
import '../../../core/api/api_client.dart';
import '../../../core/auth/go_auth_service.dart';
import '../../../core/theme/app_theme.dart';

/// Shared responsive section that displays Order Selected Components with:
/// - Customer-entered details when `provision_mode == CUSTOMER_ARRANGED`
/// - Vendor-submitted fulfillment/dispatch details when `provision_mode == VENDOR_PROVIDED`
/// - Interactive Vendor form rendering Admin-configured component fields + Customer notification
class OrderComponentFulfillmentSection extends StatelessWidget {
  final String orderId;
  final List<dynamic> components;
  final bool isVendorView;
  final VoidCallback? onUpdated;
  final ApiClient? apiClient;

  const OrderComponentFulfillmentSection({
    super.key,
    required this.orderId,
    required this.components,
    required this.isVendorView,
    this.onUpdated,
    this.apiClient,
  });

  static Map<String, dynamic> _asMap(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return const <String, dynamic>{};
  }

  /// Symmetric field rule matching Go backend:
  /// Renders fields explicitly tagged RESPONSIBLE_PARTY OR non-boolean coordination
  /// fields under WHEN_CUSTOMER_ARRANGES. If Admin hasn't configured any yet for a
  /// component, provides default Name / Phone / Vehicle-or-Notes fields so vendors
  /// can still notify customers for Loading, Unloading, Transport, or any service.
  static List<Map<String, dynamic>> vendorFulfillmentFields(
      Map<String, dynamic> comp) {
    final rawFields = (comp['requirement_fields'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    final matching = rawFields.where((f) {
      final appliesTo = f['applies_to']?.toString() ?? 'ALWAYS';
      if (appliesTo == 'RESPONSIBLE_PARTY') return true;
      if (appliesTo == 'WHEN_CUSTOMER_ARRANGES') {
        final fType = (f['field_type']?.toString() ?? 'text').toLowerCase();
        final fKey = (f['field_key']?.toString() ?? '').toLowerCase();
        if (fType == 'boolean') return false;
        if (fKey.contains('agreement') || fKey.contains('liability')) {
          return false;
        }
        return true;
      }
      return false;
    }).toList();

    if (matching.isNotEmpty) return matching;

    final key = (comp['component_key']?.toString() ?? '').toLowerCase();
    final isTransport = key.contains('transport');
    return [
      {
        'field_key': isTransport ? 'driver_name' : 'assigned_person_name',
        'field_label': isTransport
            ? 'Driver / Transporter Name'
            : 'Supervisor / Lead Name',
        'field_type': 'text',
        'is_required': true,
      },
      {
        'field_key': isTransport ? 'driver_phone' : 'contact_phone',
        'field_label': 'Contact Mobile Number',
        'field_type': 'phone',
        'is_required': true,
      },
      if (isTransport)
        {
          'field_key': 'vehicle_number',
          'field_label': 'Vehicle Registration Number',
          'field_type': 'text',
          'is_required': true,
        }
      else
        {
          'field_key': 'crew_notes',
          'field_label': 'Crew / Vehicle / Timing Notes (Optional)',
          'field_type': 'text',
          'is_required': false,
        },
    ];
  }

  static String _labelForComponent(Map<String, dynamic> comp) {
    final display = comp['display_name']?.toString().trim() ?? '';
    if (display.isNotEmpty) return display;
    final key = (comp['component_key']?.toString() ?? 'component').trim();
    switch (key.toLowerCase()) {
      case 'material':
        return 'Material Supply';
      case 'transportation':
        return 'Transportation & Freight';
      case 'loading':
        return 'Loading Services';
      case 'unloading':
        return 'Unloading Services';
      case 'installation':
        return 'Installation / Laying';
      default:
        return key.replaceAll('_', ' ').toUpperCase();
    }
  }

  static Map<String, String> _labelMap(Map<String, dynamic> comp) {
    final map = <String, String>{};
    final rawFields = comp['requirement_fields'];
    if (rawFields is List) {
      for (final f in rawFields) {
        if (f is Map) {
          final k = f['field_key']?.toString() ?? '';
          final lbl = (f['field_label'] ?? f['label'] ?? '').toString();
          if (k.isNotEmpty && lbl.isNotEmpty) {
            map[k] = lbl;
          }
        }
      }
    }
    return map;
  }

  @override
  Widget build(BuildContext context) {
    if (components.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: components.map((raw) {
        final comp = _asMap(raw);
        final compId = comp['component_id']?.toString() ?? '';
        final compKey = (comp['component_key']?.toString() ?? '').toLowerCase();
        final label = _labelForComponent(comp);
        final provMode =
            (comp['provision_mode']?.toString() ?? 'VENDOR_PROVIDED')
                .toUpperCase();
        final isCustomerArranged = provMode == 'CUSTOMER_ARRANGED';
        final price = (comp['total_price'] ?? comp['charge_amount']) as num?;
        final customerInputs = _asMap(comp['customer_inputs']);
        final vendorDetails = _asMap(comp['vendor_fulfillment_details']);
        final labelsByKey = _labelMap(comp);
        final isMaterial = compKey == 'material';

        // Extract customer-provided inputs scoped to this component (or matching key)
        final scopedCustEntries = <MapEntry<String, dynamic>>[];
        for (final entry in customerInputs.entries) {
          if (entry.value == null || entry.value.toString().trim().isEmpty) {
            continue;
          }
          if (entry.key == 'delivery_address') continue;
          if (compId.isNotEmpty && entry.key.startsWith('${compId}_')) {
            final cleanKey = entry.key.substring(compId.length + 1);
            scopedCustEntries.add(MapEntry(
              labelsByKey[cleanKey] ?? cleanKey.replaceAll('_', ' '),
              entry.value,
            ));
          } else if (labelsByKey.containsKey(entry.key)) {
            scopedCustEntries
                .add(MapEntry(labelsByKey[entry.key]!, entry.value));
          }
        }

        final vendorEntries = vendorDetails.entries
            .where(
                (e) => e.value != null && e.value.toString().trim().isNotEmpty)
            .map((e) => MapEntry(
                  labelsByKey[e.key] ?? e.key.replaceAll('_', ' '),
                  e.value,
                ))
            .toList();

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isCustomerArranged
                  ? AppTheme.borderSubtle
                  : AppTheme.primaryGreen.withValues(alpha: 0.45),
              width: 1.1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    isCustomerArranged
                        ? Icons.person_pin_circle_outlined
                        : Icons.local_shipping_outlined,
                    size: 18,
                    color: isCustomerArranged
                        ? AppTheme.textSecondary
                        : AppTheme.primaryGreenDark,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              label,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: isCustomerArranged
                                    ? AppTheme.surfaceMuted
                                    : AppTheme.successBg,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                isCustomerArranged
                                    ? 'CUSTOMER ARRANGED'
                                    : (isVendorView
                                        ? 'PROVIDED BY YOU'
                                        : 'VENDOR PROVIDED'),
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: isCustomerArranged
                                      ? AppTheme.textSecondary
                                      : AppTheme.primaryGreenDark,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (price != null)
                    Text(
                      '₹${price.toDouble().toStringAsFixed(2)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                ],
              ),
              if (scopedCustEntries.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: AppTheme.backgroundLight,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppTheme.borderSubtle),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Customer Submitted Details:',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      ...scopedCustEntries.map((e) => Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              '• ${e.key}: ${e.value}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          )),
                    ],
                  ),
                ),
              ],
              if (!isCustomerArranged && !isMaterial) ...[
                const SizedBox(height: 8),
                if (vendorEntries.isNotEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: AppTheme.successBg.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppTheme.successBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Assigned Team / Dispatch Details:',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryGreenDark,
                          ),
                        ),
                        const SizedBox(height: 4),
                        ...vendorEntries.map((e) => Padding(
                              padding: const EdgeInsets.only(bottom: 2),
                              child: Text(
                                '• ${e.key}: ${e.value}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            )),
                      ],
                    ),
                  )
                else
                  Text(
                    isVendorView
                        ? 'Notify the customer by sharing driver / crew details for this service.'
                        : 'Vendor will share assigned person / vehicle details here before dispatch.',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.textSecondary,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                if (isVendorView && compId.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.primaryGreenDark,
                        side: const BorderSide(color: AppTheme.primaryGreen),
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () => _openFulfillmentDialog(
                        context,
                        comp,
                        label,
                        vendorDetails,
                      ),
                      icon: Icon(
                        vendorEntries.isEmpty
                            ? Icons.send_outlined
                            : Icons.edit_outlined,
                        size: 16,
                      ),
                      label: Text(
                        vendorEntries.isEmpty
                            ? 'Share Details & Notify Customer'
                            : 'Update Details & Notify Customer',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        );
      }).toList(),
    );
  }

  Future<void> _openFulfillmentDialog(
    BuildContext context,
    Map<String, dynamic> comp,
    String title,
    Map<String, dynamic> existingDetails,
  ) async {
    final compId = comp['component_id']?.toString() ?? '';
    final fields = vendorFulfillmentFields(comp);
    final api = apiClient ?? GoAuthService.instance.apiClient;
    final messenger = ScaffoldMessenger.of(context);

    final ctrls = <String, TextEditingController>{};
    final selectVals = <String, String>{};
    for (final f in fields) {
      final k = f['field_key']?.toString() ?? '';
      final initial = existingDetails[k]?.toString() ?? '';
      if ((f['field_type']?.toString() ?? '') == 'select') {
        selectVals[k] = initial;
      } else {
        ctrls[k] = TextEditingController(text: initial);
      }
    }

    bool saving = false;
    String? dialogError;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDState) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Fulfillment Details — $title',
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Customer receives an instant notification with these details.',
                    style:
                        TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  if (dialogError != null)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppTheme.errorBg,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.errorBorder),
                      ),
                      child: Text(dialogError!,
                          style: const TextStyle(
                              fontSize: 12, color: AppTheme.errorRed)),
                    ),
                  ...fields.map((f) {
                    final k = f['field_key']?.toString() ?? '';
                    final lbl =
                        (f['field_label'] ?? f['label'] ?? k).toString();
                    final fType =
                        (f['field_type']?.toString() ?? 'text').toLowerCase();
                    final isReq = f['is_required'] == true;
                    final displayLbl = isReq ? '$lbl *' : lbl;

                    if (fType == 'select' && f['options'] is List) {
                      final opts = (f['options'] as List)
                          .map((e) => e.toString())
                          .toList();
                      final cur =
                          opts.contains(selectVals[k]) ? selectVals[k] : null;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: DropdownButtonFormField<String>(
                          initialValue: cur,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: displayLbl,
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: opts
                              .map((o) => DropdownMenuItem(
                                    value: o,
                                    child: Text(o,
                                        overflow: TextOverflow.ellipsis),
                                  ))
                              .toList(),
                          onChanged: (v) =>
                              setDState(() => selectVals[k] = v ?? ''),
                        ),
                      );
                    }

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: TextField(
                        controller: ctrls[k],
                        keyboardType: fType == 'phone'
                            ? TextInputType.phone
                            : (fType == 'number'
                                ? TextInputType.number
                                : TextInputType.text),
                        decoration: InputDecoration(
                          labelText: displayLbl,
                          hintText: f['placeholder']?.toString(),
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryGreen,
                foregroundColor: Colors.white,
              ),
              onPressed: saving
                  ? null
                  : () async {
                      final details = <String, dynamic>{};
                      for (final f in fields) {
                        final k = f['field_key']?.toString() ?? '';
                        final lbl =
                            (f['field_label'] ?? f['label'] ?? k).toString();
                        final isReq = f['is_required'] == true;
                        final val =
                            (ctrls[k]?.text ?? selectVals[k] ?? '').trim();
                        if (isReq && val.isEmpty) {
                          setDState(() => dialogError = 'Please enter $lbl.');
                          return;
                        }
                        if (val.isNotEmpty) {
                          details[k] = val;
                        }
                      }

                      setDState(() {
                        saving = true;
                        dialogError = null;
                      });
                      try {
                        await api.updateOrderComponentFulfillment(
                            orderId, compId, details);
                        if (ctx.mounted) Navigator.pop(ctx);
                        messenger.showSnackBar(
                          SnackBar(
                            content: Text(
                                '$title details saved and customer notified!'),
                            backgroundColor: AppTheme.primaryGreen,
                          ),
                        );
                        onUpdated?.call();
                      } catch (e) {
                        setDState(() {
                          saving = false;
                          dialogError =
                              e.toString().replaceAll('Exception: ', '');
                        });
                      }
                    },
              child: saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Save & Notify Customer'),
            ),
          ],
        ),
      ),
    );
  }
}
