import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/api_client.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../widgets/private_image_dialog.dart';
import '../../widgets/state_views.dart';

class BookingDetailScreen extends StatefulWidget {
  final int bookingId;
  const BookingDetailScreen({super.key, required this.bookingId});

  @override
  State<BookingDetailScreen> createState() => _BookingDetailScreenState();
}

class _BookingDetailScreenState extends State<BookingDetailScreen> {
  bool _loading = true;
  Object? _error;
  Map<String, dynamic>? _booking;
  List<dynamic> _accounts = [];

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
      final res = await Future.wait([
        ApiClient.instance.get('/bookings/${widget.bookingId}'),
        ApiClient.instance.get('/payment-accounts'),
      ]);
      if (!mounted) return;
      setState(() {
        _booking = res[0]['data'] as Map<String, dynamic>;
        _accounts = res[1]['data'] as List<dynamic>;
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

  Future<void> _openPaymentUploadSheet(String paymentType, double amount) async {
    if (_accounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Belum ada rekening aktif. Hubungi pengelola.')),
      );
      return;
    }

    int selectedAccId = (_accounts.first['id'] as num).toInt();
    final senderCtrl = TextEditingController();
    final refCtrl = TextEditingController();
    Uint8List? pickedBytes;
    String? pickedName;
    bool uploading = false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  paymentType == 'BOOKING_FEE'
                      ? 'Unggah Bukti Booking Fee'
                      : 'Unggah Bukti Sewa Bulan Pertama',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                Text(
                  'Nominal wajib: ${Formatters.rupiah(amount)}',
                  style: const TextStyle(
                    color: AuroraTheme.auroraTeal,
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 12),

                const Text('Pilih Rekening Tujuan Transfer:', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                ..._accounts.map((a) {
                  final accId = (a['id'] as num).toInt();
                  final selected = selectedAccId == accId;
                  return Card(
                    color: selected ? AuroraTheme.auroraTeal.withValues(alpha: 0.08) : null,
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      onTap: () => setModal(() => selectedAccId = accId),
                      leading: Icon(
                        selected ? Icons.radio_button_checked : Icons.radio_button_off,
                        color: selected ? AuroraTheme.auroraTeal : AuroraTheme.textSecondary,
                      ),
                      title: Text('${a['bank_name']} - ${a['account_number']}',
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('a.n. ${a['account_holder']}'),
                      trailing: IconButton(
                        icon: const Icon(Icons.copy, size: 18),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: a['account_number'].toString()));
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(content: Text('Nomor rekening disalin!')),
                          );
                        },
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 8),

                TextField(
                  controller: senderCtrl,
                  decoration: const InputDecoration(labelText: 'Nama Pengirim Rekening'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: refCtrl,
                  decoration: const InputDecoration(labelText: 'Nomor Referensi Transfer (Opsional)'),
                ),
                const SizedBox(height: 12),

                if (pickedBytes != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(pickedBytes!, height: 150, width: double.infinity, fit: BoxFit.cover),
                  ),
                  const SizedBox(height: 8),
                ],

                OutlinedButton.icon(
                  onPressed: () async {
                    try {
                      final picker = ImagePicker();
                      final file = await picker.pickImage(source: ImageSource.gallery, imageQuality: 85);
                      if (file == null) return;
                      final bytes = await file.readAsBytes();
                      if (bytes.length > 5 * 1024 * 1024) {
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(content: Text('Ukuran file maksimal 5 MB.')),
                          );
                        }
                        return;
                      }
                      setModal(() {
                        pickedBytes = bytes;
                        pickedName = file.name;
                      });
                    } catch (e) {
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          SnackBar(content: Text('Izin galeri ditolak atau gagal memilih foto: $e')),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.image_outlined),
                  label: Text(pickedBytes == null ? 'Pilih Foto Bukti (JPG/PNG/WEBP <= 5MB)' : 'Ganti Foto Bukti'),
                ),
                const SizedBox(height: 14),

                ElevatedButton(
                  onPressed: uploading
                      ? null
                      : () async {
                          if (senderCtrl.text.trim().length < 2) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(content: Text('Nama pengirim wajib diisi.')),
                            );
                            return;
                          }
                          if (pickedBytes == null) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(content: Text('Pilih foto bukti transfer terlebih dahulu.')),
                            );
                            return;
                          }
                          setModal(() => uploading = true);
                          try {
                            await ApiClient.instance.postMultipart(
                              '/bookings/${widget.bookingId}/payments',
                              fields: {
                                'payment_account_id': selectedAccId.toString(),
                                'payment_type': paymentType,
                                'sender_name': senderCtrl.text.trim(),
                                'external_reference': refCtrl.text.trim(),
                              },
                              fileBytes: pickedBytes,
                              fileName: pickedName ?? 'bukti.jpg',
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Bukti transfer berhasil dikirim! Menunggu verifikasi Admin.')),
                              );
                              _load();
                            }
                          } catch (e) {
                            setModal(() => uploading = false);
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                            }
                          }
                        },
                  child: uploading
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Text('Kirim Bukti Pembayaran'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _cancelBooking() async {
    final reasonCtrl = TextEditingController();
    final isAfterBf = _booking?['status'] == 'WAITING_FIRST_MONTH_RENT';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Batalkan Booking?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isAfterBf
                  ? 'Perhatian: Booking fee sudah terverifikasi. Sesuai kebijakan baseline, pembatalan sukarela tidak otomatis refundable dan akan ditinjau Admin.'
                  : 'Booking akan dibatalkan dan kamar akan dibuka kembali untuk penyewa lain.',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonCtrl,
              decoration: const InputDecoration(labelText: 'Alasan Pembatalan'),
              maxLines: 2,
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Kembali')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AuroraTheme.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ya, Batalkan'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ApiClient.instance.post(
        '/bookings/${widget.bookingId}/cancel',
        body: {'reason': reasonCtrl.text.trim().isEmpty ? 'Dibatalkan oleh pengguna' : reasonCtrl.text.trim()},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Booking berhasil dibatalkan.')));
      _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _updateRefundBank(int refundId) async {
    final bankCtrl = TextEditingController();
    final numCtrl = TextEditingController();
    final holderCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rekening Penerima Refund'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: bankCtrl, decoration: const InputDecoration(labelText: 'Nama Bank')),
            const SizedBox(height: 8),
            TextField(controller: numCtrl, decoration: const InputDecoration(labelText: 'Nomor Rekening')),
            const SizedBox(height: 8),
            TextField(controller: holderCtrl, decoration: const InputDecoration(labelText: 'Nama Pemilik Rekening')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Simpan')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ApiClient.instance.patch(
        '/refunds/$refundId/recipient',
        body: {
          'recipient_bank': bankCtrl.text.trim(),
          'recipient_account_number': numCtrl.text.trim(),
          'recipient_account_holder': holderCtrl.text.trim(),
        },
      );
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final payments = (_booking?['payments'] as List<dynamic>?) ?? [];
    final history = (_booking?['history'] as List<dynamic>?) ?? [];
    final refunds = (_booking?['refunds'] as List<dynamic>?) ?? [];
    final status = _booking?['status']?.toString() ?? '';
    final hasPending = _booking?['has_pending_payment'] == true;
    final canPayBf = status == 'WAITING_BOOKING_FEE' && !hasPending;
    final canPayFmr = status == 'WAITING_FIRST_MONTH_RENT' && !hasPending;
    final canCancel = ['WAITING_BOOKING_FEE', 'WAITING_FIRST_MONTH_RENT'].contains(status);

    return Scaffold(
      appBar: AppBar(title: Text(_booking?['booking_code'] ?? 'Detail Booking')),
      body: _loading
          ? const LoadingStateView()
          : _error != null
              ? ErrorStateView(error: _error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(_booking!['booking_code'] ?? '',
                                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                                  StatusBadge.forBooking(status),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text('${_booking!['room_code']} • ${_booking!['room_title']}',
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                              const SizedBox(height: 6),
                              Text('Check-in: ${Formatters.dateId(_booking!['checkin_date'])} • Akhir: ${Formatters.dateId(_booking!['planned_end_date'])} (${_booking!['duration_months']} bln)'),
                              const Divider(height: 20),
                              _kv('Booking Fee (Snapshot)', Formatters.rupiah(_booking!['booking_fee_snapshot'])),
                              _kv('Sewa Bulanan (Snapshot)', Formatters.rupiah(_booking!['monthly_price_snapshot'])),
                              if (_booking!['reserved_until'] != null &&
                                  ['WAITING_BOOKING_FEE', 'WAITING_FIRST_MONTH_RENT'].contains(status)) ...[
                                const SizedBox(height: 10),
                                ServerCountdownText(
                                  deadlineIso: _booking!['reserved_until'] as String?,
                                  isPausedForVerification: hasPending,
                                ),
                              ],
                              const SizedBox(height: 14),
                              if (canPayBf)
                                ElevatedButton.icon(
                                  onPressed: () => _openPaymentUploadSheet(
                                    'BOOKING_FEE',
                                    (_booking!['booking_fee_snapshot'] as num).toDouble(),
                                  ),
                                  icon: const Icon(Icons.upload_file),
                                  label: const Text('Bayar Booking Fee Sekarang'),
                                ),
                              if (canPayFmr)
                                ElevatedButton.icon(
                                  onPressed: () => _openPaymentUploadSheet(
                                    'FIRST_MONTH_RENT',
                                    (_booking!['total_first_month_due_snapshot'] as num).toDouble(),
                                  ),
                                  icon: const Icon(Icons.upload_file),
                                  label: const Text('Bayar Sewa Bulan Pertama'),
                                ),
                              if (canCancel) ...[
                                const SizedBox(height: 8),
                                OutlinedButton(
                                  onPressed: _cancelBooking,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AuroraTheme.danger,
                                    side: const BorderSide(color: AuroraTheme.danger),
                                  ),
                                  child: const Text('Batalkan Booking'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Payments list
                      const Text('Riwayat Pembayaran Booking Ini', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      if (payments.isEmpty)
                        const Card(
                          child: Padding(
                            padding: EdgeInsets.all(14),
                            child: Text('Belum ada bukti pembayaran yang dikirim.'),
                          ),
                        )
                      else
                        ...payments.map((p) => Card(
                              margin: const EdgeInsets.only(bottom: 10),
                              child: ListTile(
                                title: Text('${p['payment_type']} • ${Formatters.rupiah(p['amount'])}',
                                    style: const TextStyle(fontWeight: FontWeight.w700)),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Pengirim: ${p['sender_name']} • ${Formatters.dateTimeWib(p['submitted_at'])}'),
                                    if (p['rejection_reason'] != null)
                                      Text(
                                        'Alasan Penolakan: ${p['rejection_reason']}',
                                        style: const TextStyle(color: AuroraTheme.danger, fontWeight: FontWeight.w600),
                                      ),
                                  ],
                                ),
                                trailing: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    StatusBadge.forGeneric(
                                      p['status'],
                                      Formatters.paymentStatusLabel(p['status']),
                                    ),
                                  ],
                                ),
                                onTap: () => PrivateImageDialog.show(
                                  context,
                                  endpoint: p['proof_endpoint'],
                                  title: 'Bukti ${p['payment_type']}',
                                ),
                              ),
                            )),
                      const SizedBox(height: 16),

                      // Refunds
                      if (refunds.isNotEmpty) ...[
                        const Text('Status Refund', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        ...refunds.map((rf) => Card(
                              margin: const EdgeInsets.only(bottom: 10),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(Formatters.rupiah(rf['amount']),
                                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                                        StatusBadge.forGeneric(
                                          rf['status'],
                                          Formatters.refundStatusLabel(rf['status']),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text('Alasan: ${rf['reason']}'),
                                    Text('Tujuan: ${rf['recipient_bank']} • ${rf['recipient_account_number']} (${rf['recipient_account_holder']})'),
                                    if (rf['transfer_reference'] != null)
                                      Text('Ref Transfer: ${rf['transfer_reference']}',
                                          style: const TextStyle(color: AuroraTheme.success, fontWeight: FontWeight.w700)),
                                    if (rf['failure_reason'] != null)
                                      Text('Kegagalan: ${rf['failure_reason']}',
                                          style: const TextStyle(color: AuroraTheme.danger)),
                                    if (['REQUESTED', 'APPROVED', 'FAILED'].contains(rf['status'])) ...[
                                      const SizedBox(height: 8),
                                      OutlinedButton(
                                        onPressed: () => _updateRefundBank((rf['id'] as num).toInt()),
                                        child: const Text('Perbarui Rekening Penerima Refund'),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            )),
                        const SizedBox(height: 16),
                      ],

                      // Status History
                      const Text('Histori Status Booking', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            children: history.map((h) {
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Icon(Icons.fiber_manual_record, size: 12, color: AuroraTheme.auroraTeal),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            Formatters.bookingStatusLabel(h['to_status'] ?? ''),
                                            style: const TextStyle(fontWeight: FontWeight.w700),
                                          ),
                                          if (h['reason'] != null)
                                            Text(h['reason'], style: const TextStyle(fontSize: 12)),
                                          Text(
                                            Formatters.dateTimeWib(h['created_at']),
                                            style: const TextStyle(fontSize: 11, color: AuroraTheme.textSecondary),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(k, style: const TextStyle(color: AuroraTheme.textSecondary, fontSize: 13)),
            Text(v, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ],
        ),
      );
}
