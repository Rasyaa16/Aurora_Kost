import 'package:intl/intl.dart';

class Formatters {
  static final _idr = NumberFormat.currency(
    locale: 'id_ID',
    symbol: 'Rp',
    decimalDigits: 0,
  );

  static String rupiah(num? value) {
    if (value == null) return 'Rp0';
    return _idr.format(value);
  }

  static String dateId(String? iso) {
    if (iso == null || iso.isEmpty) return '-';
    final dt = DateTime.tryParse(iso);
    if (dt == null) return iso;
    final wib = dt.isUtc ? dt.add(const Duration(hours: 7)) : dt;
    return DateFormat('dd MMM yyyy', 'id_ID').format(wib);
  }

  static String dateTimeWib(String? iso) {
    if (iso == null || iso.isEmpty) return '-';
    final dt = DateTime.tryParse(iso);
    if (dt == null) return iso;
    final wib = dt.toUtc().add(const Duration(hours: 7));
    return '${DateFormat('dd MMM yyyy, HH:mm', 'id_ID').format(wib)} WIB';
  }

  static String bookingStatusLabel(String status) {
    switch (status) {
      case 'WAITING_BOOKING_FEE':
        return 'Menunggu Booking Fee';
      case 'WAITING_FIRST_MONTH_RENT':
        return 'Menunggu Sewa Bulan 1';
      case 'READY_TO_CHECK_IN':
        return 'Siap Check-in';
      case 'OCCUPIED':
        return 'Menghuni (Aktif)';
      case 'COMPLETED':
        return 'Selesai / Checkout';
      case 'EXPIRED':
        return 'Kedaluwarsa';
      case 'CANCELLED':
        return 'Dibatalkan';
      default:
        return status;
    }
  }

  static String roomStatusLabel(String status) {
    switch (status) {
      case 'AVAILABLE':
        return 'Tersedia';
      case 'RESERVED':
        return 'Dipesan';
      case 'OCCUPIED':
        return 'Terisi';
      case 'MAINTENANCE':
        return 'Perawatan';
      default:
        return status;
    }
  }

  static String paymentStatusLabel(String status) {
    switch (status) {
      case 'PENDING':
        return 'Menunggu Verifikasi';
      case 'VERIFIED':
        return 'Terverifikasi';
      case 'REJECTED':
        return 'Ditolak';
      default:
        return status;
    }
  }

  static String reportStatusLabel(String status) {
    switch (status) {
      case 'REPORTED':
        return 'Dilaporkan';
      case 'REVIEWED':
        return 'Ditinjau';
      case 'PROCESSING':
        return 'Diproses';
      case 'RESOLVED':
        return 'Selesai';
      case 'REJECTED_CLOSED':
        return 'Ditutup';
      default:
        return status;
    }
  }

  static String refundStatusLabel(String status) {
    switch (status) {
      case 'REQUESTED':
        return 'Diajukan';
      case 'APPROVED':
        return 'Disetujui';
      case 'PROCESSING':
        return 'Diproses';
      case 'REFUNDED':
        return 'Dana Ditransfer';
      case 'REJECTED':
        return 'Ditolak';
      case 'FAILED':
        return 'Transfer Gagal';
      default:
        return status;
    }
  }

  static String weekdayName(int weekday) {
    const names = ['Minggu', 'Senin', 'Selasa', 'Rabu', 'Kamis', 'Jumat', 'Sabtu'];
    if (weekday < 0 || weekday >= names.length) return '-';
    return names[weekday];
  }
}
