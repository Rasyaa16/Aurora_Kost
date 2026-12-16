import 'package:flutter/material.dart';
import '../../core/api_client.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../widgets/state_views.dart';
import '../user/booking_detail_screen.dart';

class AdminBookingsScreen extends StatefulWidget {
  const AdminBookingsScreen({super.key});

  @override
  State<AdminBookingsScreen> createState() => _AdminBookingsScreenState();
}

class _AdminBookingsScreenState extends State<AdminBookingsScreen> {
  bool _loading = true;
  Object? _error;
  List<dynamic> _bookings = [];
  String? _statusFilter;
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final query = <String, String>{};
      if (_statusFilter != null) query['status'] = _statusFilter!;
      if (_searchCtrl.text.trim().isNotEmpty) query['search'] = _searchCtrl.text.trim();
      final resp = await ApiClient.instance.get('/admin/bookings', query: query);
      if (!mounted) return;
      setState(() {
        _bookings = resp['data'] as List<dynamic>;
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

  Future<void> _checkIn(int id, String code) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Check-in $code?'),
        content: const Text(
          'Status kamar akan berubah menjadi OCCUPIED dan sistem akan menerbitkan tagihan bulanan lanjutan secara otomatis.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Proses Check-in')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final resp = await ApiClient.instance.post('/admin/bookings/$id/check-in', body: {});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Check-in berhasil! ${resp['data']['invoices_generated']} invoice bulanan dibuat.')),
      );
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _checkout(int id, String code) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Checkout $code?'),
        content: const Text(
          'Status booking menjadi COMPLETED dan kamar menjadi AVAILABLE. Invoice yang sudah jatuh tempo tetap tercatat sebagai kewajiban.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Proses Checkout')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ApiClient.instance.post('/admin/bookings/$id/checkout', body: {'cancel_future_invoices': true});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Checkout berhasil diproses.')));
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _adminCancel(int id, String code) async {
    final reasonCtrl = TextEditingController();
    bool createRefund = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('Batalkan $code (Admin)?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: reasonCtrl, decoration: const InputDecoration(labelText: 'Alasan Pembatalan')),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: createRefund,
                onChanged: (v) => setD(() => createRefund = v ?? true),
                title: const Text('Buat record refund untuk pembayaran terverifikasi', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AuroraTheme.danger),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Batalkan Booking'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await ApiClient.instance.post('/bookings/$id/cancel', body: {
        'reason': reasonCtrl.text.trim().isEmpty ? 'Dibatalkan oleh Admin' : reasonCtrl.text.trim(),
        'create_refund_for_verified': createRefund,
      });
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Manajemen Booking')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: TextField(
              controller: _searchCtrl,
              onSubmitted: (_) => _load(),
              decoration: InputDecoration(
                hintText: 'Cari kode booking, nama user, atau kamar...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
              ),
            ),
          ),
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              children: [
                _chip('Semua', null),
                _chip('Siap Check-in', 'READY_TO_CHECK_IN'),
                _chip('Menghuni', 'OCCUPIED'),
                _chip('Booking Fee', 'WAITING_BOOKING_FEE'),
                _chip('Sewa Awal', 'WAITING_FIRST_MONTH_RENT'),
                _chip('Selesai', 'COMPLETED'),
                _chip('Expired', 'EXPIRED'),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const LoadingStateView()
                : _error != null
                    ? ErrorStateView(error: _error!, onRetry: _load)
                    : _bookings.isEmpty
                        ? const EmptyStateView(
                            icon: Icons.event_busy,
                            title: 'Tidak Ada Booking',
                            subtitle: 'Belum ada booking yang sesuai filter.',
                          )
                        : RefreshIndicator(
                            onRefresh: _load,
                            child: ListView.separated(
                              padding: const EdgeInsets.all(16),
                              itemCount: _bookings.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 10),
                              itemBuilder: (ctx, i) {
                                final b = _bookings[i] as Map<String, dynamic>;
                                final id = (b['id'] as num).toInt();
                                final status = b['status']?.toString() ?? '';
                                return Card(
                                  child: Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text(b['booking_code'] ?? '',
                                                style: const TextStyle(fontWeight: FontWeight.w800, color: AuroraTheme.indigo)),
                                            StatusBadge.forBooking(status),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Text('${b['user_name']} • Kamar ${b['room_code']}',
                                            style: const TextStyle(fontWeight: FontWeight.w700)),
                                        Text(
                                          'Check-in: ${Formatters.dateId(b['checkin_date'])} • ${b['duration_months']} bln • ${Formatters.rupiah(b['monthly_price_snapshot'])}/bln',
                                          style: const TextStyle(fontSize: 12, color: AuroraTheme.textSecondary),
                                        ),
                                        const SizedBox(height: 10),
                                        Wrap(
                                          spacing: 8,
                                          children: [
                                            OutlinedButton(
                                              style: OutlinedButton.styleFrom(minimumSize: const Size(90, 36)),
                                              onPressed: () async {
                                                await Navigator.of(context).push(
                                                  MaterialPageRoute(builder: (_) => BookingDetailScreen(bookingId: id)),
                                                );
                                                _load();
                                              },
                                              child: const Text('Detail'),
                                            ),
                                            if (status == 'READY_TO_CHECK_IN')
                                              ElevatedButton(
                                                style: ElevatedButton.styleFrom(minimumSize: const Size(110, 36)),
                                                onPressed: () => _checkIn(id, b['booking_code']),
                                                child: const Text('Check-in'),
                                              ),
                                            if (status == 'OCCUPIED')
                                              ElevatedButton(
                                                style: ElevatedButton.styleFrom(
                                                  backgroundColor: AuroraTheme.indigo,
                                                  minimumSize: const Size(110, 36),
                                                ),
                                                onPressed: () => _checkout(id, b['booking_code']),
                                                child: const Text('Checkout'),
                                              ),
                                            if (['WAITING_BOOKING_FEE', 'WAITING_FIRST_MONTH_RENT', 'READY_TO_CHECK_IN']
                                                .contains(status))
                                              TextButton(
                                                onPressed: () => _adminCancel(id, b['booking_code']),
                                                child: const Text('Batalkan', style: TextStyle(color: AuroraTheme.danger)),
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
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, String? status) => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ChoiceChip(
          label: Text(label, style: const TextStyle(fontSize: 12)),
          selected: _statusFilter == status,
          onSelected: (_) {
            setState(() => _statusFilter = status);
            _load();
          },
        ),
      );
}
