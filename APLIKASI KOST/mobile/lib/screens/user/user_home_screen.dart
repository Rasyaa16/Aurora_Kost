import 'package:flutter/material.dart';
import '../../core/api_client.dart';
import '../../core/auth_state.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../widgets/state_views.dart';
import 'booking_detail_screen.dart';
import 'notifications_screen.dart';

class UserHomeScreen extends StatefulWidget {
  final VoidCallback onOpenRooms;
  final VoidCallback onOpenBookings;
  final VoidCallback onOpenInvoices;
  final VoidCallback onOpenReports;

  const UserHomeScreen({
    super.key,
    required this.onOpenRooms,
    required this.onOpenBookings,
    required this.onOpenInvoices,
    required this.onOpenReports,
  });

  @override
  State<UserHomeScreen> createState() => _UserHomeScreenState();
}

class _UserHomeScreenState extends State<UserHomeScreen> {
  bool _loading = true;
  Object? _error;
  Map<String, dynamic>? _dash;
  List<dynamic> _announcements = [];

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
        ApiClient.instance.get('/users/me/dashboard'),
        ApiClient.instance.get('/public/announcements'),
      ]);
      if (!mounted) return;
      setState(() {
        _dash = res[0]['data'] as Map<String, dynamic>;
        _announcements = res[1]['data'] as List<dynamic>;
        _loading = false;
      });
      AuthScope.of(context).refreshUnreadCount();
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
    final auth = AuthScope.of(context);
    final activeBooking = _dash?['active_booking'] as Map<String, dynamic>?;
    final myRoom = _dash?['my_room'] as Map<String, dynamic>?;
    final invSum = _dash?['invoices_summary'] as Map<String, dynamic>?;
    final nearestInv = invSum?['nearest_invoice'] as Map<String, dynamic>?;
    final repSum = _dash?['reports_summary'] as Map<String, dynamic>?;
    final paySum = _dash?['payments_summary'] as Map<String, dynamic>?;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Aurora Kost', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            Text(
              'Halo, ${auth.user?.name ?? ''}',
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const NotificationsScreen()),
              );
              _load();
            },
            icon: Badge(
              isLabelVisible: auth.unreadNotifications > 0,
              label: Text('${auth.unreadNotifications}'),
              child: const Icon(Icons.notifications_outlined),
            ),
          ),
        ],
      ),
      body: _loading
          ? const LoadingStateView()
          : _error != null
              ? ErrorStateView(error: _error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      // Kamar Saya (when OCCUPIED) or Active Booking Card
                      if (myRoom != null) ...[
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [AuroraTheme.midnight, AuroraTheme.indigo],
                            ),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('KAMAR SAYA (PENGHUNI AKTIF)',
                                  style: TextStyle(color: AuroraTheme.auroraGold, fontSize: 11, fontWeight: FontWeight.w800)),
                              const SizedBox(height: 6),
                              Text(
                                '${myRoom['room_code']} • ${myRoom['room_title']}',
                                style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Tipe ${myRoom['room_type']} • Lt.${myRoom['floor']} • Sewa ${Formatters.rupiah(myRoom['monthly_price'])}/bln',
                                style: const TextStyle(color: Colors.white70, fontSize: 13),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Akhir Sewa: ${Formatters.dateId(myRoom['planned_end_date'])}',
                                style: const TextStyle(color: Colors.white70, fontSize: 12),
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Expanded(
                                    child: ElevatedButton(
                                      onPressed: widget.onOpenInvoices,
                                      child: const Text('Tagihan Bulanan'),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: OutlinedButton(
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: Colors.white,
                                        side: const BorderSide(color: Colors.white54),
                                      ),
                                      onPressed: widget.onOpenReports,
                                      child: const Text('Lapor Kerusakan'),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ] else if (activeBooking != null) ...[
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(activeBooking['booking_code'] ?? '',
                                        style: const TextStyle(fontWeight: FontWeight.w800, color: AuroraTheme.indigo)),
                                    StatusBadge.forBooking(activeBooking['status'] ?? ''),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text('${activeBooking['room_code']} • ${activeBooking['room_title']}',
                                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                                const SizedBox(height: 8),
                                if (activeBooking['reserved_until'] != null)
                                  ServerCountdownText(
                                    deadlineIso: activeBooking['reserved_until'] as String?,
                                    isPausedForVerification: activeBooking['has_pending_payment'] == true,
                                  ),
                                const SizedBox(height: 12),
                                ElevatedButton(
                                  onPressed: () async {
                                    await Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => BookingDetailScreen(
                                          bookingId: (activeBooking['id'] as num).toInt(),
                                        ),
                                      ),
                                    );
                                    _load();
                                  },
                                  child: const Text('Lihat Detail & Pembayaran'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ] else ...[
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [AuroraTheme.midnight, AuroraTheme.indigo],
                            ),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Belum Ada Kamar Aktif',
                                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(height: 4),
                              const Text(
                                'Temukan kamar nyaman di Aurora Kost dan lakukan booking online dengan proses transparan.',
                                style: TextStyle(color: Colors.white70, fontSize: 13),
                              ),
                              const SizedBox(height: 14),
                              ElevatedButton.icon(
                                onPressed: widget.onOpenRooms,
                                icon: const Icon(Icons.search),
                                label: const Text('Cari Kamar Tersedia'),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),

                      // Summary tiles
                      Row(
                        children: [
                          Expanded(
                            child: _statCard(
                              'Tagihan Belum Lunas',
                              '${invSum?['unpaid_count'] ?? 0}',
                              (invSum?['overdue_count'] ?? 0) > 0
                                  ? '${invSum?['overdue_count']} terlambat'
                                  : 'Terjadwal',
                              Icons.receipt_long,
                              widget.onOpenInvoices,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _statCard(
                              'Menunggu Verifikasi',
                              '${paySum?['pending_verification_count'] ?? 0}',
                              'Pembayaran',
                              Icons.hourglass_top,
                              widget.onOpenBookings,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _statCard(
                              'Laporan Fasilitas',
                              '${repSum?['active_count'] ?? 0} aktif',
                              repSum?['latest_status'] ?? 'Tidak ada',
                              Icons.build_outlined,
                              widget.onOpenReports,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _statCard(
                              'Notifikasi',
                              '${auth.unreadNotifications} baru',
                              'Kotak masuk',
                              Icons.notifications_outlined,
                              () => Navigator.of(context).push(
                                MaterialPageRoute(builder: (_) => const NotificationsScreen()),
                              ),
                            ),
                          ),
                        ],
                      ),

                      if (nearestInv != null) ...[
                        const SizedBox(height: 16),
                        Card(
                          color: AuroraTheme.auroraGold.withValues(alpha: 0.1),
                          child: ListTile(
                            onTap: widget.onOpenInvoices,
                            leading: const Icon(Icons.event_note, color: AuroraTheme.auroraGold),
                            title: Text('Tagihan Terdekat: ${nearestInv['invoice_number']}',
                                style: const TextStyle(fontWeight: FontWeight.w800)),
                            subtitle: Text(
                              '${Formatters.rupiah(nearestInv['amount'])} • Jatuh tempo ${Formatters.dateId(nearestInv['due_date'])}',
                            ),
                            trailing: const Icon(Icons.chevron_right),
                          ),
                        ),
                      ],

                      if (_announcements.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        const Text('Pengumuman Kost', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        ..._announcements.map((a) => Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                leading: const Icon(Icons.campaign, color: AuroraTheme.auroraTeal),
                                title: Text(a['title'] ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                                subtitle: Text(a['content'] ?? ''),
                              ),
                            )),
                      ],
                    ],
                  ),
                ),
    );
  }

  Widget _statCard(String title, String value, String sub, IconData icon, VoidCallback onTap) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: AuroraTheme.auroraTeal, size: 22),
              const SizedBox(height: 8),
              Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              Text(sub, style: const TextStyle(fontSize: 11, color: AuroraTheme.textSecondary)),
            ],
          ),
        ),
      ),
    );
  }
}
