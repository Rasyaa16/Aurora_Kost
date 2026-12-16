import 'package:flutter/material.dart';
import '../../core/api_client.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../widgets/state_views.dart';
import 'booking_detail_screen.dart';

class BookingListScreen extends StatefulWidget {
  const BookingListScreen({super.key});

  @override
  State<BookingListScreen> createState() => _BookingListScreenState();
}

class _BookingListScreenState extends State<BookingListScreen> {
  bool _loading = true;
  Object? _error;
  List<dynamic> _bookings = [];
  String? _filterStatus;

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
      final query = <String, String>{};
      if (_filterStatus != null) query['status'] = _filterStatus!;
      final resp = await ApiClient.instance.get('/bookings', query: query);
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Booking Saya')),
      body: Column(
        children: [
          SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              children: [
                _chip('Semua', null),
                _chip('Menunggu Fee', 'WAITING_BOOKING_FEE'),
                _chip('Sewa Awal', 'WAITING_FIRST_MONTH_RENT'),
                _chip('Siap Check-in', 'READY_TO_CHECK_IN'),
                _chip('Menghuni', 'OCCUPIED'),
                _chip('Selesai', 'COMPLETED'),
                _chip('Expired', 'EXPIRED'),
                _chip('Dibatalkan', 'CANCELLED'),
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
                            icon: Icons.bookmark_border,
                            title: 'Belum Ada Booking',
                            subtitle: 'Jelajahi daftar kamar Aurora Kost untuk melakukan pemesanan kamar.',
                          )
                        : RefreshIndicator(
                            onRefresh: _load,
                            child: ListView.separated(
                              padding: const EdgeInsets.all(16),
                              itemCount: _bookings.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 12),
                              itemBuilder: (ctx, i) {
                                final b = _bookings[i] as Map<String, dynamic>;
                                return Card(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(16),
                                    onTap: () async {
                                      await Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) => BookingDetailScreen(bookingId: (b['id'] as num).toInt()),
                                        ),
                                      );
                                      _load();
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.all(14),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                            children: [
                                              Text(
                                                b['booking_code'] ?? '',
                                                style: const TextStyle(fontWeight: FontWeight.w800, color: AuroraTheme.indigo),
                                              ),
                                              StatusBadge.forBooking(b['status'] ?? ''),
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            '${b['room_code']} • ${b['room_title']}',
                                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            'Masuk: ${Formatters.dateId(b['checkin_date'])} • ${b['duration_months']} bulan • ${Formatters.rupiah(b['monthly_price_snapshot'])}/bln',
                                            style: const TextStyle(color: AuroraTheme.textSecondary, fontSize: 12),
                                          ),
                                          if (b['reserved_until'] != null &&
                                              ['WAITING_BOOKING_FEE', 'WAITING_FIRST_MONTH_RENT'].contains(b['status'])) ...[
                                            const SizedBox(height: 8),
                                            ServerCountdownText(
                                              deadlineIso: b['reserved_until'] as String?,
                                              isPausedForVerification: b['has_pending_payment'] == true,
                                            ),
                                          ],
                                        ],
                                      ),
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

  Widget _chip(String label, String? status) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: _filterStatus == status,
        onSelected: (_) {
          setState(() => _filterStatus = status);
          _load();
        },
      ),
    );
  }
}
