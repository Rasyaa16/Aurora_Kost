import 'package:flutter/material.dart';
import '../../core/api_client.dart';
import '../../core/auth_state.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../widgets/room_photo_viewer.dart';
import '../../widgets/state_views.dart';
import '../user/booking_create_screen.dart';

class RoomDetailScreen extends StatefulWidget {
  final int roomId;
  final VoidCallback onRequireAuth;

  const RoomDetailScreen({
    super.key,
    required this.roomId,
    required this.onRequireAuth,
  });

  @override
  State<RoomDetailScreen> createState() => _RoomDetailScreenState();
}

class _RoomDetailScreenState extends State<RoomDetailScreen> {
  bool _loading = true;
  Object? _error;
  Map<String, dynamic>? _room;
  int _photoIndex = 0;
  final PageController _pageCtrl = PageController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final resp = await ApiClient.instance.get('/public/rooms/${widget.roomId}');
      if (!mounted) return;
      setState(() {
        _room = resp['data'] as Map<String, dynamic>;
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

  Future<void> _handleBookPressed() async {
    final auth = AuthScope.of(context);
    if (_room == null) return;
    if (auth.isGuest) {
      auth.pendingRoomBookingId = widget.roomId;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Silakan login atau daftar terlebih dahulu untuk melakukan booking.'),
        ),
      );
      Navigator.of(context).pop();
      widget.onRequireAuth();
      return;
    }
    if (auth.isAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Akun Admin tidak melakukan booking kamar.')),
      );
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BookingCreateScreen(room: _room!),
      ),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final auth = AuthScope.of(context);
    final images = (_room?['images'] as List<dynamic>?) ?? [];
    final amenities = (_room?['amenities'] as List<dynamic>?) ?? [];
    final rules = _room?['rules_and_deadlines'] as Map<String, dynamic>?;
    final isAvailable = _room?['status'] == 'AVAILABLE';

    return Scaffold(
      appBar: AppBar(title: Text(_room?['room_code'] ?? 'Detail Kamar')),
      body: _loading
          ? const LoadingStateView()
          : _error != null
              ? ErrorStateView(error: _error!, onRetry: _load)
              : ListView(
                  padding: const EdgeInsets.only(bottom: 100),
                  children: [
                    // Gallery (uncropped preview + tap to open full-screen zoom viewer)
                    SizedBox(
                      height: 260,
                      child: images.isEmpty
                          ? Container(
                              color: AuroraTheme.indigo.withValues(alpha: 0.12),
                              child: const Center(child: Icon(Icons.bed, size: 64, color: AuroraTheme.indigo)),
                            )
                          : Container(
                              color: AuroraTheme.midnight,
                              child: Stack(
                                children: [
                                  PageView.builder(
                                    controller: _pageCtrl,
                                    itemCount: images.length,
                                    onPageChanged: (i) => setState(() => _photoIndex = i),
                                    itemBuilder: (_, i) => MouseRegion(
                                      cursor: SystemMouseCursors.click,
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () => RoomPhotoViewerDialog.show(
                                          context,
                                          images: images,
                                          initialIndex: i,
                                          title: (_room?['title'] as String?) ??
                                              (_room?['room_code'] as String?) ??
                                              'Foto Kamar',
                                        ),
                                        child: Image.network(
                                          ApiClient.instance.resolveUrl(images[i]['url']),
                                          key: ValueKey(images[i]['url']),
                                          fit: BoxFit.contain,
                                          errorBuilder: (_, _, _) => Container(color: Colors.grey.shade200),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: 10,
                                    right: 12,
                                    child: GestureDetector(
                                      onTap: () => RoomPhotoViewerDialog.show(
                                        context,
                                        images: images,
                                        initialIndex: _photoIndex,
                                        title: (_room?['title'] as String?) ??
                                            (_room?['room_code'] as String?) ??
                                            'Foto Kamar',
                                      ),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                        decoration: BoxDecoration(
                                          color: Colors.black54,
                                          borderRadius: BorderRadius.circular(14),
                                        ),
                                        child: const Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.zoom_in, color: Colors.white, size: 15),
                                            SizedBox(width: 4),
                                            Text('Perbesar', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (images.length > 1) ...[
                                    Positioned(
                                      left: 8,
                                      top: 0,
                                      bottom: 0,
                                      child: Center(
                                        child: CircleAvatar(
                                          radius: 16,
                                          backgroundColor: Colors.black45,
                                          child: IconButton(
                                            padding: EdgeInsets.zero,
                                            iconSize: 20,
                                            color: Colors.white,
                                            icon: const Icon(Icons.chevron_left),
                                            onPressed: _photoIndex > 0
                                                ? () => _pageCtrl.animateToPage(
                                                      _photoIndex - 1,
                                                      duration: const Duration(milliseconds: 220),
                                                      curve: Curves.easeOut,
                                                    )
                                                : null,
                                          ),
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      right: 8,
                                      top: 0,
                                      bottom: 0,
                                      child: Center(
                                        child: CircleAvatar(
                                          radius: 16,
                                          backgroundColor: Colors.black45,
                                          child: IconButton(
                                            padding: EdgeInsets.zero,
                                            iconSize: 20,
                                            color: Colors.white,
                                            icon: const Icon(Icons.chevron_right),
                                            onPressed: _photoIndex < images.length - 1
                                                ? () => _pageCtrl.animateToPage(
                                                      _photoIndex + 1,
                                                      duration: const Duration(milliseconds: 220),
                                                      curve: Curves.easeOut,
                                                    )
                                                : null,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                  if (((images[_photoIndex]['alt_text'] as String?) ?? '').trim().isNotEmpty)
                                    Positioned(
                                      bottom: 10,
                                      left: 12,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: Colors.black54,
                                          borderRadius: BorderRadius.circular(14),
                                        ),
                                        child: Text(
                                          images[_photoIndex]['alt_text'].toString(),
                                          style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                                        ),
                                      ),
                                    ),
                                  Positioned(
                                    bottom: 10,
                                    right: 12,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: Colors.black54,
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      child: Text(
                                        '${_photoIndex + 1}/${images.length}',
                                        style: const TextStyle(color: Colors.white, fontSize: 12),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                    ),

                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                _room!['room_type']?['name'] ?? '',
                                style: const TextStyle(
                                  color: AuroraTheme.auroraTeal,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              StatusBadge.forRoom(_room!['status'] ?? 'AVAILABLE'),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _room!['title'] ?? '',
                            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 12,
                            children: [
                              _specChip(Icons.layers_outlined, 'Lantai ${_room!['floor']}'),
                              _specChip(Icons.square_foot, (_room!['size_label'] as String?) ?? '${_room!['size_m2']} m²'),
                              _specChip(Icons.people_outline, 'Maks ${_room!['max_occupancy']} org'),
                            ],
                          ),
                          const SizedBox(height: 16),

                          // Cost Transparency Card (BR-PAY-02/03)
                          Card(
                            color: AuroraTheme.midnight,
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Rincian Biaya Transparan',
                                    style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 8),
                                  _priceRow(
                                    'Sewa Bulanan',
                                    '${Formatters.rupiah(_room!['monthly_price'])} / bln',
                                    highlight: true,
                                  ),
                                  const SizedBox(height: 6),
                                  _priceRow(
                                    'Booking Fee (Terpisah)',
                                    Formatters.rupiah(_room!['booking_fee']),
                                  ),
                                  const Divider(color: Colors.white24, height: 18),
                                  _priceRow(
                                    'Total Sebelum Check-in',
                                    Formatters.rupiah(_room!['total_before_checkin']),
                                    bold: true,
                                  ),
                                  const SizedBox(height: 6),
                                  const Text(
                                    'Catatan: Booking fee mengunci kamar dan tidak mengurangi sewa bulan pertama.',
                                    style: TextStyle(color: Colors.white70, fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 18),

                          const Text('Deskripsi Kamar', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 6),
                          Builder(builder: (_) {
                            final desc = ((_room!['description'] as String?) ?? '').trim();
                            return Text(
                              desc.isEmpty ? 'Belum tersedia.' : desc,
                              style: TextStyle(
                                height: 1.5,
                                color: desc.isEmpty ? AuroraTheme.textSecondary : AuroraTheme.textPrimary,
                              ),
                            );
                          }),
                          const SizedBox(height: 18),

                          const Text('Fasilitas Kamar & Kost', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: amenities
                                .map((a) => Chip(
                                      avatar: const Icon(Icons.check_circle, size: 16, color: AuroraTheme.auroraTeal),
                                      label: Text(a['name'] ?? ''),
                                    ))
                                .toList(),
                          ),
                          const SizedBox(height: 18),

                          const Text('Aturan Kamar', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 6),
                          Text(_room!['house_rules'] ?? '-', style: const TextStyle(height: 1.5)),
                          const SizedBox(height: 18),

                          if (rules != null)
                            Card(
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Kebijakan Booking, Pembatalan & Tenggat',
                                      style: TextStyle(fontWeight: FontWeight.w800),
                                    ),
                                    const SizedBox(height: 8),
                                    Text('• Batas bayar booking fee: ${rules['booking_fee_deadline_hours']} jam'),
                                    Text('• Batas bayar sewa bulan pertama: ${rules['first_rent_deadline_days']} hari'),
                                    Text('• Masa tenggang unggah ulang bukti ditolak: ${rules['rejection_grace_hours']} jam'),
                                    Text('• Jatuh tempo bulanan: Tanggal ${rules['monthly_due_day']}'),
                                    const SizedBox(height: 8),
                                    Text(rules['booking_policy'] ?? '', style: const TextStyle(fontSize: 12, color: AuroraTheme.textSecondary)),
                                    const SizedBox(height: 6),
                                    Text(rules['cancellation_policy'] ?? '', style: const TextStyle(fontSize: 12, color: AuroraTheme.textSecondary)),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
      bottomNavigationBar: _room == null
          ? null
          : SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: AuroraTheme.border)),
                ),
                child: ElevatedButton(
                  onPressed: isAvailable && !auth.isAdmin ? _handleBookPressed : null,
                  child: Text(
                    !isAvailable
                        ? 'Kamar ${Formatters.roomStatusLabel(_room!['status'] ?? '')}'
                        : auth.isGuest
                            ? 'Booking Sekarang (Login/Daftar)'
                            : 'Booking Sekarang',
                  ),
                ),
              ),
            ),
    );
  }

  Widget _specChip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AuroraTheme.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: AuroraTheme.indigo),
          const SizedBox(width: 5),
          Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Widget _priceRow(String label, String value, {bool highlight = false, bool bold = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 13)),
        Text(
          value,
          style: TextStyle(
            color: highlight ? AuroraTheme.auroraGold : Colors.white,
            fontWeight: (bold || highlight) ? FontWeight.w800 : FontWeight.w600,
            fontSize: (bold || highlight) ? 15 : 13,
          ),
        ),
      ],
    );
  }
}
