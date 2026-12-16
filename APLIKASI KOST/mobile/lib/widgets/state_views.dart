import 'dart:async';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/api_client.dart';
import '../core/theme.dart';

class LoadingStateView extends StatelessWidget {
  final String message;
  const LoadingStateView({super.key, this.message = 'Memuat data Aurora Kost...'});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: AuroraTheme.auroraTeal),
            const SizedBox(height: 16),
            Text(message, style: const TextStyle(color: AuroraTheme.textSecondary)),
          ],
        ),
      ),
    );
  }
}

class EmptyStateView extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? action;

  const EmptyStateView({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: AuroraTheme.textSecondary.withValues(alpha: 0.6)),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AuroraTheme.textSecondary),
            ),
            if (action != null) ...[
              const SizedBox(height: 18),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

class ErrorStateView extends StatelessWidget {
  final Object error;
  final VoidCallback onRetry;

  const ErrorStateView({super.key, required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final isNet = error is ApiException && (error as ApiException).isNetworkError;
    final code = error is ApiException ? (error as ApiException).code : null;
    final msg = error.toString();

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isNet ? Icons.wifi_off_rounded : Icons.error_outline_rounded,
              size: 54,
              color: isNet ? AuroraTheme.warning : AuroraTheme.danger,
            ),
            const SizedBox(height: 14),
            Text(
              isNet ? 'Koneksi Bermasalah' : 'Terjadi Kesalahan',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              msg,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AuroraTheme.textSecondary),
            ),
            if (code != null) ...[
              const SizedBox(height: 4),
              Text('Kode: $code', style: const TextStyle(fontSize: 12, color: AuroraTheme.textSecondary)),
            ],
            const SizedBox(height: 18),
            SizedBox(
              width: 180,
              child: ElevatedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Coba Lagi'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Accessible status badge using BOTH color + icon + clear label (PRD 14.5)
class StatusBadge extends StatelessWidget {
  final String label;
  final Color color;
  final IconData icon;

  const StatusBadge({
    super.key,
    required this.label,
    required this.color,
    required this.icon,
  });

  factory StatusBadge.forRoom(String status) {
    switch (status) {
      case 'AVAILABLE':
        return const StatusBadge(label: 'Tersedia', color: AuroraTheme.success, icon: Icons.check_circle);
      case 'RESERVED':
        return const StatusBadge(label: 'Dipesan', color: AuroraTheme.auroraGold, icon: Icons.lock_clock);
      case 'OCCUPIED':
        return const StatusBadge(label: 'Terisi', color: AuroraTheme.indigo, icon: Icons.person);
      case 'MAINTENANCE':
        return const StatusBadge(label: 'Perawatan', color: AuroraTheme.danger, icon: Icons.build_circle);
      default:
        return StatusBadge(label: status, color: AuroraTheme.textSecondary, icon: Icons.info);
    }
  }

  factory StatusBadge.forBooking(String status) {
    switch (status) {
      case 'WAITING_BOOKING_FEE':
        return const StatusBadge(label: 'Bayar Booking Fee', color: AuroraTheme.warning, icon: Icons.payments);
      case 'WAITING_FIRST_MONTH_RENT':
        return const StatusBadge(label: 'Bayar Sewa Bulan 1', color: AuroraTheme.warning, icon: Icons.receipt_long);
      case 'READY_TO_CHECK_IN':
        return const StatusBadge(label: 'Siap Check-in', color: AuroraTheme.auroraTeal, icon: Icons.vpn_key);
      case 'OCCUPIED':
        return const StatusBadge(label: 'Menghuni', color: AuroraTheme.success, icon: Icons.home);
      case 'COMPLETED':
        return const StatusBadge(label: 'Selesai', color: AuroraTheme.indigo, icon: Icons.done_all);
      case 'EXPIRED':
        return const StatusBadge(label: 'Kedaluwarsa', color: AuroraTheme.danger, icon: Icons.timer_off);
      case 'CANCELLED':
        return const StatusBadge(label: 'Dibatalkan', color: AuroraTheme.danger, icon: Icons.cancel);
      default:
        return StatusBadge(label: status, color: AuroraTheme.textSecondary, icon: Icons.info);
    }
  }

  factory StatusBadge.forGeneric(String status, String label) {
    Color c = AuroraTheme.textSecondary;
    IconData i = Icons.info;
    if (['VERIFIED', 'PAID', 'RESOLVED', 'REFUNDED', 'ACTIVE'].contains(status)) {
      c = AuroraTheme.success;
      i = Icons.check_circle;
    } else if (['PENDING', 'PAYMENT_PENDING', 'PROCESSING', 'REQUESTED', 'APPROVED', 'REVIEWED']
        .contains(status)) {
      c = AuroraTheme.warning;
      i = Icons.hourglass_bottom;
    } else if (['REJECTED', 'OVERDUE', 'FAILED', 'SUSPENDED', 'INACTIVE', 'CANCELLED', 'REJECTED_CLOSED']
        .contains(status)) {
      c = AuroraTheme.danger;
      i = Icons.error;
    }
    return StatusBadge(label: label, color: c, icon: i);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// Live countdown based on server deadline timestamp (PRD 14.4). Never mutates expired locally.
class ServerCountdownText extends StatefulWidget {
  final String? deadlineIso;
  final bool isPausedForVerification;

  const ServerCountdownText({
    super.key,
    required this.deadlineIso,
    this.isPausedForVerification = false,
  });

  @override
  State<ServerCountdownText> createState() => _ServerCountdownTextState();
}

class _ServerCountdownTextState extends State<ServerCountdownText> {
  Timer? _timer;
  Duration _remaining = Duration.zero;

  @override
  void initState() {
    super.initState();
    _recompute();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _recompute());
  }

  @override
  void didUpdateWidget(covariant ServerCountdownText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.deadlineIso != widget.deadlineIso) _recompute();
  }

  void _recompute() {
    if (widget.deadlineIso == null) return;
    final target = DateTime.tryParse(widget.deadlineIso!);
    if (target == null) return;
    final diff = target.difference(DateTime.now().toUtc());
    if (mounted) {
      setState(() {
        _remaining = diff.isNegative ? Duration.zero : diff;
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isPausedForVerification) {
      return const Row(
        children: [
          Icon(Icons.pause_circle_filled, size: 16, color: AuroraTheme.auroraTeal),
          SizedBox(width: 6),
          Expanded(
            child: Text(
              'Timer ditahan selama Admin memverifikasi bukti pembayaran.',
              style: TextStyle(color: AuroraTheme.auroraTeal, fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ),
        ],
      );
    }
    if (widget.deadlineIso == null) return const SizedBox.shrink();

    final h = _remaining.inHours;
    final m = _remaining.inMinutes.remainder(60);
    final s = _remaining.inSeconds.remainder(60);
    final text = _remaining == Duration.zero
        ? 'Batas waktu tercapai (menunggu sinkronisasi server)'
        : '${h.toString().padLeft(2, '0')}j ${m.toString().padLeft(2, '0')}m ${s.toString().padLeft(2, '0')}d tersisa';

    return Row(
      children: [
        const Icon(Icons.timer_outlined, size: 16, color: AuroraTheme.warning),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: AuroraTheme.warning, fontWeight: FontWeight.w700, fontSize: 13),
          ),
        ),
      ],
    );
  }
}

/// External contact helper with explicit app-switch confirmation dialog (PRD 14.1)
class ExternalContactLauncher {
  static Future<void> confirmAndLaunch(
    BuildContext context, {
    required String channelLabel,
    required Uri uri,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Buka Aplikasi $channelLabel?'),
        content: Text(
          'Anda akan dialihkan ke aplikasi eksternal ($channelLabel) untuk menghubungi pengelola Aurora Kost.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Buka $channelLabel'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}
