import 'dart:math';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../core/api_client.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import 'booking_detail_screen.dart';

class BookingCreateScreen extends StatefulWidget {
  final Map<String, dynamic> room;
  const BookingCreateScreen({super.key, required this.room});

  @override
  State<BookingCreateScreen> createState() => _BookingCreateScreenState();
}

class _BookingCreateScreenState extends State<BookingCreateScreen> {
  DateTime _checkinDate = DateTime.now();
  int _durationMonths = 3;
  bool _acceptPolicy = false;
  bool _submitting = false;
  late final String _idempotencyKey;

  @override
  void initState() {
    super.initState();
    _idempotencyKey =
        'bk-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(999999)}';
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _checkinDate,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 180)),
    );
    if (picked != null) {
      setState(() => _checkinDate = picked);
    }
  }

  Future<void> _submitBooking() async {
    if (!_acceptPolicy) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Harap centang persetujuan kebijakan booking & pembatalan.')),
      );
      return;
    }

    final monthlyPrice = (widget.room['monthly_price'] as num).toDouble();
    final bookingFee = (widget.room['booking_fee'] as num).toDouble();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Konfirmasi Pemesanan Kamar'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Kamar: ${widget.room['room_code']} - ${widget.room['title']}'),
            Text('Tanggal Masuk: ${DateFormat('dd MMM yyyy', 'id_ID').format(_checkinDate)}'),
            Text('Durasi Sewa: $_durationMonths bulan'),
            const Divider(height: 18),
            Text('Booking Fee: ${Formatters.rupiah(bookingFee)}'),
            Text('Sewa Bulan ke-1: ${Formatters.rupiah(monthlyPrice)}'),
            const SizedBox(height: 6),
            Text(
              'Total sebelum check-in: ${Formatters.rupiah(bookingFee + monthlyPrice)}',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            const Text(
              'Kamar akan langsung dikunci untuk Anda setelah konfirmasi.',
              style: TextStyle(fontSize: 12, color: AuroraTheme.textSecondary),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Konfirmasi Booking')),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _submitting = true);
    try {
      final resp = await ApiClient.instance.post(
        '/bookings',
        headers: {'Idempotency-Key': _idempotencyKey},
        body: {
          'room_id': (widget.room['id'] as num).toInt(),
          'checkin_date': DateFormat('yyyy-MM-dd').format(_checkinDate),
          'duration_months': _durationMonths,
          'accept_policies': true,
          'idempotency_key': _idempotencyKey,
        },
      );
      final bookingId = (resp['data']['id'] as num).toInt();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Booking berhasil dibuat! Lanjutkan pembayaran sesuai tenggat.')),
      );
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => BookingDetailScreen(bookingId: bookingId)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final monthlyPrice = (widget.room['monthly_price'] as num).toDouble();
    final bookingFee = (widget.room['booking_fee'] as num).toDouble();
    final rules = widget.room['rules_and_deadlines'] as Map<String, dynamic>?;
    final minMonths = (rules?['min_duration_months'] as num?)?.toInt() ?? 1;
    final maxMonths = (rules?['max_duration_months'] as num?)?.toInt() ?? 24;

    return Scaffold(
      appBar: AppBar(title: const Text('Buat Booking Kamar')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: const CircleAvatar(
                backgroundColor: AuroraTheme.midnight,
                child: Icon(Icons.meeting_room, color: Colors.white),
              ),
              title: Text(widget.room['title'] ?? '', style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text('${widget.room['room_code']} • ${Formatters.rupiah(monthlyPrice)}/bln'),
            ),
          ),
          const SizedBox(height: 16),

          const Text('Tanggal Mulai Menghuni (Check-in)', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          InkWell(
            onTap: _pickDate,
            child: InputDecorator(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.calendar_today_outlined),
                suffixIcon: Icon(Icons.edit_calendar),
              ),
              child: Text(DateFormat('EEEE, dd MMMM yyyy', 'id_ID').format(_checkinDate)),
            ),
          ),
          const SizedBox(height: 16),

          Text('Durasi Sewa: $_durationMonths Bulan', style: const TextStyle(fontWeight: FontWeight.w700)),
          Slider(
            value: _durationMonths.toDouble(),
            min: minMonths.toDouble(),
            max: maxMonths.toDouble(),
            divisions: (maxMonths - minMonths).clamp(1, 24),
            label: '$_durationMonths bulan',
            activeColor: AuroraTheme.auroraTeal,
            onChanged: (v) => setState(() => _durationMonths = v.round()),
          ),
          const SizedBox(height: 12),

          Card(
            color: AuroraTheme.midnight,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Ringkasan Biaya', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
                  _row('1. Booking Fee (Mengunci Kamar)', Formatters.rupiah(bookingFee)),
                  const SizedBox(height: 6),
                  _row('2. Sewa Bulan Pertama (Penuh)', Formatters.rupiah(monthlyPrice)),
                  const Divider(color: Colors.white24, height: 18),
                  _row('Total Sebelum Check-in', Formatters.rupiah(bookingFee + monthlyPrice), bold: true),
                  if (_durationMonths > 1) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Tagihan bulan ke-2 s/d ke-$_durationMonths (@ ${Formatters.rupiah(monthlyPrice)}/bln) akan diterbitkan saat check-in.',
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          if (rules != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Ringkasan Kebijakan', style: TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(rules['booking_policy'] ?? '', style: const TextStyle(fontSize: 12)),
                    const SizedBox(height: 6),
                    Text(rules['cancellation_policy'] ?? '', style: const TextStyle(fontSize: 12)),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 10),

          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _acceptPolicy,
            onChanged: (v) => setState(() => _acceptPolicy = v ?? false),
            title: const Text(
              'Saya memahami bahwa booking fee terpisah dari sewa bulan pertama, serta menyetujui syarat booking dan kebijakan pembatalan/refund.',
              style: TextStyle(fontSize: 12),
            ),
          ),
          const SizedBox(height: 16),

          ElevatedButton(
            onPressed: _submitting ? null : _submitBooking,
            child: _submitting
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Text('Konfirmasi & Kunci Kamar'),
          ),
        ],
      ),
    );
  }

  Widget _row(String label, String val, {bool bold = false}) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 13)),
          Text(
            val,
            style: TextStyle(
              color: bold ? AuroraTheme.auroraGold : Colors.white,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              fontSize: bold ? 15 : 13,
            ),
          ),
        ],
      );
}
