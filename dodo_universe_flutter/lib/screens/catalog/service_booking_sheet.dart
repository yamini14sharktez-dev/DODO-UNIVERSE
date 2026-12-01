import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/go_auth_service.dart';
import '../../core/theme/app_theme.dart';

class ServiceBookingSheet extends StatefulWidget {
  final Map<String, dynamic> listing;
  final VoidCallback onBooked;

  const ServiceBookingSheet({
    super.key,
    required this.listing,
    required this.onBooked,
  });

  @override
  State<ServiceBookingSheet> createState() => _ServiceBookingSheetState();
}

class _ServiceBookingSheetState extends State<ServiceBookingSheet> {
  final _addressCtrl =
      TextEditingController(text: 'Flat 401, Sapphire Heights, Hyderabad');
  final _notesCtrl = TextEditingController();
  ApiClient get _api => GoAuthService.instance.apiClient;

  late DateTime _selectedDate;
  int _selectedHour = 10; // 10:00 AM
  final int _durationHours = 2; // 2 hour standard slot
  bool _isSubmitting = false;
  String? _error;
  bool _isSlotConflict = false;

  final List<int> _availableHours = [9, 11, 14, 16, 18];

  @override
  void initState() {
    super.initState();
    // Default to tomorrow
    _selectedDate = DateTime.now().add(const Duration(days: 1));
  }

  @override
  void dispose() {
    _addressCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 90)),
    );
    if (picked != null) {
      setState(() {
        _selectedDate = picked;
        _isSlotConflict = false;
      });
    }
  }

  Future<void> _submitBooking() async {
    if (_addressCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Service address is required');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
      _isSlotConflict = false;
    });

    try {
      final vendorId = widget.listing['vendor_id']?.toString() ?? '';
      final listingId = widget.listing['id']?.toString() ?? '';

      final startAt = DateTime.utc(
        _selectedDate.year,
        _selectedDate.month,
        _selectedDate.day,
        _selectedHour,
        0,
      );
      final endAt = startAt.add(Duration(hours: _durationHours));
      final dateStr =
          '${startAt.year}-${startAt.month.toString().padLeft(2, '0')}-${startAt.day.toString().padLeft(2, '0')}';

      await _api.bookServiceAppointment({
        'vendor_id': vendorId,
        'listing_id': listingId,
        'service_date': dateStr,
        'timezone': 'Asia/Kolkata',
        'start_at': startAt.toIso8601String(),
        'end_at': endAt.toIso8601String(),
        'service_address': {'full_address': _addressCtrl.text.trim()},
        'special_instructions': _notesCtrl.text.trim(),
      });

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Appointment confirmed! Track in My Bookings.'),
            backgroundColor: AppTheme.primaryGreen,
          ),
        );
        widget.onBooked();
      }
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceAll('Exception: ', '');
        final isConflict = msg.contains('SLOT_UNAVAILABLE') ||
            msg.contains('already booked') ||
            msg.contains('409');
        setState(() {
          _error = isConflict
              ? 'This slot was just taken by another customer. Please select another time or date.'
              : msg;
          _isSlotConflict = isConflict;
          _isSubmitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.listing['title']?.toString() ?? 'Service';
    final unitPrice =
        (widget.listing['unit_price'] as num?)?.toDouble() ?? 500.0;
    final pricingUnit = widget.listing['pricing_unit']?.toString() ?? 'visit';

    final dateDisplay =
        '${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year}';
    final timeDisplay =
        '${_selectedHour.toString().padLeft(2, '0')}:00 - ${(_selectedHour + _durationHours).toString().padLeft(2, '0')}:00 (IST)';

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580),
        child: Container(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.of(context).viewInsets.bottom + 20,
          ),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.all(Radius.circular(20)),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.calendar_month_outlined,
                        color: AppTheme.primaryGreen),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Book Appointment: $title',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                const Divider(),
                const SizedBox(height: 8),

                if (_error != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _isSlotConflict
                          ? Colors.amber.shade50
                          : Colors.red.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                          color: _isSlotConflict
                              ? Colors.amber.shade700
                              : Colors.red.shade300),
                    ),
                    child: Row(
                      children: [
                        Icon(
                            _isSlotConflict
                                ? Icons.event_busy
                                : Icons.error_outline,
                            color: _isSlotConflict
                                ? Colors.amber.shade900
                                : Colors.red,
                            size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _error!,
                            style: TextStyle(
                              color: _isSlotConflict
                                  ? Colors.amber.shade900
                                  : Colors.red,
                              fontSize: 12,
                              fontWeight: _isSlotConflict
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                // Pricing
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                        'Standard Rate: ₹${unitPrice.toStringAsFixed(2)} / $pricingUnit',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    Text('Duration: $_durationHours hours',
                        style: const TextStyle(
                            color: AppTheme.textSecondary, fontSize: 12)),
                  ],
                ),
                const SizedBox(height: 16),

                // Date Picker Card
                ListTile(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  tileColor: AppTheme.backgroundLight,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  leading: const Icon(Icons.calendar_today,
                      color: AppTheme.primaryGreen),
                  title: const Text('Service Date',
                      style: TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary)),
                  subtitle: Text(dateDisplay,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 14)),
                  trailing: const Icon(Icons.edit_calendar, size: 20),
                  onTap: _pickDate,
                ),
                const SizedBox(height: 16),

                // Time Slot Selector
                const Text('Select Time Slot:',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _availableHours.map((hour) {
                    final isSelected = _selectedHour == hour;
                    final label =
                        '${hour.toString().padLeft(2, '0')}:00 - ${(hour + _durationHours).toString().padLeft(2, '0')}:00';
                    return ChoiceChip(
                      label: Text(label),
                      selected: isSelected,
                      onSelected: (_) {
                        setState(() {
                          _selectedHour = hour;
                          _isSlotConflict = false;
                          _error = null;
                        });
                      },
                      selectedColor: AppTheme.primaryGreenLight,
                      labelStyle: TextStyle(
                        color: isSelected
                            ? AppTheme.primaryGreenDark
                            : AppTheme.textPrimary,
                        fontWeight:
                            isSelected ? FontWeight.bold : FontWeight.normal,
                        fontSize: 12,
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),

                // Address
                TextFormField(
                  controller: _addressCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Service Location Address *',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),

                TextFormField(
                  controller: _notesCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Special Instructions / Access Codes (optional)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 16),

                // Booking Summary Box
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryGreenLight.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: AppTheme.primaryGreen.withValues(alpha: 0.3)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Reserved Slot:',
                              style: TextStyle(
                                  fontSize: 12, color: AppTheme.textSecondary)),
                          Text('$dateDisplay, $timeDisplay',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 12)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Estimated Total:',
                              style: TextStyle(
                                  fontSize: 12, color: AppTheme.textSecondary)),
                          Text('₹${unitPrice.toStringAsFixed(2)}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: AppTheme.primaryGreen)),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryGreen,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: _isSubmitting ? null : _submitBooking,
                    child: _isSubmitting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                color: Colors.white, strokeWidth: 2))
                        : const Text('Confirm & Book Appointment',
                            style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
