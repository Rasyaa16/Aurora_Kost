import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/api_client.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../widgets/room_photo_viewer.dart';
import '../../widgets/state_views.dart';

class AdminRoomsScreen extends StatefulWidget {
  const AdminRoomsScreen({super.key});

  @override
  State<AdminRoomsScreen> createState() => _AdminRoomsScreenState();
}

class _AdminRoomsScreenState extends State<AdminRoomsScreen> {
  bool _loading = true;
  Object? _error;
  List<dynamic> _rooms = [];
  List<dynamic> _types = [];
  List<dynamic> _amenities = [];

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
        ApiClient.instance.get('/admin/rooms'),
        ApiClient.instance.get('/admin/room-types'),
        ApiClient.instance.get('/admin/amenities'),
      ]);
      if (!mounted) return;
      setState(() {
        _rooms = res[0]['data'] as List<dynamic>;
        _types = res[1]['data'] as List<dynamic>;
        _amenities = res[2]['data'] as List<dynamic>;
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

  Future<void> _openRoomForm([Map<String, dynamic>? existing]) async {
    final isEdit = existing != null;
    final codeCtrl = TextEditingController(text: existing?['room_code'] ?? '');
    final titleCtrl = TextEditingController(text: existing?['title'] ?? '');
    final floorCtrl = TextEditingController(text: (existing?['floor'] ?? 1).toString());
    final sizeCtrl = TextEditingController(text: (existing?['size_m2'] ?? 12).toString());
    final sizeLabelCtrl = TextEditingController(text: existing?['size_label'] ?? '');
    final priceCtrl = TextEditingController(text: (existing?['monthly_price'] ?? 1000000).toString());
    final feeCtrl = TextEditingController(text: (existing?['booking_fee'] ?? 100000).toString());
    final descCtrl = TextEditingController(text: existing?['description'] ?? '');
    final reasonCtrl = TextEditingController();

    int typeId = (existing?['room_type_id'] as num?)?.toInt() ??
        (_types.isNotEmpty ? (_types.first['id'] as num).toInt() : 1);
    String status = existing?['status'] ?? 'AVAILABLE';
    bool isFeatured = existing?['is_featured'] == true;
    bool isPublished = existing?['is_published'] ?? true;
    final selectedAmenities = <int>{};

    if (isEdit) {
      try {
        final detail = await ApiClient.instance.get('/admin/rooms/${existing['id']}');
        for (final a in (detail['data']['amenities'] as List<dynamic>? ?? [])) {
          selectedAmenities.add((a['id'] as num).toInt());
        }
      } catch (_) {}
    }

    if (!mounted) return;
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
                Text(isEdit ? 'Edit Kamar ${existing['room_code']}' : 'Tambah Kamar Baru',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                TextField(controller: codeCtrl, decoration: const InputDecoration(labelText: 'Kode/Nomor Kamar')),
                const SizedBox(height: 10),
                TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Nama Kamar')),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  initialValue: typeId,
                  decoration: const InputDecoration(labelText: 'Tipe Kamar'),
                  items: _types
                      .map((t) => DropdownMenuItem(value: (t['id'] as num).toInt(), child: Text(t['name'] ?? '')))
                      .toList(),
                  onChanged: (v) => setModal(() => typeId = v ?? typeId),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: floorCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Lantai'))),
                    const SizedBox(width: 10),
                    Expanded(child: TextField(controller: sizeCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Luas (m²)'))),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: sizeLabelCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Label Ukuran (opsional)',
                    hintText: 'Contoh: 2,5 m² atau 2,5 m × 8 m',
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: priceCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Harga/Bulan (Rp)'))),
                    const SizedBox(width: 10),
                    Expanded(child: TextField(controller: feeCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Booking Fee (Rp)'))),
                  ],
                ),
                if (isEdit) ...[
                  const SizedBox(height: 10),
                  TextField(controller: reasonCtrl, decoration: const InputDecoration(labelText: 'Catatan Perubahan Harga (jika berubah)')),
                ],
                const SizedBox(height: 10),
                if (!['RESERVED', 'OCCUPIED'].contains(status))
                  DropdownButtonFormField<String>(
                    initialValue: status,
                    decoration: const InputDecoration(labelText: 'Status Kamar'),
                    items: const [
                      DropdownMenuItem(value: 'AVAILABLE', child: Text('AVAILABLE (Tersedia)')),
                      DropdownMenuItem(value: 'MAINTENANCE', child: Text('MAINTENANCE (Perawatan)')),
                    ],
                    onChanged: (v) => setModal(() => status = v ?? 'AVAILABLE'),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text('Status terkunci oleh booking aktif: $status',
                        style: const TextStyle(color: AuroraTheme.warning, fontWeight: FontWeight.w700)),
                  ),
                const SizedBox(height: 8),
                TextField(controller: descCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Deskripsi')),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: isFeatured,
                  onChanged: (v) => setModal(() => isFeatured = v),
                  title: const Text('Kamar Unggulan'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: isPublished,
                  onChanged: (v) => setModal(() => isPublished = v),
                  title: const Text('Publikasikan ke Guest/User'),
                ),
                const Text('Fasilitas:', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: _amenities.map((a) {
                    final id = (a['id'] as num).toInt();
                    return FilterChip(
                      label: Text(a['name'] ?? '', style: const TextStyle(fontSize: 12)),
                      selected: selectedAmenities.contains(id),
                      onSelected: (v) => setModal(() {
                        if (v) {
                          selectedAmenities.add(id);
                        } else {
                          selectedAmenities.remove(id);
                        }
                      }),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),
                ElevatedButton(
                  onPressed: () async {
                    try {
                      final payload = {
                        'room_type_id': typeId,
                        'room_code': codeCtrl.text.trim(),
                        'title': titleCtrl.text.trim(),
                        'floor': int.tryParse(floorCtrl.text.trim()) ?? 1,
                        'size_m2': double.tryParse(sizeCtrl.text.trim()) ?? 12,
                        'size_label': sizeLabelCtrl.text.trim().isEmpty ? null : sizeLabelCtrl.text.trim(),
                        'monthly_price': double.tryParse(priceCtrl.text.trim()) ?? 1000000,
                        'booking_fee': double.tryParse(feeCtrl.text.trim()) ?? 0,
                        'description': descCtrl.text.trim(),
                        'is_featured': isFeatured,
                        'is_published': isPublished,
                        'amenity_ids': selectedAmenities.toList(),
                        if (!['RESERVED', 'OCCUPIED'].contains(status)) 'status': status,
                        if (isEdit && reasonCtrl.text.trim().isNotEmpty)
                          'price_change_reason': reasonCtrl.text.trim(),
                      };
                      if (isEdit) {
                        await ApiClient.instance.patch('/admin/rooms/${existing['id']}', body: payload);
                      } else {
                        await ApiClient.instance.post('/admin/rooms', body: payload);
                      }
                      if (ctx.mounted) Navigator.pop(ctx);
                      _load();
                    } catch (e) {
                      if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                    }
                  },
                  child: Text(isEdit ? 'Simpan Perubahan' : 'Simpan Kamar'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _uploadRoomPhoto(int roomId) async {
    final label = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Pilih Label Foto'),
        children: [
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'Depan'), child: const Text('Depan (Foto 1 / Sampul)')),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'Isi Kamar'), child: const Text('Isi Kamar (Foto 2)')),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, ''), child: const Text('Tanpa Label')),
        ],
      ),
    );
    if (label == null) return;
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    try {
      await ApiClient.instance.postMultipart(
        '/admin/rooms/$roomId/images',
        fields: {
          'is_cover': label == 'Depan' ? 'true' : 'false',
          if (label.isNotEmpty) 'alt_text': label,
        },
        fileField: 'image',
        fileBytes: bytes,
        fileName: file.name,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Foto kamar berhasil diunggah!')));
        _load();
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _showPriceHistory() async {
    try {
      final resp = await ApiClient.instance.get('/admin/room-price-histories');
      final list = resp['data'] as List<dynamic>;
      if (!mounted) return;
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (ctx) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.65,
          builder: (_, ctrl) => ListView(
            controller: ctrl,
            padding: const EdgeInsets.all(20),
            children: [
              const Text('Riwayat Perubahan Harga Kamar', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              if (list.isEmpty)
                const Text('Belum ada riwayat perubahan harga.')
              else
                ...list.map((h) => Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        title: Text('${h['room_code']} • ${h['changed_by_name']}',
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(
                          'Harga: ${Formatters.rupiah(h['old_monthly_price'])} -> ${Formatters.rupiah(h['new_monthly_price'])}\nBooking Fee: ${Formatters.rupiah(h['old_booking_fee'])} -> ${Formatters.rupiah(h['new_booking_fee'])}\n${h['reason'] ?? ''}',
                        ),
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
      appBar: AppBar(
        title: const Text('Manajemen Kamar'),
        actions: [
          IconButton(
            onPressed: _showPriceHistory,
            icon: const Icon(Icons.price_change_outlined),
            tooltip: 'Riwayat Harga',
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openRoomForm(),
        backgroundColor: AuroraTheme.auroraTeal,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('Tambah Kamar'),
      ),
      body: _loading
          ? const LoadingStateView()
          : _error != null
              ? ErrorStateView(error: _error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
                    itemCount: _rooms.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (ctx, i) {
                      final r = _rooms[i] as Map<String, dynamic>;
                      final id = (r['id'] as num).toInt();
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () => RoomPhotoViewerDialog.showForRoom(
                                        context,
                                        roomId: id,
                                        title: (r['title'] as String?) ?? (r['room_code'] as String?) ?? 'Foto Kamar',
                                        fallbackImageUrl: r['cover_image_url'] as String?,
                                        isAdmin: true,
                                      ),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: r['cover_image_url'] != null
                                            ? Image.network(
                                                ApiClient.instance.resolveUrl(r['cover_image_url']),
                                                width: 54,
                                                height: 54,
                                                fit: BoxFit.cover,
                                                errorBuilder: (_, _, _) => Container(
                                                  width: 54,
                                                  height: 54,
                                                  color: AuroraTheme.indigo.withValues(alpha: 0.12),
                                                  child: const Icon(Icons.bed, color: AuroraTheme.indigo),
                                                ),
                                              )
                                            : Container(
                                                width: 54,
                                                height: 54,
                                                color: AuroraTheme.indigo.withValues(alpha: 0.12),
                                                child: const Icon(Icons.bed, color: AuroraTheme.indigo),
                                              ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text('${r['room_code']} • ${r['room_type_name']}',
                                                style: const TextStyle(fontWeight: FontWeight.w800, color: AuroraTheme.indigo)),
                                            StatusBadge.forRoom(r['status'] ?? 'AVAILABLE'),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(r['title'] ?? '', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                                        Text(
                                          '${Formatters.rupiah(r['monthly_price'])}/bln • Fee: ${Formatters.rupiah(r['booking_fee'])} • Lt.${r['floor']} • ${r['size_label'] ?? '${r['size_m2']} m²'}',
                                          style: const TextStyle(color: AuroraTheme.textSecondary, fontSize: 12),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  TextButton.icon(
                                    onPressed: () => _openRoomForm(r),
                                    icon: const Icon(Icons.edit, size: 16),
                                    label: const Text('Ubah'),
                                  ),
                                  TextButton.icon(
                                    onPressed: () => _uploadRoomPhoto(id),
                                    icon: const Icon(Icons.add_a_photo_outlined, size: 16),
                                    label: const Text('Foto'),
                                  ),
                                  TextButton.icon(
                                    onPressed: () async {
                                      try {
                                        final resp = await ApiClient.instance.delete('/admin/rooms/$id');
                                        if (ctx.mounted) {
                                          ScaffoldMessenger.of(ctx).showSnackBar(
                                            SnackBar(content: Text('Kamar ${resp['data']['action']}')),
                                          );
                                          _load();
                                        }
                                      } catch (e) {
                                        if (ctx.mounted) {
                                          ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString())));
                                        }
                                      }
                                    },
                                    icon: const Icon(Icons.archive_outlined, size: 16, color: AuroraTheme.danger),
                                    label: const Text('Arsip/Hapus', style: TextStyle(color: AuroraTheme.danger)),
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
    );
  }
}
