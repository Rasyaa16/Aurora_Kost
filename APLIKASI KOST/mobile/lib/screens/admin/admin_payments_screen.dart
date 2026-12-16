import 'package:flutter/material.dart';
import '../../core/api_client.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../widgets/private_image_dialog.dart';
import '../../widgets/state_views.dart';

class AdminPaymentsScreen extends StatefulWidget {
  const AdminPaymentsScreen({super.key});

  @override
  State<AdminPaymentsScreen> createState() => _AdminPaymentsScreenState();
}

class _AdminPaymentsScreenState extends State<AdminPaymentsScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  bool _loading = true;
  Object? _error;
  List<dynamic> _payments = [];
  List<dynamic> _invoices = [];
  List<dynamic> _refunds = [];
  List<dynamic> _accounts = [];

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 4, vsync: this);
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
        ApiClient.instance.get('/admin/payments'),
        ApiClient.instance.get('/admin/invoices'),
        ApiClient.instance.get('/admin/refunds'),
        ApiClient.instance.get('/admin/payment-accounts'),
      ]);
      if (!mounted) return;
      setState(() {
        _payments = res[0]['data'] as List<dynamic>;
        _invoices = res[1]['data'] as List<dynamic>;
        _refunds = res[2]['data'] as List<dynamic>;
        _accounts = res[3]['data'] as List<dynamic>;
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

  Future<void> _verifyPayment(int id) async {
    try {
      await ApiClient.instance.post('/admin/payments/$id/verify');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pembayaran diverifikasi!')));
        _load();
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _rejectPayment(int id) async {
    final reasonCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tolak Bukti Pembayaran?'),
        content: TextField(
          controller: reasonCtrl,
          decoration: const InputDecoration(labelText: 'Alasan Penolakan (wajib)'),
          maxLines: 2,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AuroraTheme.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Tolak Pembayaran'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ApiClient.instance.post('/admin/payments/$id/reject', body: {
        'reason': reasonCtrl.text.trim(),
      });
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _addBankAccount() async {
    final bankCtrl = TextEditingController();
    final numCtrl = TextEditingController();
    final holderCtrl = TextEditingController();
    final branchCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tambah Rekening Pembayaran'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: bankCtrl, decoration: const InputDecoration(labelText: 'Nama Bank')),
            const SizedBox(height: 8),
            TextField(controller: numCtrl, decoration: const InputDecoration(labelText: 'Nomor Rekening')),
            const SizedBox(height: 8),
            TextField(controller: holderCtrl, decoration: const InputDecoration(labelText: 'Atas Nama')),
            const SizedBox(height: 8),
            TextField(controller: branchCtrl, decoration: const InputDecoration(labelText: 'Cabang (Opsional)')),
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
      await ApiClient.instance.post('/admin/payment-accounts', body: {
        'bank_name': bankCtrl.text.trim(),
        'account_number': numCtrl.text.trim(),
        'account_holder': holderCtrl.text.trim(),
        'branch': branchCtrl.text.trim().isEmpty ? null : branchCtrl.text.trim(),
      });
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _processRefund(int refundId) async {
    final refCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Catat Transfer Refund'),
        content: TextField(
          controller: refCtrl,
          decoration: const InputDecoration(labelText: 'Nomor Referensi Transfer Bank'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Selesaikan Refund')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ApiClient.instance.post('/admin/refunds/$refundId/process', body: {
        'transfer_reference': refCtrl.text.trim(),
      });
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Pembayaran, Tagihan & Refund'),
        bottom: TabBar(
          controller: _tabCtrl,
          isScrollable: true,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white60,
          indicatorColor: AuroraTheme.auroraGold,
          tabs: const [
            Tab(text: 'Verifikasi Bayar'),
            Tab(text: 'Tagihan'),
            Tab(text: 'Refund'),
            Tab(text: 'Rekening'),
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
                    // 1. Payments Queue
                    RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: _payments.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (ctx, i) {
                          final p = _payments[i] as Map<String, dynamic>;
                          final id = (p['id'] as num).toInt();
                          final isPending = p['status'] == 'PENDING';
                          return Card(
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text('${p['booking_code']} • ${p['room_code_snapshot']}',
                                          style: const TextStyle(fontWeight: FontWeight.w800, color: AuroraTheme.indigo)),
                                      StatusBadge.forGeneric(
                                        p['status'],
                                        Formatters.paymentStatusLabel(p['status']),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text('${p['user_name']} • ${p['payment_type']}',
                                      style: const TextStyle(fontWeight: FontWeight.w700)),
                                  Text(
                                    '${Formatters.rupiah(p['amount'])} • Pengirim: ${p['sender_name']}',
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  Text(
                                    'Dikirim: ${Formatters.dateTimeWib(p['submitted_at'])}',
                                    style: const TextStyle(fontSize: 11, color: AuroraTheme.textSecondary),
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      OutlinedButton.icon(
                                        style: OutlinedButton.styleFrom(minimumSize: const Size(110, 36)),
                                        onPressed: () => PrivateImageDialog.show(
                                          context,
                                          endpoint: p['proof_endpoint'],
                                        ),
                                        icon: const Icon(Icons.image, size: 16),
                                        label: const Text('Lihat Bukti'),
                                      ),
                                      if (isPending) ...[
                                        ElevatedButton(
                                          style: ElevatedButton.styleFrom(minimumSize: const Size(95, 36)),
                                          onPressed: () => _verifyPayment(id),
                                          child: const Text('Verifikasi'),
                                        ),
                                        TextButton(
                                          onPressed: () => _rejectPayment(id),
                                          child: const Text('Tolak', style: TextStyle(color: AuroraTheme.danger)),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),

                    // 2. Invoices
                    RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: _invoices.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (ctx, i) {
                          final inv = _invoices[i] as Map<String, dynamic>;
                          final derived = inv['derived_status']?.toString() ?? 'UNPAID';
                          return Card(
                            child: ListTile(
                              title: Text('${inv['invoice_number']} • ${inv['user_name']}',
                                  style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text(
                                  'Kamar ${inv['room_code_snapshot']} • ${Formatters.rupiah(inv['amount'])} • Jatuh tempo ${Formatters.dateId(inv['due_date'])}'),
                              trailing: StatusBadge.forGeneric(derived, derived),
                            ),
                          );
                        },
                      ),
                    ),

                    // 3. Refunds
                    RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: _refunds.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (ctx, i) {
                          final rf = _refunds[i] as Map<String, dynamic>;
                          final id = (rf['id'] as num).toInt();
                          final st = rf['status']?.toString() ?? '';
                          return Card(
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text('${rf['booking_code']} • ${rf['user_name']}',
                                          style: const TextStyle(fontWeight: FontWeight.w700)),
                                      StatusBadge.forGeneric(st, Formatters.refundStatusLabel(st)),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text('Nominal: ${Formatters.rupiah(rf['amount'])}',
                                      style: const TextStyle(fontWeight: FontWeight.w800, color: AuroraTheme.auroraTeal)),
                                  Text('Alasan: ${rf['reason']}'),
                                  Text('Rekening: ${rf['recipient_bank']} ${rf['recipient_account_number']} (${rf['recipient_account_holder']})',
                                      style: const TextStyle(fontSize: 12, color: AuroraTheme.textSecondary)),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      if (st == 'REQUESTED' || st == 'FAILED') ...[
                                        ElevatedButton(
                                          style: ElevatedButton.styleFrom(minimumSize: const Size(100, 36)),
                                          onPressed: () async {
                                            await ApiClient.instance.post('/admin/refunds/$id/approve', body: {'approved': true});
                                            _load();
                                          },
                                          child: const Text('Setujui'),
                                        ),
                                        TextButton(
                                          onPressed: () async {
                                            await ApiClient.instance.post('/admin/refunds/$id/approve',
                                                body: {'approved': false, 'reason': 'Tidak memenuhi syarat kebijakan'});
                                            _load();
                                          },
                                          child: const Text('Tolak', style: TextStyle(color: AuroraTheme.danger)),
                                        ),
                                      ],
                                      if (st == 'APPROVED')
                                        ElevatedButton(
                                          style: ElevatedButton.styleFrom(minimumSize: const Size(130, 36)),
                                          onPressed: () => _processRefund(id),
                                          child: const Text('Catat Transfer'),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),

                    // 4. Bank Accounts
                    Scaffold(
                      floatingActionButton: FloatingActionButton(
                        onPressed: _addBankAccount,
                        backgroundColor: AuroraTheme.auroraTeal,
                        foregroundColor: Colors.white,
                        child: const Icon(Icons.add),
                      ),
                      body: ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: _accounts.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (ctx, i) {
                          final a = _accounts[i] as Map<String, dynamic>;
                          final active = a['is_active'] == true;
                          return Card(
                            child: SwitchListTile(
                              value: active,
                              title: Text('${a['bank_name']} - ${a['account_number']}',
                                  style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text('a.n. ${a['account_holder']}'),
                              onChanged: (v) async {
                                await ApiClient.instance.patch('/admin/payment-accounts/${a['id']}',
                                    body: {'is_active': v});
                                _load();
                              },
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
