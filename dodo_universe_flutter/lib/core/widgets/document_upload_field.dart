import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../api/api_client.dart';
import '../theme/app_theme.dart';

class PickedDocumentFile {
  final String name;
  final Uint8List bytes;
  final int size;

  const PickedDocumentFile({
    required this.name,
    required this.bytes,
    required this.size,
  });
}

typedef DocumentFilePicker = Future<PickedDocumentFile?> Function(
  List<String> allowedExtensions,
);

/// Reusable real document upload field for vendor onboarding and qualification forms.
///
/// Supports native file picking, client-side validation (extension, non-empty, <=10MB),
/// in-flight upload cancellation, error reporting without fake fallbacks, safe
/// replacement (preserving previous document on failure), and non-destructive removal.
class DocumentUploadField extends StatefulWidget {
  final String fieldId;
  final String label;
  final bool isRequired;
  final String placeholder;
  final List<String>? allowedExtensions;
  final Map<String, dynamic>? attachedDocument;
  final String? fallbackPath;
  final ApiClient apiClient;
  final DocumentFilePicker? documentPicker;
  final void Function(Map<String, String> document) onUploaded;
  final VoidCallback onRemoved;

  const DocumentUploadField({
    super.key,
    required this.fieldId,
    required this.label,
    required this.isRequired,
    this.placeholder = '',
    this.allowedExtensions,
    this.attachedDocument,
    this.fallbackPath,
    required this.apiClient,
    this.documentPicker,
    required this.onUploaded,
    required this.onRemoved,
  });

  @override
  State<DocumentUploadField> createState() => _DocumentUploadFieldState();
}

class _DocumentUploadFieldState extends State<DocumentUploadField> {
  static const int _maxDocumentSizeBytes = 10 * 1024 * 1024;
  static const List<String> _defaultExtensions = ['pdf', 'jpg', 'jpeg', 'png'];

  bool _isUploading = false;
  String? _uploadError;
  int _uploadToken = 0;

  List<String> get _effectiveExtensions {
    final raw = widget.allowedExtensions;
    if (raw != null && raw.isNotEmpty) {
      final normalized = raw
          .map((e) => e.toLowerCase().replaceAll('.', '').trim())
          .where((e) => e.isNotEmpty)
          .toList();
      if (normalized.isNotEmpty) return normalized;
    }
    return _defaultExtensions;
  }

  Future<PickedDocumentFile?> _pickFile(List<String> allowedExtensions) async {
    if (widget.documentPicker != null) {
      return widget.documentPicker!(allowedExtensions);
    }
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: allowedExtensions,
    );
    if (picked == null) {
      return null;
    }
    final bytes = await picked.readAsBytes();
    if (bytes.isEmpty) {
      throw Exception('Unable to read the selected file.');
    }
    final fileSize = await picked.length() ?? bytes.length;
    return PickedDocumentFile(
      name: picked.name,
      bytes: bytes,
      size: fileSize > 0 ? fileSize : bytes.length,
    );
  }

  void _cancelUpload() {
    if (!_isUploading) return;
    setState(() {
      _uploadToken++;
      _isUploading = false;
      _uploadError = 'Upload cancelled.';
    });
  }

  Future<void> _handlePickAndUpload() async {
    if (_isUploading) return;

    final extensions = _effectiveExtensions;
    PickedDocumentFile? picked;
    try {
      picked = await _pickFile(extensions);
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceAll('Exception: ', '');
      setState(() => _uploadError = msg);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg, style: const TextStyle(color: AppTheme.white)),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return;
    }

    // Picker cancelled: do not alter state or show any message.
    if (picked == null) {
      return;
    }

    final ext = picked.name.contains('.')
        ? picked.name.split('.').last.toLowerCase()
        : '';
    if (!extensions.contains(ext)) {
      if (!mounted) return;
      final msg =
          'Unsupported file type. Allowed: ${extensions.map((e) => e.toUpperCase()).join(', ')}';
      setState(() => _uploadError = msg);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg, style: const TextStyle(color: AppTheme.white)),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return;
    }

    if (picked.size <= 0 || picked.bytes.isEmpty) {
      if (!mounted) return;
      const msg = 'Selected file is empty.';
      setState(() => _uploadError = msg);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(msg, style: TextStyle(color: AppTheme.white)),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return;
    }

    if (picked.size > _maxDocumentSizeBytes) {
      if (!mounted) return;
      const msg = 'File size exceeds 10MB limit.';
      setState(() => _uploadError = msg);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(msg, style: TextStyle(color: AppTheme.white)),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return;
    }

    final myToken = ++_uploadToken;
    setState(() {
      _isUploading = true;
      _uploadError = null;
    });

    try {
      final res = await widget.apiClient.uploadVendorDocument(
        docType: widget.fieldId,
        filename: picked.name,
        bytes: picked.bytes,
      );

      if (!mounted || myToken != _uploadToken) {
        return;
      }

      final vaultPath =
          (res['vault_path'] ?? res['url'] ?? '').toString().trim();
      if (vaultPath.isEmpty) {
        throw Exception('Server did not return a valid document reference.');
      }

      final uploadedFilename =
          (res['filename']?.toString().trim().isNotEmpty == true)
              ? res['filename'].toString().trim()
              : picked.name;

      final docRecord = <String, String>{
        if (res['document_id'] != null)
          'document_id': res['document_id'].toString(),
        'doc_type': widget.fieldId,
        'label': widget.label,
        'url': vaultPath,
        'vault_path': vaultPath,
        'filename': uploadedFilename,
        'uploaded_at':
            (res['uploaded_at'] ?? DateTime.now().toIso8601String()).toString(),
      };

      setState(() {
        _isUploading = false;
        _uploadError = null;
      });

      widget.onUploaded(docRecord);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text('Document "${widget.label}" uploaded ($uploadedFilename)'),
          backgroundColor: AppTheme.successGreen,
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted || myToken != _uploadToken) {
        return;
      }
      final msg = e.toString().replaceAll('Exception: ', '');
      setState(() {
        _isUploading = false;
        _uploadError = msg;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Failed to upload "${widget.label}": $msg',
            style: const TextStyle(color: AppTheme.white),
          ),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final doc = widget.attachedDocument ?? const <String, dynamic>{};
    final hasDocRef =
        (doc['vault_path'] ?? doc['url'] ?? '').toString().trim().isNotEmpty;
    final hasFallback = (widget.fallbackPath ?? '').trim().isNotEmpty;
    final hasUploaded = hasDocRef || hasFallback;
    final uploadedName = (doc['filename']?.toString().trim().isNotEmpty == true)
        ? doc['filename'].toString().trim()
        : (hasFallback ? widget.fallbackPath!.split('/').last : '');
    final displayLabel = widget.isRequired ? '${widget.label} *' : widget.label;

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            displayLabel,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 13,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _uploadError != null
                  ? AppTheme.errorBg
                  : (hasUploaded ? AppTheme.successBg : AppTheme.white),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _uploadError != null
                    ? AppTheme.errorRed
                    : (hasUploaded
                        ? AppTheme.successGreen
                        : AppTheme.borderSubtle),
                width: (_uploadError != null || hasUploaded) ? 1.5 : 1.0,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (_isUploading)
                      const SizedBox(
                        width: 28,
                        height: 28,
                        child: Padding(
                          padding: EdgeInsets.all(2),
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: AppTheme.primaryGreen,
                          ),
                        ),
                      )
                    else
                      Icon(
                        hasUploaded
                            ? Icons.check_circle
                            : Icons.upload_file_outlined,
                        color: hasUploaded
                            ? AppTheme.successGreen
                            : AppTheme.black,
                        size: 28,
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _isUploading
                                ? 'Uploading document...'
                                : (hasUploaded
                                    ? 'Attached: $uploadedName'
                                    : (widget.placeholder.isNotEmpty
                                        ? widget.placeholder
                                        : 'Upload document (PDF / JPG / PNG)')),
                            style: TextStyle(
                              fontWeight: hasUploaded
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              fontSize: 13,
                              color: hasUploaded
                                  ? AppTheme.successGreen
                                  : AppTheme.textPrimary,
                            ),
                          ),
                          if (hasUploaded && !_isUploading) ...[
                            const SizedBox(height: 2),
                            const Text(
                              'Document verified and queued for submission',
                              style: TextStyle(
                                fontSize: 11,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ],
                          if (_uploadError != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              _uploadError!,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.errorRed,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                if (_isUploading) ...[
                  const SizedBox(height: 10),
                  const LinearProgressIndicator(
                    color: AppTheme.primaryGreen,
                    minHeight: 3,
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (_isUploading)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.black,
                          backgroundColor: AppTheme.white,
                          side: const BorderSide(color: AppTheme.black),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        icon: const Icon(Icons.close,
                            size: 16, color: AppTheme.black),
                        label: const Text(
                          'Cancel',
                          style: TextStyle(
                            color: AppTheme.black,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                        onPressed: _cancelUpload,
                      )
                    else ...[
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: AppTheme.primaryGreen),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        icon: Icon(
                          hasUploaded
                              ? Icons.refresh
                              : Icons.cloud_upload_outlined,
                          size: 16,
                          color: AppTheme.primaryGreen,
                        ),
                        label: Text(
                          hasUploaded ? 'Replace' : 'Upload',
                          style: const TextStyle(
                            color: AppTheme.primaryGreen,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                        onPressed: _handlePickAndUpload,
                      ),
                      if (hasUploaded)
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            foregroundColor: AppTheme.black,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                          ),
                          icon: const Icon(
                            Icons.delete_outline,
                            size: 16,
                            color: AppTheme.black,
                          ),
                          label: const Text(
                            'Remove',
                            style: TextStyle(
                              color: AppTheme.black,
                              fontWeight: FontWeight.w600,
                              fontSize: 12,
                            ),
                          ),
                          onPressed: () {
                            setState(() => _uploadError = null);
                            widget.onRemoved();
                          },
                        ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
