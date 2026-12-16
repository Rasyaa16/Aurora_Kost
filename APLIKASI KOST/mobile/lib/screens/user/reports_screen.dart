import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/api_client.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../widgets/private_image_dialog.dart';
import '../../widgets/state_views.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  bool _loading = true;
  Object? _error;
  List<dynamic> _reports = [];

  static const _categories = [
    ('AC', 'AC / Pendingin'),
    ('LISTRIK', 'Listrik & Lampu'),
    ('AIR_PLUMBING', 'Air & Plumbing'),
    ('FURNITUR', 'Furnitur & Kunci'),
    ('INTERNET', 'Wi-Fi / Internet'),
    ('KEBERSIHAN', 'Kebersihan'),
    ('KEAMANAN', 'Keamanan'),
    ('AREA_UMUM', 'Area Umum'),
    ('LAINNYA', 'Lainnya'),
  ];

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
      final resp = await ApiClient.instance.get('/reports');
      if (!mounted) return;
      setState(() {
        _reports = resp['data'] as List<dynamic>;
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

  Future<void> _openCreateModal() async {
    String category = 'AC';
    String priority = 'MEDIUM';
    bool isCommonArea = false;
    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    Uint8List? photoBytes;
    String? photoName;
    bool submitting = false;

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
                const Text('Buat Laporan Fasilitas', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: category,
                  decoration: const InputDecoration(labelText: 'Kategori Masalah'),
                  items: _categories
                      .map((c) => DropdownMenuItem(value: c.$1, child: Text(c.$2)))
                      .toList(),
                  onChanged: (v) => setModal(() => category = v ?? 'AC'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: priority,
                  decoration: const InputDecoration(labelText: 'Prioritas'),
                  items: const [
                    DropdownMenuItem(value: 'LOW', child: Text('Rendah (LOW)')),
                    DropdownMenuItem(value: 'MEDIUM', child: Text('Sedang (MEDIUM)')),
                    DropdownMenuItem(value: 'HIGH', child: Text('Tinggi (HIGH)')),
                    DropdownMenuItem(value: 'URGENT', child: Text('Darurat (URGENT)')),
                  ],
                  onChanged: (v) => setModal(() => priority = v ?? 'MEDIUM'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: isCommonArea,
                  onChanged: (v) => setModal(() => isCommonArea = v),
                  title: const Text('Area Umum (bukan kamar pribadi)', style: TextStyle(fontSize: 13)),
                ),
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(labelText: 'Judul Laporan'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: descCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Deskripsi Kerusakan (min 10 karakter)'),
                ),
                const SizedBox(height: 10),
                if (photoBytes != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(photoBytes!, height: 130, width: double.infinity, fit: BoxFit.cover),
                  ),
                  const SizedBox(height: 8),
                ],
                OutlinedButton.icon(
                  onPressed: () async {
                    final f = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85);
                    if (f == null) return;
                    final b = await f.readAsBytes();
                    if (b.length > 5 * 1024 * 1024) {
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Maksimal 5 MB.')));
                      }
                      return;
                    }
                    setModal(() {
                      photoBytes = b;
                      photoName = f.name;
                    });
                  },
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: Text(photoBytes == null ? 'Lampirkan Foto (Opsional)' : 'Ganti Foto'),
                ),
                const SizedBox(height: 14),
                ElevatedButton(
                  onPressed: submitting
                      ? null
                      : () async {
                          if (titleCtrl.text.trim().length < 4 || descCtrl.text.trim().length < 10) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(content: Text('Judul dan deskripsi wajib diisi lengkap.')),
                            );
                            return;
                          }
                          setModal(() => submitting = true);
                          try {
                            await ApiClient.instance.postMultipart(
                              '/reports',
                              fields: {
                                'category': category,
                                'priority': priority,
                                'title': titleCtrl.text.trim(),
                                'description': descCtrl.text.trim(),
                                'is_common_area': isCommonArea.toString(),
                              },
                              fileField: 'photo',
                              fileBytes: photoBytes,
                              fileName: photoName,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Laporan fasilitas berhasil dikirim!')),
                              );
                              _load();
                            }
                          } catch (e) {
                            setModal(() => submitting = false);
                            if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                          }
                        },
                  child: submitting
                      ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(color: Colors.white))
                      : const Text('Kirim Laporan'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showReportDetail(int reportId) async {
    try {
      final resp = await ApiClient.instance.get('/reports/$reportId');
      final rep = resp['data'] as Map<String, dynamic>;
      final history = (rep['history'] as List<dynamic>?) ?? [];
      final atts = (rep['attachments'] as List<dynamic>?) ?? [];
      if (!mounted) return;
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (ctx) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          builder: (_, ctrl) => ListView(
            controller: ctrl,
            padding: const EdgeInsets.all(20),
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(rep['report_code'] ?? '', style: const TextStyle(fontWeight: FontWeight.w800)),
                  StatusBadge.forGeneric(rep['status'], Formatters.reportStatusLabel(rep['status'])),
                ],
              ),
              const SizedBox(height: 8),
              Text(rep['title'] ?? '', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text('Kategori: ${rep['category']} • Prioritas: ${rep['priority']} • Kamar: ${rep['room_code'] ?? 'Area Umum'}',
                  style: const TextStyle(fontSize: 12, color: AuroraTheme.textSecondary)),
              const SizedBox(height: 10),
              Text(rep['description'] ?? ''),
              if (rep['assigned_to'] != null) ...[
                const SizedBox(height: 10),
                Text('Petugas Penanganan: ${rep['assigned_to']}',
                    style: const TextStyle(fontWeight: FontWeight.w700, color: AuroraTheme.auroraTeal)),
              ],
              if (atts.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: atts
                      .map((a) => OutlinedButton.icon(
                            onPressed: () => PrivateImageDialog.show(
                              ctx,
                              endpoint: a['url'],
                              title: 'Lampiran Laporan',
                            ),
                            icon: const Icon(Icons.photo),
                            label: const Text('Lihat Foto Lampiran'),
                          ))
                      .toList(),
                ),
              ],
              const Divider(height: 24),
              const Text('Riwayat Tindak Lanjut', style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              ...history.map((h) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${Formatters.reportStatusLabel(h['to_status'] ?? '')} • ${h['changed_by_name'] ?? ''}',
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                        ),
                        if (h['response'] != null) Text(h['response'], style: const TextStyle(fontSize: 13)),
                        Text(Formatters.dateTimeWib(h['created_at']),
                            style: const TextStyle(fontSize: 11, color: AuroraTheme.textSecondary)),
                      ],
                    ),
                  )),
            ],
          ),
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Laporan Fasilitas')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openCreateModal,
        backgroundColor: AuroraTheme.auroraTeal,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('Buat Laporan'),
      ),
      body: _loading
          ? const LoadingStateView()
          : _error != null
              ? ErrorStateView(error: _error!, onRetry: _load)
              : _reports.isEmpty
                  ? const EmptyStateView(
                      icon: Icons.build_circle_outlined,
                      title: 'Belum Ada Laporan Fasilitas',
                      subtitle: 'Penghuni aktif dapat melaporkan kerusakan fasilitas kamar atau area umum di sini.',
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
                        itemCount: _reports.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (ctx, i) {
                          final r = _reports[i] as Map<String, dynamic>;
                          return Card(
                            child: ListTile(
                              onTap: () => _showReportDetail((r['id'] as num).toInt()),
                              title: Text(r['title'] ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text(
                                '${r['report_code']} • ${r['category']} • ${r['room_code'] ?? 'Area Umum'}\n${r['resolution_note'] ?? r['description']}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: StatusBadge.forGeneric(
                                r['status'],
                                Formatters.reportStatusLabel(r['status']),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
    );
  }
}
