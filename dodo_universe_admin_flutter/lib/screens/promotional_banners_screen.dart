import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/models.dart';
import '../core/responsive.dart';
import '../core/sync/admin_auto_refresh_mixin.dart';
import '../core/sync/admin_sync_service.dart';
import '../core/theme.dart';
import '../widgets/admin_badge.dart';
import '../widgets/empty_state_view.dart';

class PromotionalBannersScreen extends StatefulWidget {
  final AdminApiClient? client;

  const PromotionalBannersScreen({super.key, this.client});

  @override
  State<PromotionalBannersScreen> createState() =>
      _PromotionalBannersScreenState();
}

class _DestinationOption {
  final String id;
  final String name;
  final String pathLabel;
  final String destinationType;

  const _DestinationOption({
    required this.id,
    required this.name,
    required this.pathLabel,
    required this.destinationType,
  });
}

class _PromotionalBannersScreenState extends State<PromotionalBannersScreen>
    with AdminAutoRefreshMixin {
  late final AdminApiClient _client = widget.client ?? AdminApiClient();

  @override
  Set<AdminSyncTopic> get syncTopics => const {
    AdminSyncTopic.banners,
    AdminSyncTopic.servicesCategories,
  };

  @override
  Future<void> onAutoRefresh({required bool silent}) =>
      _loadAll(silent: silent);

  List<PromotionalBannerItem> _banners = [];
  List<ServiceCategoryItem> _categories = [];
  BannerCarouselConfigModel _carouselConfig = const BannerCarouselConfigModel();

  bool _isLoading = true;
  bool _isSavingConfig = false;
  String? _error;

  String _searchQuery = '';
  String _statusFilter = 'All';

  late final TextEditingController _intervalCtrl = TextEditingController(
    text: _carouselConfig.rotationIntervalSeconds.toString(),
  );
  bool _draftAutoRotate = true;
  bool _draftManualNav = true;

  static const int _maxImageBytes = 5 * 1024 * 1024;
  static const List<String> _statusFilters = [
    'All',
    'Live',
    'Scheduled',
    'Draft',
    'Inactive',
    'Expired',
    'Target Unavailable',
  ];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _intervalCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll({bool silent = false}) async {
    if (!silent && _banners.isEmpty && _categories.isEmpty) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final results = await Future.wait([
        _client.getPromotionalBanners(),
        _client.getBannerCarouselConfig(),
        _client.getCategories(),
      ]);

      if (!mounted) return;
      final banners = results[0] as List<PromotionalBannerItem>;
      final cfg = results[1] as BannerCarouselConfigModel;
      final cats = results[2] as List<ServiceCategoryItem>;

      setState(() {
        _banners = banners;
        _carouselConfig = cfg;
        _categories = cats;
        if (!silent) {
          _draftAutoRotate = cfg.autoRotateEnabled;
          _draftManualNav = cfg.manualNavigationEnabled;
          _intervalCtrl.text = cfg.rotationIntervalSeconds.toString();
        }
        _error = null;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (_banners.isEmpty && _categories.isEmpty) {
          _error = e.toString().replaceAll('Exception: ', '');
        }
        _isLoading = false;
      });
    }
  }

  List<_DestinationOption> _extractDestinations(String destinationType) {
    final options = <_DestinationOption>[];

    void walk(
      List<ServiceCategoryItem> nodes,
      List<String> ancestors,
      bool ancestorAvailable,
    ) {
      for (final node in nodes) {
        final nodeAvailable =
            ancestorAvailable && node.isActive && !node.isArchived;
        final path = [...ancestors, node.name];
        if (nodeAvailable) {
          final isRoot = node.parentId == null || node.parentId!.isEmpty;
          final isContainer = node.categoryType == 'container' ||
              node.categoryType == 'category_only';

          final matches = switch (destinationType) {
            'main_service' => isRoot,
            'category' => !isRoot && isContainer,
            'predefined_service' => !isRoot && !isContainer,
            _ => false,
          };

          if (matches) {
            options.add(_DestinationOption(
              id: node.id,
              name: node.name,
              pathLabel: path.join(' > '),
              destinationType: destinationType,
            ));
          }
        }
        if (node.children.isNotEmpty) {
          walk(node.children, path, nodeAvailable);
        }
      }
    }

    walk(_categories, const [], true);
    return options;
  }

  Future<void> _saveCarouselConfig() async {
    final parsedInterval = int.tryParse(_intervalCtrl.text.trim());
    if (parsedInterval == null || parsedInterval < 2 || parsedInterval > 60) {
      _showSnack('Rotation interval must be a whole number from 2 to 60 seconds.',
          isError: true);
      return;
    }

    setState(() => _isSavingConfig = true);
    try {
      final updated = await _client.updateBannerCarouselConfig(
        BannerCarouselConfigModel(
          autoRotateEnabled: _draftAutoRotate,
          rotationIntervalSeconds: parsedInterval,
          manualNavigationEnabled: _draftManualNav,
        ),
      );
      if (!mounted) return;
      setState(() {
        _carouselConfig = updated;
        _draftAutoRotate = updated.autoRotateEnabled;
        _draftManualNav = updated.manualNavigationEnabled;
        _intervalCtrl.text = updated.rotationIntervalSeconds.toString();
        _isSavingConfig = false;
      });
      _showSnack('Carousel settings saved.');
      AdminSyncService.instance.invalidate(const [AdminSyncTopic.banners]);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSavingConfig = false);
      _showSnack(e.toString().replaceAll('Exception: ', ''), isError: true);
    }
  }

  Future<void> _toggleBannerStatus(
    PromotionalBannerItem banner, {
    bool? isActive,
    bool? isPublished,
  }) async {
    try {
      final updated = await _client.updatePromotionalBannerStatus(
        banner.id,
        isActive: isActive,
        isPublished: isPublished,
      );
      if (!mounted) return;
      setState(() {
        final idx = _banners.indexWhere((b) => b.id == banner.id);
        if (idx != -1) _banners[idx] = updated;
      });
      _showSnack('Updated "${banner.name}".');
      AdminSyncService.instance.invalidate(const [
        AdminSyncTopic.banners,
        AdminSyncTopic.dashboardMetrics,
      ]);
    } catch (e) {
      if (!mounted) return;
      _showSnack(e.toString().replaceAll('Exception: ', ''), isError: true);
    }
  }

  Future<void> _confirmAndDelete(PromotionalBannerItem banner) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete "${banner.name}"?'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: const Text(
            'This removes the promotional banner from Customer Home and Admin active lists. If its uploaded banner image is not used by any other banner, the file will also be cleaned up from Storage.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AdminTheme.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    try {
      await _client.deletePromotionalBanner(banner.id);
      if (!mounted) return;
      _showSnack('Deleted banner "${banner.name}".');
      AdminSyncService.instance.invalidate(const [
        AdminSyncTopic.banners,
        AdminSyncTopic.dashboardMetrics,
      ]);
    } catch (e) {
      if (!mounted) return;
      _showSnack(e.toString().replaceAll('Exception: ', ''), isError: true);
    }
  }

  Future<void> _openBannerDialog({PromotionalBannerItem? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final titleCtrl = TextEditingController(text: existing?.title ?? '');
    final subtitleCtrl = TextEditingController(text: existing?.subtitle ?? '');
    final buttonTextCtrl =
        TextEditingController(text: existing?.buttonText ?? '');
    final orderCtrl = TextEditingController(
      text: (existing?.displayOrder ?? _banners.length).toString(),
    );

    String imageUrl = existing?.imageUrl ?? '';
    String destinationType = existing?.destinationType ?? 'none';
    String? destinationCategoryId = existing?.destinationCategoryId;
    DateTime? startsAt = existing?.startsAt?.toLocal();
    DateTime? endsAt = existing?.endsAt?.toLocal();
    bool isActive = existing?.isActive ?? true;
    bool isPublished = existing?.isPublished ?? false;

    bool isUploading = false;
    bool isSaving = false;
    bool previewMobile = false;
    String? dialogError;

    String formatLocalDt(DateTime? dt) {
      if (dt == null) return 'Not set';
      final y = dt.year.toString().padLeft(4, '0');
      final m = dt.month.toString().padLeft(2, '0');
      final d = dt.day.toString().padLeft(2, '0');
      final hh = dt.hour.toString().padLeft(2, '0');
      final mm = dt.minute.toString().padLeft(2, '0');
      return '$y-$m-$d $hh:$mm';
    }

    Future<DateTime?> pickDateTime(BuildContext ctx, DateTime? current) async {
      final initial = current ?? DateTime.now();
      final date = await showDatePicker(
        context: ctx,
        initialDate: initial,
        firstDate: DateTime(2024),
        lastDate: DateTime(2035),
      );
      if (date == null || !ctx.mounted) return null;
      final time = await showTimePicker(
        context: ctx,
        initialTime: TimeOfDay.fromDateTime(initial),
      );
      if (time == null) return DateTime(date.year, date.month, date.day);
      return DateTime(date.year, date.month, date.day, time.hour, time.minute);
    }

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          final destOptions = destinationType == 'none'
              ? const <_DestinationOption>[]
              : _extractDestinations(destinationType);
          final selectedMatches = destinationCategoryId != null &&
              destOptions.any((o) => o.id == destinationCategoryId);
          final effectiveDestId = selectedMatches ? destinationCategoryId : null;

          Future<void> pickAndUploadImage() async {
            setDialogState(() {
              isUploading = true;
              dialogError = null;
            });
            try {
              final picked = await FilePicker.pickFile(
                type: FileType.custom,
                allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
              );
              if (picked == null) {
                setDialogState(() => isUploading = false);
                return;
              }
              final bytes = await picked.readAsBytes();
              if (bytes.isEmpty) {
                setDialogState(() {
                  isUploading = false;
                  dialogError = 'Could not read selected image file.';
                });
                return;
              }
              if (bytes.length > _maxImageBytes) {
                setDialogState(() {
                  isUploading = false;
                  dialogError = 'Banner image must not exceed 5 MB.';
                });
                return;
              }

              final url = await _client.uploadAdminImage(
                filename: picked.name,
                bytes: bytes,
                folder: 'banners',
              );
              if (!dialogCtx.mounted) return;
              setDialogState(() {
                imageUrl = url;
                isUploading = false;
              });
            } catch (e) {
              if (!dialogCtx.mounted) return;
              setDialogState(() {
                isUploading = false;
                dialogError = e.toString().replaceAll('Exception: ', '');
              });
            }
          }

          Future<void> submit() async {
            final name = nameCtrl.text.trim();
            if (name.isEmpty) {
              setDialogState(() => dialogError = 'Banner name is required.');
              return;
            }
            if (imageUrl.trim().isEmpty) {
              setDialogState(
                  () => dialogError = 'Please upload a banner image.');
              return;
            }
            if (destinationType != 'none' &&
                (destinationCategoryId == null ||
                    destinationCategoryId!.isEmpty ||
                    !selectedMatches)) {
              setDialogState(() => dialogError =
                  'Please select an active destination matching the chosen destination type.');
              return;
            }
            if (startsAt != null &&
                endsAt != null &&
                !endsAt!.isAfter(startsAt!)) {
              setDialogState(() =>
                  dialogError = 'End date/time must be after start date/time.');
              return;
            }

            final displayOrder = int.tryParse(orderCtrl.text.trim()) ?? 0;

            setDialogState(() {
              isSaving = true;
              dialogError = null;
            });

            final payload = <String, dynamic>{
              'name': name,
              'image_url': imageUrl.trim(),
              'title': titleCtrl.text.trim(),
              'subtitle': subtitleCtrl.text.trim(),
              'button_text': buttonTextCtrl.text.trim(),
              'destination_type': destinationType,
              'destination_category_id':
                  destinationType == 'none' ? null : destinationCategoryId,
              'display_order': displayOrder,
              'starts_at': startsAt?.toUtc().toIso8601String(),
              'ends_at': endsAt?.toUtc().toIso8601String(),
              'is_active': isActive,
              'is_published': isPublished,
            };

            try {
              if (existing == null) {
                await _client.createPromotionalBanner(payload);
              } else {
                await _client.updatePromotionalBanner(existing.id, payload);
              }
              if (!dialogCtx.mounted) return;
              Navigator.of(dialogCtx).pop(true);
            } catch (e) {
              if (!dialogCtx.mounted) return;
              setDialogState(() {
                isSaving = false;
                dialogError = e.toString().replaceAll('Exception: ', '');
              });
            }
          }

          return Dialog(
            insetPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 740, maxHeight: 780),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            existing == null
                                ? 'Create Promotional Banner'
                                : 'Edit "${existing.name}"',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AdminTheme.textPrimary,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close',
                          onPressed: isSaving
                              ? null
                              : () => Navigator.of(dialogCtx).pop(false),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    const Divider(),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (dialogError != null) ...[
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AdminTheme.errorBg,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                      color: AdminTheme.error
                                          .withValues(alpha: 0.4)),
                                ),
                                child: Text(
                                  dialogError!,
                                  style: const TextStyle(
                                    color: AdminTheme.error,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                            ],

                            // Image & Live Preview section
                            Wrap(
                              spacing: 10,
                              runSpacing: 8,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                const Text(
                                  'Banner Image & Live Preview',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                    color: AdminTheme.textPrimary,
                                  ),
                                ),
                                SegmentedButton<bool>(
                                  segments: const [
                                    ButtonSegment<bool>(
                                      value: false,
                                      label: Text('Desktop'),
                                      icon: Icon(Icons.desktop_windows_outlined,
                                          size: 16),
                                    ),
                                    ButtonSegment<bool>(
                                      value: true,
                                      label: Text('Mobile'),
                                      icon: Icon(Icons.smartphone_outlined,
                                          size: 16),
                                    ),
                                  ],
                                  selected: {previewMobile},
                                  onSelectionChanged: (s) => setDialogState(
                                      () => previewMobile = s.first),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Center(
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                width: previewMobile ? 330 : double.infinity,
                                child: _BannerLivePreview(
                                  imageUrl: imageUrl,
                                  title: titleCtrl.text.trim(),
                                  subtitle: subtitleCtrl.text.trim(),
                                  buttonText: buttonTextCtrl.text.trim(),
                                  isMobile: previewMobile,
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 10,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AdminTheme.pine700,
                                    foregroundColor: Colors.white,
                                  ),
                                  onPressed:
                                      isUploading ? null : pickAndUploadImage,
                                  icon: isUploading
                                      ? const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : Icon(
                                          imageUrl.isEmpty
                                              ? Icons.upload_rounded
                                              : Icons.swap_horiz_rounded,
                                          size: 18,
                                        ),
                                  label: Text(imageUrl.isEmpty
                                      ? 'Upload Image'
                                      : 'Replace Image'),
                                ),
                                if (imageUrl.isNotEmpty)
                                  OutlinedButton.icon(
                                    onPressed: isUploading
                                        ? null
                                        : () =>
                                            setDialogState(() => imageUrl = ''),
                                    icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 18,
                                        color: AdminTheme.error),
                                    label: const Text(
                                      'Remove Image',
                                      style: TextStyle(color: AdminTheme.error),
                                    ),
                                  ),
                                const Text(
                                  'JPG, PNG, or WebP · max 5 MB · Recommended 16:5 widescreen',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AdminTheme.textMuted,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),

                            // Internal name + order
                            AdminResponsiveRowColumn(
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: TextField(
                                    controller: nameCtrl,
                                    decoration: const InputDecoration(
                                      labelText:
                                          'Banner Name (Internal Reference) *',
                                      hintText: 'e.g., Summer Home Cleaning',
                                    ),
                                  ),
                                ),
                                Expanded(
                                  flex: 1,
                                  child: TextField(
                                    controller: orderCtrl,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'Display Order',
                                      hintText: '0',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),

                            // Optional copy fields
                            TextField(
                              controller: titleCtrl,
                              onChanged: (_) => setDialogState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Title (Optional)',
                                hintText: 'Shown cleanly on the banner',
                              ),
                            ),
                            const SizedBox(height: 12),
                            AdminResponsiveRowColumn(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: TextField(
                                    controller: subtitleCtrl,
                                    onChanged: (_) => setDialogState(() {}),
                                    decoration: const InputDecoration(
                                      labelText:
                                          'Subtitle / Description (Optional)',
                                    ),
                                  ),
                                ),
                                Expanded(
                                  flex: 1,
                                  child: TextField(
                                    controller: buttonTextCtrl,
                                    onChanged: (_) => setDialogState(() {}),
                                    decoration: const InputDecoration(
                                      labelText: 'Button Text (Optional)',
                                      hintText: 'e.g., Book Now',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),

                            // Destination config (internal DODO destinations only)
                            AdminResponsiveRowColumn(
                              children: [
                                Expanded(
                                  child: DropdownButtonFormField<String>(
                                    initialValue: destinationType,
                                    isExpanded: true,
                                    decoration: const InputDecoration(
                                      labelText: 'Destination Type',
                                    ),
                                    items: const [
                                      DropdownMenuItem(
                                          value: 'none',
                                          child: Text('No navigation',
                                              overflow: TextOverflow.ellipsis)),
                                      DropdownMenuItem(
                                          value: 'main_service',
                                          child: Text('Main Service',
                                              overflow: TextOverflow.ellipsis)),
                                      DropdownMenuItem(
                                          value: 'category',
                                          child: Text('Category / Subcategory',
                                              overflow: TextOverflow.ellipsis)),
                                      DropdownMenuItem(
                                          value: 'predefined_service',
                                          child: Text('Predefined Service',
                                              overflow: TextOverflow.ellipsis)),
                                    ],
                                    onChanged: (val) {
                                      if (val == null) return;
                                      setDialogState(() {
                                        destinationType = val;
                                        destinationCategoryId = null;
                                      });
                                    },
                                  ),
                                ),
                                if (destinationType != 'none')
                                  Expanded(
                                    child: DropdownButtonFormField<String>(
                                      initialValue: effectiveDestId,
                                      isExpanded: true,
                                      decoration: InputDecoration(
                                        labelText: 'Select Destination *',
                                        helperText: destOptions.isEmpty
                                            ? 'No active items found for this destination type'
                                            : null,
                                      ),
                                      items: destOptions
                                          .map(
                                            (o) => DropdownMenuItem<String>(
                                              value: o.id,
                                              child: Text(
                                                o.pathLabel,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          )
                                          .toList(),
                                      onChanged: (val) => setDialogState(
                                          () => destinationCategoryId = val),
                                    ),
                                  ),
                              ],
                            ),

                            if (existing != null &&
                                destinationType != 'none' &&
                                !selectedMatches) ...[
                              const SizedBox(height: 8),
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: AdminTheme.warningBg,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                      color: AdminTheme.warning
                                          .withValues(alpha: 0.4)),
                                ),
                                child: Text(
                                  'Previously linked target "${existing.destinationCategoryName ?? existing.destinationCategoryId ?? 'Unknown'}" is inactive, archived, deleted, or belongs to a different tier. Please choose a valid active destination.',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AdminTheme.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 16),

                            // Schedule pickers
                            AdminResponsiveRowColumn(
                              children: [
                                Expanded(
                                  child: _ScheduleField(
                                    label: 'Start Date & Time (Optional)',
                                    valueText: formatLocalDt(startsAt),
                                    onPick: () async {
                                      final dt = await pickDateTime(
                                          dialogCtx, startsAt);
                                      if (dt != null && dialogCtx.mounted) {
                                        setDialogState(() => startsAt = dt);
                                      }
                                    },
                                    onClear: startsAt == null
                                        ? null
                                        : () => setDialogState(
                                            () => startsAt = null),
                                  ),
                                ),
                                Expanded(
                                  child: _ScheduleField(
                                    label: 'End Date & Time (Optional)',
                                    valueText: formatLocalDt(endsAt),
                                    onPick: () async {
                                      final dt =
                                          await pickDateTime(dialogCtx, endsAt);
                                      if (dt != null && dialogCtx.mounted) {
                                        setDialogState(() => endsAt = dt);
                                      }
                                    },
                                    onClear: endsAt == null
                                        ? null
                                        : () =>
                                            setDialogState(() => endsAt = null),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),

                            // Active & Published switches
                            Material(
                              color: AdminTheme.surfaceAlt,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: const BorderSide(color: AdminTheme.border),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 6),
                                child: AdminResponsiveRowColumn(
                                  spacing: 8,
                                  children: [
                                    Expanded(
                                      child: SwitchListTile.adaptive(
                                        contentPadding: EdgeInsets.zero,
                                        title: const Text('Active',
                                            style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 13)),
                                        subtitle: const Text(
                                            'Banner eligible when published',
                                            style: TextStyle(fontSize: 11)),
                                        value: isActive,
                                        activeTrackColor: AdminTheme.pine700,
                                        onChanged: (v) =>
                                            setDialogState(() => isActive = v),
                                      ),
                                    ),
                                    Expanded(
                                      child: SwitchListTile.adaptive(
                                        contentPadding: EdgeInsets.zero,
                                        title: const Text('Published',
                                            style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 13)),
                                        subtitle: const Text(
                                            'Visible on Customer Home',
                                            style: TextStyle(fontSize: 11)),
                                        value: isPublished,
                                        activeTrackColor: AdminTheme.pine700,
                                        onChanged: (v) => setDialogState(
                                            () => isPublished = v),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Divider(),
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        alignment: WrapAlignment.end,
                        children: [
                          TextButton(
                            onPressed: isSaving
                                ? null
                                : () => Navigator.of(dialogCtx).pop(false),
                            child: const Text('Cancel'),
                          ),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AdminTheme.pine700,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: isSaving || isUploading ? null : submit,
                            child: Text(isSaving
                                ? 'Saving...'
                                : (existing == null
                                    ? 'Create Banner'
                                    : 'Save Changes')),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );

    nameCtrl.dispose();
    titleCtrl.dispose();
    subtitleCtrl.dispose();
    buttonTextCtrl.dispose();
    orderCtrl.dispose();

    if (saved == true && mounted) {
      _showSnack(
          existing == null ? 'Banner created.' : 'Banner changes saved.');
      AdminSyncService.instance.invalidate(const [
        AdminSyncTopic.banners,
        AdminSyncTopic.dashboardMetrics,
      ]);
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? AdminTheme.error : AdminTheme.pine700,
      ),
    );
  }

  List<PromotionalBannerItem> get _filteredBanners {
    final q = _searchQuery.trim().toLowerCase();
    return _banners.where((b) {
      if (_statusFilter != 'All' && b.lifecycleLabel != _statusFilter) {
        return false;
      }
      if (q.isNotEmpty) {
        final hay = [
          b.name,
          b.title ?? '',
          b.subtitle ?? '',
          b.destinationCategoryName ?? '',
        ].join(' ').toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();
  }

  Widget _buildCarouselSettingsCard() {
    return Material(
      color: AdminTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AdminTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.tune_rounded,
                          size: 18, color: AdminTheme.pine700),
                      SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Carousel Playback Settings',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                            color: AdminTheme.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AdminTheme.pine700,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _isSavingConfig ? null : _saveCarouselConfig,
                    icon: const Icon(Icons.save_outlined, size: 16),
                    label:
                        Text(_isSavingConfig ? 'Saving...' : 'Save Settings'),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          AdminResponsiveRowColumn(
            spacing: 16,
            children: [
              Expanded(
                flex: 2,
                child: SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Auto-Rotation',
                      style:
                          TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  subtitle: const Text(
                      'Automatically cycle banners on Customer Home',
                      style: TextStyle(fontSize: 11)),
                  value: _draftAutoRotate,
                  activeTrackColor: AdminTheme.pine700,
                  onChanged: (v) => setState(() => _draftAutoRotate = v),
                ),
              ),
              Expanded(
                flex: 1,
                child: TextField(
                  controller: _intervalCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Rotation Interval (sec)',
                    helperText: '2 to 60 seconds',
                  ),
                ),
              ),
              Expanded(
                flex: 2,
                child: SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Manual Navigation',
                      style:
                          TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  subtitle: const Text('Show arrows and indicator dots',
                      style: TextStyle(fontSize: 11)),
                  value: _draftManualNav,
                  activeTrackColor: AdminTheme.pine700,
                  onChanged: (v) => setState(() => _draftManualNav = v),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildToolbar() {
    final liveCount =
        _banners.where((b) => b.lifecycleLabel == 'Live').length;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AdminTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AdminTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Banners (${_banners.length})',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                      color: AdminTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  AdminBadge(
                    label: '$liveCount LIVE',
                    status: liveCount > 0 ? 'active' : 'inactive',
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _loadAll,
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                    label: const Text('Refresh'),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AdminTheme.pine700,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => _openBannerDialog(),
                    icon: const Icon(Icons.add_photo_alternate_outlined,
                        size: 18),
                    label: const Text('New Banner'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          AdminResponsiveRowColumn(
            spacing: 12,
            children: [
              Expanded(
                flex: 2,
                child: TextField(
                  onChanged: (val) => setState(() => _searchQuery = val),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search, size: 18),
                    hintText: 'Search banners by name, title, or destination',
                  ),
                ),
              ),
              Expanded(
                flex: 1,
                child: DropdownButtonFormField<String>(
                  initialValue: _statusFilter,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Status Filter'),
                  items: _statusFilters
                      .map((s) => DropdownMenuItem(
                          value: s,
                          child: Text(s, overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) setState(() => _statusFilter = val);
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBannerCard(PromotionalBannerItem b) {
    final badgeStatus = switch (b.lifecycleLabel) {
      'Live' => 'active',
      'Scheduled' => 'pending',
      'Target Unavailable' => 'warning',
      _ => 'inactive',
    };

    String destLabel() {
      switch (b.destinationType) {
        case 'main_service':
          return 'Main Service · ${b.destinationCategoryName ?? 'Unavailable'}';
        case 'category':
          return 'Category · ${b.destinationCategoryName ?? 'Unavailable'}';
        case 'predefined_service':
          return 'Predefined Service · ${b.destinationCategoryName ?? 'Unavailable'}';
        default:
          return 'No navigation';
      }
    }

    String fmtShort(DateTime? dt) {
      if (dt == null) return '—';
      final l = dt.toLocal();
      return '${l.year}-${l.month.toString().padLeft(2, '0')}-${l.day.toString().padLeft(2, '0')} '
          '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
    }

    final thumb = ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 156,
        height: 76,
        color: AdminTheme.surfaceAlt,
        child: b.imageUrl.isNotEmpty
            ? Image.network(
                b.imageUrl,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const Icon(
                  Icons.broken_image_outlined,
                  color: AdminTheme.textMuted,
                ),
              )
            : const Icon(Icons.image_outlined, color: AdminTheme.textMuted),
      ),
    );

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              b.name,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 15,
                color: AdminTheme.textPrimary,
              ),
            ),
            AdminBadge(label: b.lifecycleLabel.toUpperCase(), status: badgeStatus),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AdminTheme.surfaceAlt,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: AdminTheme.border),
              ),
              child: Text(
                'Order #${b.displayOrder}',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AdminTheme.textSecondary,
                ),
              ),
            ),
          ],
        ),
        if ((b.title ?? '').isNotEmpty || (b.subtitle ?? '').isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            [b.title ?? '', b.subtitle ?? '']
                .where((s) => s.isNotEmpty)
                .join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: AdminTheme.textSecondary),
          ),
        ],
        const SizedBox(height: 6),
        Wrap(
          spacing: 14,
          runSpacing: 4,
          children: [
            Text(
              'Target: ${destLabel()}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: b.destinationAvailable
                    ? AdminTheme.pine700
                    : AdminTheme.error,
              ),
            ),
            if (b.startsAt != null || b.endsAt != null)
              Text(
                'Schedule: ${fmtShort(b.startsAt)} → ${fmtShort(b.endsAt)}',
                style:
                    const TextStyle(fontSize: 12, color: AdminTheme.textMuted),
              ),
          ],
        ),
      ],
    );

    final actions = Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Active',
                style: TextStyle(fontSize: 12, color: AdminTheme.textSecondary)),
            Switch.adaptive(
              value: b.isActive,
              activeTrackColor: AdminTheme.pine700,
              onChanged: (v) => _toggleBannerStatus(b, isActive: v),
            ),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Published',
                style: TextStyle(fontSize: 12, color: AdminTheme.textSecondary)),
            Switch.adaptive(
              value: b.isPublished,
              activeTrackColor: AdminTheme.pine700,
              onChanged: (v) => _toggleBannerStatus(b, isPublished: v),
            ),
          ],
        ),
        OutlinedButton.icon(
          onPressed: () => _openBannerDialog(existing: b),
          icon: const Icon(Icons.edit_outlined, size: 16),
          label: const Text('Edit'),
        ),
        IconButton(
          tooltip: 'Delete Banner',
          onPressed: () => _confirmAndDelete(b),
          icon: const Icon(Icons.delete_outline_rounded, color: AdminTheme.error),
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AdminTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AdminTheme.border),
      ),
      child: AdminResponsiveBuilder(
        mobile: (_, __) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            thumb,
            const SizedBox(height: 12),
            details,
            const SizedBox(height: 10),
            actions,
          ],
        ),
        desktop: (_, __) => Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            thumb,
            const SizedBox(width: 16),
            Expanded(child: details),
            const SizedBox(width: 12),
            actions,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AdminTheme.pine700),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded,
                  size: 44, color: AdminTheme.error),
              const SizedBox(height: 10),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AdminTheme.textSecondary),
              ),
              const SizedBox(height: 14),
              ElevatedButton(
                onPressed: _loadAll,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final filtered = _filteredBanners;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildCarouselSettingsCard(),
          const SizedBox(height: 16),
          _buildToolbar(),
          const SizedBox(height: 16),
          if (filtered.isEmpty)
            EmptyStateView(
              title: _banners.isEmpty
                  ? 'No promotional banners yet'
                  : 'No matching banners',
              message: _banners.isEmpty
                  ? 'Upload banners from Admin to display the carousel on Customer Home.'
                  : 'Adjust your search query or status filter to inspect other banners.',
              icon: Icons.view_carousel_outlined,
              action: _banners.isEmpty
                  ? ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AdminTheme.pine700,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => _openBannerDialog(),
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                      label: const Text('Create First Banner'),
                    )
                  : null,
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: filtered.length,
              separatorBuilder: (_, __) => const SizedBox(height: 12),
              itemBuilder: (_, i) => _buildBannerCard(filtered[i]),
            ),
        ],
      ),
    );
  }
}

class _ScheduleField extends StatelessWidget {
  final String label;
  final String valueText;
  final VoidCallback onPick;
  final VoidCallback? onClear;

  const _ScheduleField({
    required this.label,
    required this.valueText,
    required this.onPick,
    this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AdminTheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AdminTheme.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(
                        fontSize: 11, color: AdminTheme.textMuted)),
                const SizedBox(height: 2),
                Text(valueText,
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AdminTheme.textPrimary)),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Select date & time',
            onPressed: onPick,
            icon: const Icon(Icons.calendar_today_outlined, size: 18),
          ),
          if (onClear != null)
            IconButton(
              tooltip: 'Clear',
              onPressed: onClear,
              icon: const Icon(Icons.clear, size: 18),
            ),
        ],
      ),
    );
  }
}

class _BannerLivePreview extends StatelessWidget {
  final String imageUrl;
  final String title;
  final String subtitle;
  final String buttonText;
  final bool isMobile;

  const _BannerLivePreview({
    required this.imageUrl,
    required this.title,
    required this.subtitle,
    required this.buttonText,
    required this.isMobile,
  });

  @override
  Widget build(BuildContext context) {
    final hasOverlayContent =
        title.isNotEmpty || subtitle.isNotEmpty || buttonText.isNotEmpty;

    return AspectRatio(
      aspectRatio: isMobile ? 16 / 8.2 : 16 / 5.2,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Container(
          decoration: BoxDecoration(
            color: AdminTheme.surfaceAlt,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AdminTheme.border),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (imageUrl.isNotEmpty)
                Image.network(
                  imageUrl,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const Center(
                    child: Icon(Icons.broken_image_outlined,
                        size: 36, color: AdminTheme.textMuted),
                  ),
                )
              else
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(10),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.add_photo_alternate_outlined,
                              size: 32, color: AdminTheme.textMuted),
                          SizedBox(height: 6),
                          Text(
                            'Upload an image to preview banner framing',
                            style: TextStyle(
                                fontSize: 12, color: AdminTheme.textMuted),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (hasOverlayContent)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: EdgeInsets.all(isMobile ? 12 : 18),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A).withValues(alpha: 0.58),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (title.isNotEmpty)
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: isMobile ? 14 : 18,
                                  ),
                                ),
                              if (subtitle.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  subtitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.92),
                                    fontSize: isMobile ? 11.5 : 13,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (buttonText.isNotEmpty) ...[
                          const SizedBox(width: 12),
                          Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: isMobile ? 10 : 14,
                              vertical: isMobile ? 6 : 8,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF00875A),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              buttonText,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: isMobile ? 11.5 : 13,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
