import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/api/api_client.dart';
import '../../../core/theme/app_theme.dart';

/// Shared multi-image uploader using device Gallery & Camera backed by
/// Go `/api/v1/vendor/images/upload` (`marketplace-images` Supabase bucket).
class ListingImageUploader extends StatefulWidget {
  final ApiClient apiClient;
  final List<String> images;
  final ValueChanged<List<String>> onImagesChanged;
  final String folder;

  /// Optional async hooks when editing an already-persisted listing so each
  /// add / replace / remove / reorder persists immediately on the backend.
  final Future<List<String>> Function(String uploadedUrl)? onPersistAdd;
  final Future<List<String>> Function(int index, String uploadedUrl)?
      onPersistReplace;
  final Future<List<String>> Function(int index, String removedUrl)?
      onPersistRemove;
  final Future<List<String>> Function(List<String> reordered)? onPersistReorder;

  const ListingImageUploader({
    super.key,
    required this.apiClient,
    required this.images,
    required this.onImagesChanged,
    this.folder = 'listings',
    this.onPersistAdd,
    this.onPersistReplace,
    this.onPersistRemove,
    this.onPersistReorder,
  });

  @override
  State<ListingImageUploader> createState() => _ListingImageUploaderState();
}

class _ListingImageUploaderState extends State<ListingImageUploader> {
  static const int _maxBytes = 5 * 1024 * 1024;
  final ImagePicker _picker = ImagePicker();

  bool _isUploading = false;
  String? _statusText;
  double? _progress;
  String? _error;

  String _normalizeFilename(XFile file) {
    final raw = file.name.trim().isNotEmpty
        ? file.name.trim()
        : (file.path.split(RegExp(r'[/\\]')).last);
    final lower = raw.toLowerCase();
    if (lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp')) {
      return raw;
    }
    final base = raw.isEmpty ? 'listing_photo' : raw.replaceAll('.', '_');
    return '$base.jpg';
  }

  Future<String> _uploadXFile(XFile file) async {
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      throw Exception('Selected image file appears to be empty.');
    }
    if (bytes.length > _maxBytes) {
      final mb = (bytes.length / (1024 * 1024)).toStringAsFixed(1);
      throw Exception(
          'Image "${file.name}" is ${mb}MB; maximum allowed size is 5.0MB.');
    }
    final filename = _normalizeFilename(file);
    return widget.apiClient.uploadVendorImage(
      filename: filename,
      bytes: bytes,
      folder: widget.folder,
    );
  }

  Future<void> _pickFromGallery() async {
    if (_isUploading) return;
    try {
      final picked = await _picker.pickMultiImage(
        imageQuality: 85,
        maxWidth: 1920,
      );
      if (picked.isEmpty) return;

      setState(() {
        _isUploading = true;
        _error = null;
        _progress = 0;
        _statusText = 'Uploading 1 of ${picked.length}...';
      });

      var updated = List<String>.from(widget.images);
      for (var i = 0; i < picked.length; i++) {
        if (!mounted) return;
        setState(() {
          _statusText = 'Uploading ${i + 1} of ${picked.length}...';
          _progress = i / picked.length;
        });
        final url = await _uploadXFile(picked[i]);
        if (widget.onPersistAdd != null) {
          updated = await widget.onPersistAdd!(url);
        } else {
          updated = [...updated, url];
        }
        widget.onImagesChanged(updated);
      }

      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _statusText = null;
        _progress = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _statusText = null;
        _progress = null;
        _error = e.toString().replaceAll('Exception: ', '');
      });
    }
  }

  Future<void> _takePhoto() async {
    if (_isUploading) return;
    try {
      final file = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
        maxWidth: 1920,
      );
      if (file == null) return;

      setState(() {
        _isUploading = true;
        _error = null;
        _progress = null;
        _statusText = 'Uploading photo...';
      });

      final url = await _uploadXFile(file);
      final List<String> updated;
      if (widget.onPersistAdd != null) {
        updated = await widget.onPersistAdd!(url);
      } else {
        updated = [...widget.images, url];
      }
      widget.onImagesChanged(updated);

      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _statusText = null;
      });
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceAll('Exception: ', '');
      final friendly = (kIsWeb ||
                  defaultTargetPlatform == TargetPlatform.windows ||
                  defaultTargetPlatform == TargetPlatform.linux ||
                  defaultTargetPlatform == TargetPlatform.macOS) &&
              (msg.toLowerCase().contains('unimplemented') ||
                  msg.toLowerCase().contains('camera') ||
                  msg.toLowerCase().contains('not supported'))
          ? 'Direct camera capture is unavailable on this browser/desktop device. Please use "Choose from Gallery".'
          : msg;
      setState(() {
        _isUploading = false;
        _statusText = null;
        _error = friendly;
      });
    }
  }

  Future<void> _replaceImageAt(int index) async {
    if (_isUploading || index < 0 || index >= widget.images.length) return;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            const ListTile(
              title: Text(
                'Replace Image',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text('Select a new photo from Gallery or Camera'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined,
                  color: AppTheme.primaryGreen),
              title: const Text('Choose from Gallery'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined,
                  color: AppTheme.primaryGreen),
              title: const Text('Take Photo'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;

    try {
      final file = await _picker.pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 1920,
      );
      if (file == null) return;

      setState(() {
        _isUploading = true;
        _error = null;
        _progress = null;
        _statusText = 'Replacing image ${index + 1}...';
      });

      final url = await _uploadXFile(file);
      List<String> updated;
      if (widget.onPersistReplace != null) {
        updated = await widget.onPersistReplace!(index, url);
      } else {
        updated = List<String>.from(widget.images);
        updated[index] = url;
      }
      widget.onImagesChanged(updated);

      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _statusText = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _statusText = null;
        _error = e.toString().replaceAll('Exception: ', '');
      });
    }
  }

  Future<void> _removeImageAt(int index) async {
    if (_isUploading || index < 0 || index >= widget.images.length) return;
    final url = widget.images[index];
    setState(() {
      _isUploading = true;
      _error = null;
      _statusText = 'Removing image...';
    });
    try {
      List<String> updated;
      if (widget.onPersistRemove != null) {
        updated = await widget.onPersistRemove!(index, url);
      } else {
        updated = List<String>.from(widget.images)..removeAt(index);
      }
      widget.onImagesChanged(updated);
      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _statusText = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _statusText = null;
        _error = e.toString().replaceAll('Exception: ', '');
      });
    }
  }

  Future<void> _applyReorder(List<String> next) async {
    if (_isUploading) return;
    setState(() {
      _isUploading = true;
      _error = null;
      _statusText = 'Updating cover order...';
    });
    try {
      List<String> updated = next;
      if (widget.onPersistReorder != null) {
        updated = await widget.onPersistReorder!(next);
      }
      widget.onImagesChanged(updated);
      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _statusText = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _statusText = null;
        _error = e.toString().replaceAll('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final images = widget.images;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Product / Service Photos',
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
        ),
        const SizedBox(height: 4),
        const Text(
          'Upload JPG, PNG, or WebP images (up to 5MB each). The first image is used as the cover photo.',
          style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 10),
        if (_error != null) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              color: AppTheme.errorBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppTheme.errorBorder),
            ),
            child: Row(
              children: [
                const Icon(Icons.error_outline,
                    color: AppTheme.errorRed, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _error!,
                    style:
                        const TextStyle(color: AppTheme.errorRed, fontSize: 12),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close,
                      size: 16, color: AppTheme.errorRed),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: () => setState(() => _error = null),
                ),
              ],
            ),
          ),
        ],
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppTheme.backgroundLight,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.infoBlue,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      minimumSize: const Size(0, 42),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: const Icon(Icons.photo_library_outlined, size: 18),
                    label: const Text('Choose from Gallery'),
                    onPressed: _isUploading ? null : _pickFromGallery,
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.textPrimary,
                      side: const BorderSide(color: AppTheme.borderSubtle),
                      backgroundColor: AppTheme.white,
                      minimumSize: const Size(0, 42),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: const Icon(Icons.photo_camera_outlined,
                        size: 18, color: AppTheme.infoBlue),
                    label: const Text('Take Photo'),
                    onPressed: _isUploading ? null : _takePhoto,
                  ),
                ],
              ),
              if (_isUploading) ...[
                const SizedBox(height: 10),
                LinearProgressIndicator(
                  value: _progress,
                  backgroundColor: AppTheme.infoBg,
                  color: AppTheme.infoBlue,
                ),
                if (_statusText != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    _statusText!,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.infoBlue,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
              if (images.isEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTheme.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppTheme.infoBorder),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppTheme.infoBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.add_photo_alternate_outlined,
                            color: AppTheme.infoBlue, size: 22),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'No images added yet. Use Choose from Gallery or Take Photo above.',
                          style: TextStyle(
                              fontSize: 12, color: AppTheme.textSecondary),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (images.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: List.generate(images.length, (index) {
              final url = images[index];
              final isCover = index == 0;
              return Container(
                width: 148,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color:
                        isCover ? AppTheme.successGreen : AppTheme.borderSubtle,
                    width: isCover ? 1.5 : 1.0,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Stack(
                      children: [
                        ClipRRect(
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(9)),
                          child: Image.network(
                            url,
                            height: 104,
                            width: 148,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(
                              height: 104,
                              color: AppTheme.surfaceMuted,
                              child: const Icon(Icons.broken_image_outlined,
                                  color: AppTheme.textMuted, size: 28),
                            ),
                          ),
                        ),
                        if (isCover)
                          Positioned(
                            top: 6,
                            left: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.successGreen,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'COVER',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          if (!isCover)
                            Tooltip(
                              message: 'Make Cover Image',
                              child: IconButton(
                                icon: const Icon(Icons.star_outline_rounded,
                                    size: 18, color: AppTheme.warningAmber),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                    minWidth: 28, minHeight: 28),
                                onPressed: _isUploading
                                    ? null
                                    : () {
                                        final reordered =
                                            List<String>.from(images);
                                        final pickedUrl =
                                            reordered.removeAt(index);
                                        reordered.insert(0, pickedUrl);
                                        _applyReorder(reordered);
                                      },
                              ),
                            )
                          else if (images.length > 1)
                            Tooltip(
                              message: 'Move Right',
                              child: IconButton(
                                icon: const Icon(Icons.arrow_forward_rounded,
                                    size: 16, color: AppTheme.textSecondary),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                    minWidth: 28, minHeight: 28),
                                onPressed: _isUploading
                                    ? null
                                    : () {
                                        final reordered =
                                            List<String>.from(images);
                                        final first = reordered.removeAt(0);
                                        reordered.insert(1, first);
                                        _applyReorder(reordered);
                                      },
                              ),
                            )
                          else
                            const SizedBox(width: 28),
                          Tooltip(
                            message: 'Replace Photo',
                            child: IconButton(
                              icon: const Icon(Icons.swap_horiz_rounded,
                                  size: 18, color: AppTheme.infoBlue),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                  minWidth: 28, minHeight: 28),
                              onPressed: _isUploading
                                  ? null
                                  : () => _replaceImageAt(index),
                            ),
                          ),
                          Tooltip(
                            message: 'Remove Photo',
                            child: IconButton(
                              icon: const Icon(Icons.delete_outline_rounded,
                                  size: 18, color: AppTheme.errorRed),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                  minWidth: 28, minHeight: 28),
                              onPressed: _isUploading
                                  ? null
                                  : () => _removeImageAt(index),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
          ),
        ],
      ],
    );
  }
}
