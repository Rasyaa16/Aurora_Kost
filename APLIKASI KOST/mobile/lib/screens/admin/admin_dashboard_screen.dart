import 'package:flutter/material.dart';
import '../../core/api_client.dart';
import '../../core/auth_state.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../widgets/state_views.dart';
import '../user/notifications_screen.dart';

class AdminDashboardScreen extends StatefulWidget {
  final void Function(int tabIndex) onSwitchTab;
  const AdminDashboardScreen({super.key, required this.onSwitchTab});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  bool _loading = true;
  Object? _error;
  Map<String, dynamic>? _data;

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
      final resp = await ApiClient.instance.get('/admin/dashboard');
      if (!mounted) return;
      setState(() {
        _data = resp['data'] as Map<String, dynamic>;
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

  Future<void> _triggerScheduler() async {
    try {
      await ApiClient.instance.post('/admin/scheduler/trigger');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Scheduler (expiry, pengingat tagihan, maintenance) dijalankan.')),
      );
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = AuthScope.of(context);
    final rooms = _data?['rooms'] as Map<String, dynamic>? ?? {};
    final bookings = _data?['bookings'] as Map<String, dynamic>? ?? {};
    final payments = _data?['payments'] as Map<String, dynamic>? ?? {};
    final finance = _data?['finance'] as Map<String, dynamic>? ?? {};
    final tenants = _data?['tenants'] as Map<String, dynamic>? ?? {};
    final ops = _data?['operations'] as Map<String, dynamic>? ?? {};
    final activities = (ops['recent_activities'] as List<dynamic>?) ?? [];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard Pengelola'),
        actions: [
          IconButton(
            onPressed: _triggerScheduler,
            icon: const Icon(Icons.play_circle_outline),
            tooltip: 'Jalankan Scheduler',
          ),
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
                      // Occupancy & Finance Banner
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(colors: [AuroraTheme.midnight, AuroraTheme.indigo]),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('Okupansi Aurora Kost',
                                    style: TextStyle(color: Colors.white70, fontSize: 13)),
                                Text(
                                  '${rooms['occupancy_rate_percent'] ?? 0}%',
                                  style: const TextStyle(
                                      color: AuroraTheme.auroraGold, fontSize: 24, fontWeight: FontWeight.w800),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Total ${rooms['total'] ?? 0} Kamar • Tersedia ${rooms['available'] ?? 0} • Dipesan ${rooms['reserved'] ?? 0} • Terisi ${rooms['occupied'] ?? 0} • Maintenance ${rooms['maintenance'] ?? 0}',
                              style: const TextStyle(color: Colors.white, fontSize: 12),
                            ),
                            const Divider(color: Colors.white24, height: 22),
                            const Text('Total Penerimaan Terverifikasi',
                                style: TextStyle(color: Colors.white70, fontSize: 12)),
                            Text(
                              Formatters.rupiah(finance['total_verified_revenue']),
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Tunggakan Jatuh Tempo: ${Formatters.rupiah(finance['overdue_amount'])} (${finance['overdue_invoice_count']} inv)',
                              style: const TextStyle(color: AuroraTheme.auroraGold, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Actionable KPI grid
                      GridView.count(
                        crossAxisCount: 2,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisSpacing: 10,
                        mainAxisSpacing: 10,
                        childAspectRatio: 1.45,
                        children: [
                          _kpiCard(
                            'Antrean Pembayaran',
                            '${payments['pending_count'] ?? 0}',
                            Formatters.rupiah(payments['pending_amount']),
                            Icons.payments_outlined,
                            AuroraTheme.warning,
                            () => widget.onSwitchTab(3),
                          ),
                          _kpiCard(
                            'Siap Check-in',
                            '${bookings['ready_to_check_in'] ?? 0}',
                            'Booking aktif: ${bookings['active_total'] ?? 0}',
                            Icons.vpn_key_outlined,
                            AuroraTheme.auroraTeal,
                            () => widget.onSwitchTab(2),
                          ),
                          _kpiCard(
                            'Penghuni Aktif',
                            '${tenants['active_count'] ?? 0}',
                            'Segera berakhir: ${tenants['ending_within_30_days'] ?? 0}',
                            Icons.people_outline,
                            AuroraTheme.indigo,
                            () => widget.onSwitchTab(4),
                          ),
                          _kpiCard(
                            'Laporan Fasilitas',
                            '${ops['open_reports_count'] ?? 0} terbuka',
                            'Baru: ${ops['reported_count'] ?? 0} • Proses: ${ops['processing_count'] ?? 0}',
                            Icons.build_outlined,
                            AuroraTheme.danger,
                            () => widget.onSwitchTab(4),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),

                      // Financial breakdown
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Rincian Keuangan Terverifikasi',
                                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                              const SizedBox(height: 10),
                              _row('Booking Fee', Formatters.rupiah(finance['booking_fee_revenue'])),
                              _row('Sewa Bulan Pertama', Formatters.rupiah(finance['first_month_revenue'])),
                              _row('Sewa Bulanan Lanjutan', Formatters.rupiah(finance['monthly_rent_revenue'])),
                              _row('Total Refund Selesai', Formatters.rupiah(finance['refunded_total'])),
                              _row('Refund Menunggu', '${finance['pending_refund_count'] ?? 0} permohonan'),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),

                      // Recent admin activity
                      const Text('Aktivitas Admin Terbaru', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      if (activities.isEmpty)
                        const Card(child: Padding(padding: EdgeInsets.all(14), child: Text('Belum ada aktivitas admin.')))
                      else
                        ...activities.map((a) => Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                dense: true,
                                leading: const Icon(Icons.security, size: 18, color: AuroraTheme.indigo),
                                title: Text('${a['action']} (${a['resource_type']})',
                                    style: const TextStyle(fontWeight: FontWeight.w700)),
                                subtitle: Text('${a['actor_name']} • ${Formatters.dateTimeWib(a['created_at'])}'),
                              ),
                            )),
                    ],
                  ),
                ),
    );
  }

  Widget _kpiCard(
    String title,
    String value,
    String sub,
    IconData icon,
    Color color,
    VoidCallback onTap,
  ) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Icon(icon, color: color, size: 22),
                  const Icon(Icons.arrow_forward_ios, size: 12, color: AuroraTheme.textSecondary),
                ],
              ),
              const Spacer(),
              Text(value, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: color)),
              Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: AuroraTheme.textSecondary)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(k, style: const TextStyle(color: AuroraTheme.textSecondary, fontSize: 13)),
            Text(v, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ],
        ),
      );
}
