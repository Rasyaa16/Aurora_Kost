import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../core/api_client.dart';
import 'state_views.dart';

class PrivateImageDialog extends StatefulWidget {
  final String apiEndpoint; // e.g. /payments/1/proof (without /api/v1)
  final String title;

  const PrivateImageDialog({
    super.key,
    required this.apiEndpoint,
    this.title = 'Bukti Pembayaran (Privat)',
  });

  static Future<void> show(BuildContext context, {required String endpoint, String title = 'Bukti Privat'}) {
    final normalized = endpoint.startsWith('/api/v1') ? endpoint.substring(7) : endpoint;
    return showDialog(
      context: context,
      builder: (_) => PrivateImageDialog(apiEndpoint: normalized, title: title),
    );
  }

  @override
  State<PrivateImageDialog> createState() => _PrivateImageDialogState();
}

class _PrivateImageDialogState extends State<PrivateImageDialog> {
  Uint8List? _bytes;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await ApiClient.instance.getBinary(widget.apiEndpoint);
      if (!mounted) return;
      setState(() {
        _bytes = data;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 340,
        height: 360,
        child: _loading
            ? const LoadingStateView(message: 'Mengunduh file terotorisasi...')
            : _error != null
                ? ErrorStateView(error: _error!, onRetry: _load)
                : InteractiveViewer(
                    child: Image.memory(_bytes!, fit: BoxFit.contain),
                  ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Tutup')),
      ],
    );
  }
}
