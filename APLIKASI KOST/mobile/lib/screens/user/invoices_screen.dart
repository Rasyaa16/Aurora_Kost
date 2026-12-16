import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/api_client.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../widgets/private_image_dialog.dart';
import '../../widgets/state_views.dart';

class InvoicesScreen extends StatefulWidget {
  const InvoicesScreen({super.key});

  @override
  State<InvoicesScreen> createState() => _InvoicesScreenState();
}

class _InvoicesScreenState extends State<InvoicesScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  bool _loading = true;
  Object? _error;
  List<dynamic> _invoices = [];
  List<dynamic> _payments = [];
  List<dynamic> _accounts = [];

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await Future.wait([
        ApiClient.instance.get('/invoices'),
        ApiClient.instance.get('/payments'),
        ApiClient.instance.get('/payment-accounts'),
      ]);
      if (!mounted) return;
      setState(() {
        _invoices = res[0]['data'] as List<dynamic>;
        _payments = res[1]['data'] as List<dynamic>;
        _accounts = res[2]['data'] as List<dynamic>;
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

  Future<void> _payInvoice(Map<String, dynamic> inv) async {
    if (_accounts.isEmpty) return;
    int selectedAccId = (_accounts.first['id'] as num).toInt();
    final senderCtrl = TextEditingController();
    final refCtrl = TextEditingController();
    Uint8List? bytes;
    String? fileName;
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
                Text('Bayar ${inv['invoice_number']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                Text(
                  'Nominal: ${Formatters.rupiah(inv['amount'])} • Jatuh tempo ${Formatters.dateId(inv['due_date'])}',
                  style: const TextStyle(color: AuroraTheme.auroraTeal, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                ..._accounts.map((a) {
                  final id = (a['id'] as num).toInt();
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      onTap: () => setModal(() => selectedAccId = id),
                      leading: Icon(
                        selectedAccId == id ? Icons.radio_button_checked : Icons.radio_button_off,
                        color: selectedAccId == id ? AuroraTheme.auroraTeal : AuroraTheme.textSecondary,
                      ),
                      title: Text('${a['bank_name']} - ${a['account_number']}'),
                      subtitle: Text('a.n. ${a['account_holder']}'),
                      trailing: IconButton(
                        icon: const Icon(Icons.copy, size: 18),
                        onPressed: () => Clipboard.setData(ClipboardData(text: a['account_number'].toString())),
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 8),
                TextField(controller: senderCtrl, decoration: const InputDecoration(labelText: 'Nama Pengirim')),
                const SizedBox(height: 10),
                TextField(controller: refCtrl, decoration: const InputDecoration(labelText: 'Referensi Transfer (Opsional)')),
                const SizedBox(height: 12),
                if (bytes != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(bytes!, height: 140, width: double.infinity, fit: BoxFit.cover),
                  ),
                  const SizedBox(height: 8),
                ],
                OutlinedButton.icon(
                  onPressed: () async {
                    final file = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85);
                    if (file == null) return;
                    final b = await file.readAsBytes();
                    if (b.length > 5 * 1024 * 1024) {
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Maksimal 5 MB.')));
                      }
                      return;
                    }
                    setModal(() {
                      bytes = b;
                      fileName = file.name;
                    });
                  },
                  icon: const Icon(Icons.image_outlined),
                  label: Text(bytes == null ? 'Pilih Bukti Transfer' : 'Ganti Foto'),
                ),
                const SizedBox(height: 14),
                ElevatedButton(
                  onPressed: uploading
                      ? null
                      : () async {
                          if (senderCtrl.text.trim().length < 2 || bytes == null) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(content: Text('Nama pengirim dan foto bukti wajib diisi.')),
                            );
                            return;
                          }
                          setModal(() => uploading = true);
                          try {
                            await ApiClient.instance.postMultipart(
                              '/invoices/${inv['id']}/payments',
                              fields: {
                                'payment_account_id': selectedAccId.toString(),
                                'sender_name': senderCtrl.text.trim(),
                                'external_reference': refCtrl.text.trim(),
                              },
                              fileBytes: bytes,
                              fileName: fileName ?? 'bukti.jpg',
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Bukti pembayaran tagihan berhasil dikirim!')),
                              );
                              _load();
                            }
                          } catch (e) {
                            setModal(() => uploading = false);
                            if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                          }
                        },
                  child: uploading
                      ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(color: Colors.white))
                      : const Text('Kirim Bukti Pembayaran'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tagihan & Pembayaran'),
        bottom: TabBar(
          controller: _tabCtrl,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white60,
          indicatorColor: AuroraTheme.auroraGold,
          tabs: const [
            Tab(text: 'Tagihan Bulanan'),
            Tab(text: 'Riwayat Pembayaran'),
          ],
        ),
      ),
      body: _loading
          ? const LoadingStateView()
          : _error != null
              ? ErrorStateView(error: _error!, onRetry: _load)
              : TabBarView(
                  controller: _tabCtrl,
                  children: [
                    // Invoices tab
                    _invoices.isEmpty
                        ? const EmptyStateView(
                            icon: Icons.receipt_long_outlined,
                            title: 'Belum Ada Tagihan Bulanan',
                            subtitle: 'Tagihan bulan ke-2 dan seterusnya dibuat otomatis setelah check-in.',
                          )
                        : RefreshIndicator(
                            onRefresh: _load,
                            child: ListView.separated(
                              padding: const EdgeInsets.all(16),
                              itemCount: _invoices.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 10),
                              itemBuilder: (ctx, i) {
                                final inv = _invoices[i] as Map<String, dynamic>;
                                final derived = inv['derived_status']?.toString() ?? 'UNPAID';
                                final isOldest = inv['is_oldest_unpaid'] == true;
                                final canPay = inv['status'] == 'UNPAID' &&
                                    inv['has_pending_payment'] != true &&
                                    isOldest;

                                return Card(
                                  child: Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text(inv['invoice_number'] ?? '',
                                                style: const TextStyle(fontWeight: FontWeight.w800)),
                                            StatusBadge.forGeneric(derived, derived),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Text('Kamar ${inv['room_code']} • Bulan ke-${inv['billing_month']}'),
                                        Text('Periode: ${Formatters.dateId(inv['billing_period_start'])} - ${Formatters.dateId(inv['billing_period_end'])}',
                                            style: const TextStyle(fontSize: 12, color: AuroraTheme.textSecondary)),
                                        const SizedBox(height: 6),
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text(Formatters.rupiah(inv['amount']),
                                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AuroraTheme.auroraTeal)),
                                            Text('Jatuh Tempo: ${Formatters.dateId(inv['due_date'])}',
                                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                          ],
                                        ),
                                        if (inv['last_rejection_reason'] != null && inv['status'] == 'UNPAID') ...[
                                          const SizedBox(height: 6),
                                          Text('Pembayaran sebelumnya ditolak: ${inv['last_rejection_reason']}',
                                              style: const TextStyle(color: AuroraTheme.danger, fontSize: 12)),
                                        ],
                                        if (canPay) ...[
                                          const SizedBox(height: 10),
                                          ElevatedButton(
                                            onPressed: () => _payInvoice(inv),
                                            child: const Text('Bayar Tagihan Ini'),
                                          ),
                                        ] else if (inv['status'] == 'UNPAID' &&
                                            inv['has_pending_payment'] != true &&
                                            !isOldest) ...[
                                          const SizedBox(height: 8),
                                          const Text(
                                            'Lunasi tagihan bulan sebelumnya terlebih dahulu.',
                                            style: TextStyle(fontSize: 12, color: AuroraTheme.textSecondary),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),

                    // Payments history tab
                    _payments.isEmpty
                        ? const EmptyStateView(
                            icon: Icons.payments_outlined,
                            title: 'Belum Ada Transaksi',
                            subtitle: 'Riwayat pembayaran booking fee, sewa awal, dan tagihan bulanan tampil di sini.',
                          )
                        : RefreshIndicator(
                            onRefresh: _load,
                            child: ListView.separated(
                              padding: const EdgeInsets.all(16),
                              itemCount: _payments.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 10),
                              itemBuilder: (ctx, i) {
                                final p = _payments[i] as Map<String, dynamic>;
                                return Card(
                                  child: ListTile(
                                    title: Text('${p['payment_type']} • ${Formatters.rupiah(p['amount'])}',
                                        style: const TextStyle(fontWeight: FontWeight.w700)),
                                    subtitle: Text(
                                      '${p['booking_code']} • ${Formatters.dateTimeWib(p['submitted_at'])}${p['rejection_reason'] != null ? '\nAlasan ditolak: ${p['rejection_reason']}' : ''}',
                                    ),
                                    trailing: StatusBadge.forGeneric(
                                      p['status'],
                                      Formatters.paymentStatusLabel(p['status']),
                                    ),
                                    onTap: () => PrivateImageDialog.show(
                                      context,
                                      endpoint: p['proof_endpoint'],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                  ],
                ),
    );
  }
}
