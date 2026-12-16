import 'package:flutter/material.dart';
import '../../core/api_client.dart';
import '../../core/file_saver.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../widgets/state_views.dart';
import '../user/profile_screen.dart';

class AdminMoreScreen extends StatelessWidget {
  const AdminMoreScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Operasional & Pengaturan Admin')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Column(
              children: [
                _tile(context, Icons.people_outline, 'Penghuni & Akun User',
                    'Cari penghuni aktif, tunggakan, suspend/aktifkan akun, undang Admin',
                    () => Navigator.push(context, MaterialPageRoute(builder: (_) => const _AdminTenantsUsersPage()))),
                _tile(context, Icons.build_outlined, 'Laporan Fasilitas',
                    'Antrean kerusakan kamar & area umum, assign petugas, selesaikan',
                    () => Navigator.push(context, MaterialPageRoute(builder: (_) => const _AdminFacilityReportsPage()))),
                _tile(context, Icons.campaign_outlined, 'Konten (Banner, Berita, Pengumuman)',
                    'Kelola konten publik & penghuni',
                    () => Navigator.push(context, MaterialPageRoute(builder: (_) => const _AdminContentPage()))),
                _tile(context, Icons.assessment_outlined, 'Laporan & Ekspor (CSV/XLSX/PDF)',
                    'Laporan okupansi, keuangan, penghuni & unduh file ekspor',
                    () => Navigator.push(context, MaterialPageRoute(builder: (_) => const _AdminExportsPage()))),
                _tile(context, Icons.settings_outlined, 'Pengaturan Properti & Kebijakan',
                    'Profil Aurora Kost, batas waktu, jatuh tempo, aturan umum',
                    () => Navigator.push(context, MaterialPageRoute(builder: (_) => const _AdminPropertySettingsPage()))),
                _tile(context, Icons.policy_outlined, 'Audit Log Keamanan',
                    'Riwayat tindakan administratif sensitif',
                    () => Navigator.push(context, MaterialPageRoute(builder: (_) => const _AdminAuditLogsPage()))),
                _tile(context, Icons.person_outline, 'Akun Admin & Keluar',
                    'Ubah profil, ganti password, logout',
                    () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ProfileScreen()))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tile(BuildContext ctx, IconData icon, String title, String sub, VoidCallback onTap) => ListTile(
        leading: Icon(icon, color: AuroraTheme.indigo),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(sub, style: const TextStyle(fontSize: 12)),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      );
}

class _AdminTenantsUsersPage extends StatefulWidget {
  const _AdminTenantsUsersPage();
  @override
  State<_AdminTenantsUsersPage> createState() => _AdminTenantsUsersPageState();
}

class _AdminTenantsUsersPageState extends State<_AdminTenantsUsersPage> with SingleTickerProviderStateMixin {
  late final TabController _tab;
  bool _loading = true;
  Object? _err;
  List<dynamic> _tenants = [];
  List<dynamic> _users = [];
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 2, vsync: this);
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = null;
    });
    try {
      final q = _searchCtrl.text.trim().isNotEmpty ? {'search': _searchCtrl.text.trim()} : null;
      final res = await Future.wait([
        ApiClient.instance.get('/admin/tenants', query: q),
        ApiClient.instance.get('/admin/users', query: q),
      ]);
      if (!mounted) return;
      setState(() {
        _tenants = res[0]['data'] as List<dynamic>;
        _users = res[1]['data'] as List<dynamic>;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _err = e;
        _loading = false;
      });
    }
  }

  Future<void> _inviteAdmin() async {
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Undang / Provisioning Admin Baru'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Nama Admin')),
            const SizedBox(height: 8),
            TextField(controller: emailCtrl, decoration: const InputDecoration(labelText: 'Email')),
            const SizedBox(height: 8),
            TextField(controller: passCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Password Sementara (min 10)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Buat Admin')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ApiClient.instance.post('/admin/admins/invite', body: {
        'name': nameCtrl.text.trim(),
        'email': emailCtrl.text.trim(),
        'temporary_password': passCtrl.text,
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
        title: const Text('Penghuni & Akun'),
        actions: [
          IconButton(onPressed: _inviteAdmin, icon: const Icon(Icons.person_add_outlined), tooltip: 'Undang Admin'),
        ],
        bottom: TabBar(
          controller: _tab,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white60,
          tabs: const [Tab(text: 'Penghuni'), Tab(text: 'Semua Akun')],
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _searchCtrl,
              onSubmitted: (_) => _load(),
              decoration: InputDecoration(
                hintText: 'Cari nama, email, HP, kamar, atau kode booking...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const LoadingStateView()
                : _err != null
                    ? ErrorStateView(error: _err!, onRetry: _load)
                    : TabBarView(
                        controller: _tab,
                        children: [
                          ListView.builder(
                            padding: const EdgeInsets.all(12),
                            itemCount: _tenants.length,
                            itemBuilder: (_, i) {
                              final t = _tenants[i];
                              return Card(
                                margin: const EdgeInsets.only(bottom: 8),
                                child: ListTile(
                                  title: Text('${t['name']} • Kamar ${t['room_code']}',
                                      style: const TextStyle(fontWeight: FontWeight.w700)),
                                  subtitle: Text(
                                      '${t['booking_code']} • ${t['booking_status']}\nTunggakan: ${Formatters.rupiah(t['unpaid_total'])} (${t['overdue_count']} overdue)'),
                                ),
                              );
                            },
                          ),
                          ListView.builder(
                            padding: const EdgeInsets.all(12),
                            itemCount: _users.length,
                            itemBuilder: (itemCtx, i) {
                              final u = _users[i];
                              final st = u['account_status']?.toString() ?? 'ACTIVE';
                              return Card(
                                margin: const EdgeInsets.only(bottom: 8),
                                child: ListTile(
                                  title: Text('${u['name']} (${u['role']})',
                                      style: const TextStyle(fontWeight: FontWeight.w700)),
                                  subtitle: Text('${u['email']} • ${u['phone'] ?? '-'}'),
                                  trailing: PopupMenuButton<String>(
                                    onSelected: (next) async {
                                      try {
                                        if (next == 'RESET') {
                                          await ApiClient.instance.post('/admin/users/${u['id']}/trigger-password-reset');
                                        } else {
                                          await ApiClient.instance.patch('/admin/users/${u['id']}/status', body: {
                                            'account_status': next,
                                            'reason': 'Diubah Admin melalui aplikasi',
                                          });
                                        }
                                        _load();
                                      } catch (e) {
                                        if (itemCtx.mounted) {
                                          ScaffoldMessenger.of(itemCtx)
                                              .showSnackBar(SnackBar(content: Text(e.toString())));
                                        }
                                      }
                                    },
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(value: 'ACTIVE', child: Text('Aktifkan (ACTIVE)')),
                                      PopupMenuItem(value: 'SUSPENDED', child: Text('Tangguhkan (SUSPENDED)')),
                                      PopupMenuItem(value: 'INACTIVE', child: Text('Nonaktifkan (INACTIVE)')),
                                      PopupMenuItem(value: 'RESET', child: Text('Picu Reset Password')),
                                    ],
                                    child: StatusBadge.forGeneric(st, st),
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
          ),
        ],
      ),
    );
  }
}

class _AdminFacilityReportsPage extends StatefulWidget {
  const _AdminFacilityReportsPage();
  @override
  State<_AdminFacilityReportsPage> createState() => _AdminFacilityReportsPageState();
}

class _AdminFacilityReportsPageState extends State<_AdminFacilityReportsPage> {
  bool _loading = true;
  Object? _err;
  List<dynamic> _reports = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = null;
    });
    try {
      final resp = await ApiClient.instance.get('/admin/reports');
      if (!mounted) return;
      setState(() {
        _reports = resp['data'] as List<dynamic>;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _err = e;
        _loading = false;
      });
    }
  }

  Future<void> _updateReport(Map<String, dynamic> r) async {
    String status = r['status'] ?? 'REPORTED';
    final assignCtrl = TextEditingController(text: r['assigned_to'] ?? '');
    final respCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('Tindak Lanjut ${r['report_code']}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: status,
                items: const [
                  DropdownMenuItem(value: 'REPORTED', child: Text('REPORTED')),
                  DropdownMenuItem(value: 'REVIEWED', child: Text('REVIEWED')),
                  DropdownMenuItem(value: 'PROCESSING', child: Text('PROCESSING')),
                  DropdownMenuItem(value: 'RESOLVED', child: Text('RESOLVED')),
                  DropdownMenuItem(value: 'REJECTED_CLOSED', child: Text('REJECTED_CLOSED')),
                ],
                onChanged: (v) => setD(() => status = v ?? status),
              ),
              const SizedBox(height: 8),
              TextField(controller: assignCtrl, decoration: const InputDecoration(labelText: 'Petugas (Opsional)')),
              const SizedBox(height: 8),
              TextField(controller: respCtrl, decoration: const InputDecoration(labelText: 'Catatan / Respons')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Simpan')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      if (assignCtrl.text.trim().isNotEmpty && assignCtrl.text.trim() != r['assigned_to']) {
        await ApiClient.instance.post('/admin/reports/${r['id']}/assign', body: {
          'assigned_to': assignCtrl.text.trim(),
        });
      }
      await ApiClient.instance.patch('/admin/reports/${r['id']}/status', body: {
        'status': status,
        if (respCtrl.text.trim().isNotEmpty) 'response': respCtrl.text.trim(),
      });
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Antrean Laporan Fasilitas')),
      body: _loading
          ? const LoadingStateView()
          : _err != null
              ? ErrorStateView(error: _err!, onRetry: _load)
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _reports.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final r = _reports[i] as Map<String, dynamic>;
                    return Card(
                      child: ListTile(
                        onTap: () => _updateReport(r),
                        title: Text('${r['report_code']} • ${r['title']}',
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(
                            '${r['reporter_name']} (${r['room_code'] ?? 'Umum'}) • Prioritas: ${r['priority']}\nPetugas: ${r['assigned_to'] ?? '-'}'),
                        trailing: StatusBadge.forGeneric(r['status'], Formatters.reportStatusLabel(r['status'])),
                      ),
                    );
                  },
                ),
    );
  }
}

class _AdminContentPage extends StatefulWidget {
  const _AdminContentPage();
  @override
  State<_AdminContentPage> createState() => _AdminContentPageState();
}

class _AdminContentPageState extends State<_AdminContentPage> with SingleTickerProviderStateMixin {
  late final TabController _tab;
  bool _loading = true;
  List<dynamic> _banners = [];
  List<dynamic> _news = [];
  List<dynamic> _announcements = [];

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 3, vsync: this);
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final res = await Future.wait([
      ApiClient.instance.get('/admin/banners'),
      ApiClient.instance.get('/admin/news'),
      ApiClient.instance.get('/admin/announcements'),
    ]);
    if (!mounted) return;
    setState(() {
      _banners = res[0]['data'] as List<dynamic>;
      _news = res[1]['data'] as List<dynamic>;
      _announcements = res[2]['data'] as List<dynamic>;
      _loading = false;
    });
  }

  Future<void> _createAnnouncement() async {
    final titleCtrl = TextEditingController();
    final contentCtrl = TextEditingController();
    String audience = 'ALL';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Buat Pengumuman Baru'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Judul')),
              const SizedBox(height: 8),
              TextField(controller: contentCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Isi Pengumuman')),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: audience,
                items: const [
                  DropdownMenuItem(value: 'ALL', child: Text('Semua (ALL)')),
                  DropdownMenuItem(value: 'PUBLIC', child: Text('Publik (PUBLIC)')),
                  DropdownMenuItem(value: 'RESIDENTS', child: Text('Penghuni (RESIDENTS)')),
                ],
                onChanged: (v) => setD(() => audience = v ?? 'ALL'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Terbitkan')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await ApiClient.instance.post('/admin/announcements', body: {
      'title': titleCtrl.text.trim(),
      'content': contentCtrl.text.trim(),
      'audience': audience,
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Manajemen Konten'),
        bottom: TabBar(
          controller: _tab,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white60,
          tabs: const [Tab(text: 'Pengumuman'), Tab(text: 'Berita'), Tab(text: 'Banner')],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _createAnnouncement,
        backgroundColor: AuroraTheme.auroraTeal,
        foregroundColor: Colors.white,
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const LoadingStateView()
          : TabBarView(
              controller: _tab,
              children: [
                ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: _announcements.length,
                  itemBuilder: (_, i) {
                    final a = _announcements[i];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        title: Text(a['title'] ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text('${a['audience']} • ${a['status']}\n${a['content']}'),
                      ),
                    );
                  },
                ),
                ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: _news.length,
                  itemBuilder: (_, i) {
                    final n = _news[i];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        title: Text(n['title'] ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text('${n['status']} • ${n['summary']}'),
                      ),
                    );
                  },
                ),
                ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: _banners.length,
                  itemBuilder: (_, i) {
                    final b = _banners[i];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        title: Text(b['title'] ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text('${b['audience']} • ${b['status']}'),
                      ),
                    );
                  },
                ),
              ],
            ),
    );
  }
}

class _AdminExportsPage extends StatefulWidget {
  const _AdminExportsPage();
  @override
  State<_AdminExportsPage> createState() => _AdminExportsPageState();
}

class _AdminExportsPageState extends State<_AdminExportsPage> {
  String _reportType = 'FINANCE';
  String _format = 'CSV';
  bool _exporting = false;
  Map<String, dynamic>? _financeSummary;

  @override
  void initState() {
    super.initState();
    _loadSummary();
  }

  Future<void> _loadSummary() async {
    try {
      final res = await ApiClient.instance.get('/admin/reports/finance');
      if (mounted) setState(() => _financeSummary = res['data'] as Map<String, dynamic>);
    } catch (_) {}
  }

  Future<void> _exportNow() async {
    setState(() => _exporting = true);
    try {
      final resp = await ApiClient.instance.post('/admin/exports', body: {
        'report_type': _reportType,
        'format': _format,
      });
      final exportId = resp['data']['export_id'];
      final bytes = await ApiClient.instance.getBinary('/admin/exports/$exportId');
      final filename = 'aurora_${_reportType.toLowerCase()}_$exportId.${_format.toLowerCase()}';
      final savedLocation = await saveExportBytes(bytes, filename);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ekspor selesai (${resp['data']['row_count']} baris) $savedLocation')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final verified = (_financeSummary?['verified_by_type'] as List<dynamic>?) ?? [];
    return Scaffold(
      appBar: AppBar(title: const Text('Laporan & Ekspor')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Ringkasan Penerimaan Terverifikasi', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  const SizedBox(height: 8),
                  if (verified.isEmpty)
                    const Text('Belum ada transaksi terverifikasi.')
                  else
                    ...verified.map((v) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(v['payment_type'] ?? ''),
                          trailing: Text('${v['tx_count']}x • ${Formatters.rupiah(v['total_amount'])}',
                              style: const TextStyle(fontWeight: FontWeight.w700)),
                        )),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Ekspor Data Terotorisasi', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _reportType,
                    decoration: const InputDecoration(labelText: 'Jenis Laporan'),
                    items: const [
                      DropdownMenuItem(value: 'FINANCE', child: Text('Laporan Keuangan (Verified)')),
                      DropdownMenuItem(value: 'BOOKINGS', child: Text('Laporan Booking')),
                      DropdownMenuItem(value: 'TENANTS', child: Text('Laporan Penghuni')),
                      DropdownMenuItem(value: 'OVERDUE', child: Text('Laporan Tunggakan')),
                      DropdownMenuItem(value: 'OCCUPANCY', child: Text('Laporan Okupansi Kamar')),
                    ],
                    onChanged: (v) => setState(() => _reportType = v ?? 'FINANCE'),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _format,
                    decoration: const InputDecoration(labelText: 'Format File'),
                    items: const [
                      DropdownMenuItem(value: 'CSV', child: Text('CSV')),
                      DropdownMenuItem(value: 'XLSX', child: Text('Excel (XLSX)')),
                      DropdownMenuItem(value: 'PDF', child: Text('PDF Siap Cetak')),
                    ],
                    onChanged: (v) => setState(() => _format = v ?? 'CSV'),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    onPressed: _exporting ? null : _exportNow,
                    icon: const Icon(Icons.download),
                    label: Text(_exporting ? 'Memproses Ekspor...' : 'Unduh Laporan'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AdminPropertySettingsPage extends StatefulWidget {
  const _AdminPropertySettingsPage();
  @override
  State<_AdminPropertySettingsPage> createState() => _AdminPropertySettingsPageState();
}

class _AdminPropertySettingsPageState extends State<_AdminPropertySettingsPage> {
  bool _loading = true;
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _waCtrl = TextEditingController();
  final _bfHoursCtrl = TextEditingController();
  final _frDaysCtrl = TextEditingController();
  final _dueDayCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final resp = await ApiClient.instance.get('/admin/property');
    final p = resp['data'] as Map<String, dynamic>;
    _nameCtrl.text = p['name'] ?? '';
    _phoneCtrl.text = p['phone'] ?? '';
    _waCtrl.text = p['whatsapp'] ?? '';
    _bfHoursCtrl.text = (p['booking_fee_deadline_hours'] ?? 24).toString();
    _frDaysCtrl.text = (p['first_rent_deadline_days'] ?? 3).toString();
    _dueDayCtrl.text = (p['monthly_due_day'] ?? 5).toString();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    try {
      await ApiClient.instance.patch('/admin/property', body: {
        'name': _nameCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
        'whatsapp': _waCtrl.text.trim(),
        'booking_fee_deadline_hours': int.parse(_bfHoursCtrl.text.trim()),
        'first_rent_deadline_days': int.parse(_frDaysCtrl.text.trim()),
        'monthly_due_day': int.parse(_dueDayCtrl.text.trim()),
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pengaturan properti disimpan.')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Pengaturan Properti')),
      body: _loading
          ? const LoadingStateView()
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: 'Nama Properti')),
                const SizedBox(height: 10),
                TextField(controller: _phoneCtrl, decoration: const InputDecoration(labelText: 'Telepon Pengelola')),
                const SizedBox(height: 10),
                TextField(controller: _waCtrl, decoration: const InputDecoration(labelText: 'WhatsApp Pengelola')),
                const SizedBox(height: 10),
                TextField(controller: _bfHoursCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Batas Bayar Booking Fee (Jam)')),
                const SizedBox(height: 10),
                TextField(controller: _frDaysCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Batas Bayar Sewa Awal (Hari)')),
                const SizedBox(height: 10),
                TextField(controller: _dueDayCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Tanggal Jatuh Tempo Bulanan (1-31)')),
                const SizedBox(height: 18),
                ElevatedButton(onPressed: _save, child: const Text('Simpan Pengaturan')),
              ],
            ),
    );
  }
}

class _AdminAuditLogsPage extends StatefulWidget {
  const _AdminAuditLogsPage();
  @override
  State<_AdminAuditLogsPage> createState() => _AdminAuditLogsPageState();
}

class _AdminAuditLogsPageState extends State<_AdminAuditLogsPage> {
  bool _loading = true;
  List<dynamic> _logs = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final resp = await ApiClient.instance.get('/admin/audit-logs');
    if (mounted) {
      setState(() {
        _logs = resp['data'] as List<dynamic>;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Audit Log Admin')),
      body: _loading
          ? const LoadingStateView()
          : ListView.separated(
              padding: const EdgeInsets.all(14),
              itemCount: _logs.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final l = _logs[i];
                return Card(
                  child: ListTile(
                    title: Text('${l['action']} • ${l['resource_type']} #${l['resource_id'] ?? '-'}',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${l['actor_name']} • ${Formatters.dateTimeWib(l['created_at'])}${l['reason'] != null ? '\nAlasan: ${l['reason']}' : ''}'),
                  ),
                );
              },
            ),
    );
  }
}
