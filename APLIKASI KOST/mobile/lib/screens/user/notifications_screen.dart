import 'package:flutter/material.dart';
import '../../core/api_client.dart';
import '../../core/auth_state.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../widgets/state_views.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  bool _loading = true;
  Object? _error;
  List<dynamic> _items = [];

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
      final resp = await ApiClient.instance.get('/notifications');
      if (!mounted) return;
      setState(() {
        _items = resp['data'] as List<dynamic>;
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

  Future<void> _markRead(int id) async {
    try {
      await ApiClient.instance.post('/notifications/$id/read');
      _load();
    } catch (_) {}
  }

  Future<void> _markAllRead() async {
    try {
      await ApiClient.instance.post('/notifications/read-all');
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifikasi'),
        actions: [
          TextButton(
            onPressed: _items.isEmpty ? null : _markAllRead,
            child: const Text('Baca Semua', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
      body: _loading
          ? const LoadingStateView()
          : _error != null
              ? ErrorStateView(error: _error!, onRetry: _load)
              : _items.isEmpty
                  ? const EmptyStateView(
                      icon: Icons.notifications_none,
                      title: 'Tidak Ada Notifikasi',
                      subtitle: 'Informasi booking, tagihan, refund, dan pengumuman akan muncul di sini.',
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: _items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (ctx, i) {
                          final n = _items[i] as Map<String, dynamic>;
                          final isRead = n['is_read'] == true;
                          return Card(
                            color: isRead ? Colors.white : AuroraTheme.auroraTeal.withValues(alpha: 0.06),
                            child: ListTile(
                              onTap: isRead ? null : () => _markRead((n['id'] as num).toInt()),
                              leading: CircleAvatar(
                                backgroundColor: isRead
                                    ? Colors.grey.shade200
                                    : AuroraTheme.auroraTeal.withValues(alpha: 0.16),
                                child: Icon(
                                  isRead ? Icons.notifications_outlined : Icons.notifications_active,
                                  color: isRead ? AuroraTheme.textSecondary : AuroraTheme.auroraTeal,
                                ),
                              ),
                              title: Text(
                                n['title'] ?? '',
                                style: TextStyle(fontWeight: isRead ? FontWeight.w600 : FontWeight.w800),
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const SizedBox(height: 4),
                                  Text(n['body'] ?? ''),
                                  const SizedBox(height: 4),
                                  Text(
                                    Formatters.dateTimeWib(n['created_at']),
                                    style: const TextStyle(fontSize: 11, color: AuroraTheme.textSecondary),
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
