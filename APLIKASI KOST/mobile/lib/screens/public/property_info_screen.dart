import 'package:flutter/material.dart';
import '../../core/api_client.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../widgets/state_views.dart';

class PropertyInfoScreen extends StatefulWidget {
  const PropertyInfoScreen({super.key});

  @override
  State<PropertyInfoScreen> createState() => _PropertyInfoScreenState();
}

class _PropertyInfoScreenState extends State<PropertyInfoScreen> {
  bool _loading = true;
  Object? _error;
  Map<String, dynamic>? _property;
  List<dynamic> _hours = [];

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
        ApiClient.instance.get('/public/property'),
        ApiClient.instance.get('/public/property/hours'),
      ]);
      if (!mounted) return;
      setState(() {
        _property = res[0]['data'] as Map<String, dynamic>;
        _hours = res[1]['data'] as List<dynamic>;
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
    final faqs = (_property?['faq_items'] as List<dynamic>?) ?? [];
    return Scaffold(
      appBar: AppBar(title: const Text('Informasi Aurora Kost')),
      body: _loading
          ? const LoadingStateView()
          : _error != null
              ? ErrorStateView(error: _error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _property?['name'] ?? 'Aurora Kost',
                                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(height: 6),
                              Text(_property?['description'] ?? '', style: const TextStyle(height: 1.5)),
                              const Divider(height: 24),
                              _infoRow(Icons.location_on_outlined,
                                  '${_property?['address']}, ${_property?['city']}, ${_property?['province']} ${_property?['postal_code'] ?? ''}'),
                              if (_property?['location_notes'] != null)
                                _infoRow(Icons.directions_outlined, _property!['location_notes']),
                              _infoRow(Icons.schedule,
                                  'Check-in ${_property?['checkin_time']} WIB • Checkout ${_property?['checkout_time']} WIB'),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Contact Pengelola with external app notice (GUE-013, PRD 14.1)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Hubungi Pengelola', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: ElevatedButton.icon(
                                      onPressed: () {
                                        final wa = (_property?['whatsapp'] ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '');
                                        ExternalContactLauncher.confirmAndLaunch(
                                          context,
                                          channelLabel: 'WhatsApp',
                                          uri: Uri.parse('https://wa.me/$wa'),
                                        );
                                      },
                                      icon: const Icon(Icons.chat_outlined, size: 18),
                                      label: const Text('WhatsApp'),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: () {
                                        ExternalContactLauncher.confirmAndLaunch(
                                          context,
                                          channelLabel: 'Telepon',
                                          uri: Uri.parse('tel:${_property?['phone']}'),
                                        );
                                      },
                                      icon: const Icon(Icons.phone_outlined, size: 18),
                                      label: const Text('Telepon'),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed: () {
                                  ExternalContactLauncher.confirmAndLaunch(
                                    context,
                                    channelLabel: 'Email',
                                    uri: Uri.parse('mailto:${_property?['email']}'),
                                  );
                                },
                                icon: const Icon(Icons.email_outlined, size: 18),
                                label: Text('Email: ${_property?['email'] ?? ''}'),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Operating Hours
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Jam Operasional Pengelola', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                              const SizedBox(height: 8),
                              ..._hours.map((h) {
                                final closed = h['is_closed'] == true;
                                return Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 4),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(Formatters.weekdayName((h['weekday'] as num).toInt()),
                                          style: const TextStyle(fontWeight: FontWeight.w600)),
                                      Text(
                                        closed ? 'Tutup' : '${h['open_time']} - ${h['close_time']} WIB',
                                        style: TextStyle(
                                          color: closed ? AuroraTheme.danger : AuroraTheme.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),

                      // FAQ (ADM-033)
                      if (faqs.isNotEmpty)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Pusat Bantuan & FAQ', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                                const SizedBox(height: 6),
                                ...faqs.map((f) => ExpansionTile(
                                      tilePadding: EdgeInsets.zero,
                                      title: Text(f['question'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.only(bottom: 12),
                                          child: Text(f['answer'] ?? '', style: const TextStyle(color: AuroraTheme.textSecondary)),
                                        ),
                                      ],
                                    )),
                              ],
                            ),
                          ),
                        ),
                      const SizedBox(height: 14),

                      // Policies (GUE-015)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Kebijakan & Peraturan (${_property?['policy_version'] ?? 'v1.2'})',
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(height: 10),
                              _policyTile('Tata Tertib Umum', _property?['general_rules']),
                              _policyTile('Kebijakan Booking', _property?['booking_policy']),
                              _policyTile('Kebijakan Pembatalan', _property?['cancellation_policy']),
                              _policyTile('Kebijakan Refund', _property?['refund_policy']),
                              _policyTile('Syarat & Ketentuan', _property?['terms_of_service']),
                              _policyTile('Kebijakan Privasi', _property?['privacy_policy']),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
    );
  }

  Widget _infoRow(IconData icon, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: AuroraTheme.auroraTeal),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
          ],
        ),
      );

  Widget _policyTile(String title, dynamic body) => ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(body?.toString() ?? '-', style: const TextStyle(fontSize: 13, height: 1.5)),
          ),
        ],
      );
}
