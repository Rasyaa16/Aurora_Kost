import 'package:flutter/material.dart';
import '../../core/api_client.dart';
import '../../core/auth_state.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../widgets/room_photo_viewer.dart';
import '../../widgets/state_views.dart';
import 'room_detail_screen.dart';

class GuestHomeScreen extends StatefulWidget {
  final VoidCallback onExploreRooms;
  final VoidCallback onOpenInfo;
  final VoidCallback onOpenAuth;

  const GuestHomeScreen({
    super.key,
    required this.onExploreRooms,
    required this.onOpenInfo,
    required this.onOpenAuth,
  });

  @override
  State<GuestHomeScreen> createState() => _GuestHomeScreenState();
}

class _GuestHomeScreenState extends State<GuestHomeScreen> {
  bool _loading = true;
  Object? _error;
  Map<String, dynamic>? _property;
  List<dynamic> _banners = [];
  List<dynamic> _featuredRooms = [];
  List<dynamic> _newRooms = [];
  List<dynamic> _announcements = [];
  List<dynamic> _news = [];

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
      final api = ApiClient.instance;
      final results = await Future.wait([
        api.get('/public/property'),
        api.get('/public/banners'),
        api.get('/public/rooms', query: {'featured': 'true', 'limit': '6'}),
        api.get('/public/rooms', query: {'newly_available': 'true', 'sort': 'newest_available', 'limit': '6'}),
        api.get('/public/announcements'),
        api.get('/public/news'),
      ]);
      if (!mounted) return;
      setState(() {
        _property = results[0]['data'] as Map<String, dynamic>;
        _banners = results[1]['data'] as List<dynamic>;
        _featuredRooms = results[2]['data'] as List<dynamic>;
        _newRooms = results[3]['data'] as List<dynamic>;
        _announcements = results[4]['data'] as List<dynamic>;
        _news = results[5]['data'] as List<dynamic>;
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

  void _openRoom(int roomId) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RoomDetailScreen(roomId: roomId, onRequireAuth: widget.onOpenAuth),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = AuthScope.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.nights_stay_rounded, color: AuroraTheme.auroraGold),
            SizedBox(width: 8),
            Text('Aurora Kost', style: TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
        actions: [
          if (auth.isGuest)
            TextButton.icon(
              onPressed: widget.onOpenAuth,
              icon: const Icon(Icons.login, color: Colors.white, size: 18),
              label: const Text('Masuk', style: TextStyle(color: Colors.white)),
            ),
        ],
      ),
      body: _loading
          ? const LoadingStateView()
          : _error != null
              ? ErrorStateView(error: _error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      // Hero Property Card
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [AuroraTheme.midnight, AuroraTheme.indigo],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _property?['name'] ?? 'Aurora Kost',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _property?['tagline'] ?? 'Hunian Eksklusif Nyaman & Strategis',
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.85)),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                const Icon(Icons.location_on_outlined, color: AuroraTheme.auroraGold, size: 16),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    '${_property?['address'] ?? ''}, ${_property?['city'] ?? ''}',
                                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  child: ElevatedButton.icon(
                                    onPressed: widget.onExploreRooms,
                                    icon: const Icon(Icons.search),
                                    label: const Text('Cari Kamar'),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                OutlinedButton(
                                  onPressed: widget.onOpenInfo,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    side: const BorderSide(color: Colors.white54),
                                    minimumSize: const Size(110, 48),
                                  ),
                                  child: const Text('Info Kost'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),

                      // Banners
                      if (_banners.isNotEmpty) ...[
                        SizedBox(
                          height: 150,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: _banners.length,
                            separatorBuilder: (_, _) => const SizedBox(width: 12),
                            itemBuilder: (ctx, i) {
                              final b = _banners[i] as Map<String, dynamic>;
                              return InkWell(
                                onTap: () {
                                  if (b['target_type'] == 'ROOM' && b['target_value'] != null) {
                                    final rid = int.tryParse(b['target_value'].toString());
                                    if (rid != null) _openRoom(rid);
                                  } else {
                                    widget.onExploreRooms();
                                  }
                                },
                                child: Container(
                                  width: 290,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(16),
                                    image: DecorationImage(
                                      image: NetworkImage(
                                        ApiClient.instance.resolveUrl(b['image_url'] as String?),
                                      ),
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(16),
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Colors.black.withValues(alpha: 0.15),
                                          Colors.black.withValues(alpha: 0.78),
                                        ],
                                      ),
                                    ),
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          b['title'] ?? '',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 15,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        if (b['description'] != null)
                                          Text(
                                            b['description'],
                                            style: const TextStyle(color: Colors.white70, fontSize: 12),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 20),
                      ],

                      // Public Announcements
                      if (_announcements.isNotEmpty) ...[
                        _sectionTitle('Pengumuman Terbaru', Icons.campaign_outlined),
                        const SizedBox(height: 8),
                        ..._announcements.take(3).map((item) {
                          final a = item as Map<String, dynamic>;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: AuroraTheme.auroraTeal.withValues(alpha: 0.12),
                                child: const Icon(Icons.campaign, color: AuroraTheme.auroraTeal),
                              ),
                              title: Text(a['title'] ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text(a['content'] ?? '', maxLines: 3, overflow: TextOverflow.ellipsis),
                            ),
                          );
                        }),
                        const SizedBox(height: 16),
                      ],

                      // Featured Rooms
                      _sectionTitle('Kamar Unggulan', Icons.star_outline_rounded, onMore: widget.onExploreRooms),
                      const SizedBox(height: 8),
                      if (_featuredRooms.isEmpty)
                        const Text('Belum ada kamar unggulan saat ini.', style: TextStyle(color: AuroraTheme.textSecondary))
                      else
                        SizedBox(
                          height: 245,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: _featuredRooms.length,
                            separatorBuilder: (_, _) => const SizedBox(width: 12),
                            itemBuilder: (ctx, i) => _RoomMiniCard(
                              room: _featuredRooms[i] as Map<String, dynamic>,
                              onTap: () => _openRoom((_featuredRooms[i]['id'] as num).toInt()),
                            ),
                          ),
                        ),
                      const SizedBox(height: 20),

                      // Newly Available Rooms
                      _sectionTitle('Kamar Baru Tersedia', Icons.new_releases_outlined, onMore: widget.onExploreRooms),
                      const SizedBox(height: 8),
                      if (_newRooms.isEmpty)
                        const Text('Semua kamar sedang terisi.', style: TextStyle(color: AuroraTheme.textSecondary))
                      else
                        ..._newRooms.take(4).map((item) {
                          final r = item as Map<String, dynamic>;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: ListTile(
                              onTap: () => _openRoom((r['id'] as num).toInt()),
                              leading: MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => RoomPhotoViewerDialog.showForRoom(
                                    context,
                                    roomId: (r['id'] as num).toInt(),
                                    title: (r['title'] as String?) ?? (r['room_code'] as String?) ?? 'Foto Kamar',
                                    fallbackImageUrl: r['cover_image_url'] as String?,
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: r['cover_image_url'] != null
                                        ? Image.network(
                                            ApiClient.instance.resolveUrl(r['cover_image_url']),
                                            width: 60,
                                            height: 60,
                                            fit: BoxFit.cover,
                                            errorBuilder: (_, _, _) => _roomPlaceholder(),
                                          )
                                        : _roomPlaceholder(),
                                  ),
                                ),
                              ),
                              title: Text(r['title'] ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text(
                                '${r['room_type_name']} • Lt.${r['floor']} • ${Formatters.rupiah(r['monthly_price'])}/bln',
                              ),
                              trailing: StatusBadge.forRoom(r['status'] ?? 'AVAILABLE'),
                            ),
                          );
                        }),
                      const SizedBox(height: 20),

                      // News
                      if (_news.isNotEmpty) ...[
                        _sectionTitle('Berita & Panduan Kost', Icons.article_outlined),
                        const SizedBox(height: 8),
                        ..._news.map((item) {
                          final n = item as Map<String, dynamic>;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: ListTile(
                              onTap: () => _showNewsDetail((n['id'] as num).toInt()),
                              title: Text(n['title'] ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text(n['summary'] ?? '', maxLines: 2, overflow: TextOverflow.ellipsis),
                              trailing: const Icon(Icons.chevron_right),
                            ),
                          );
                        }),
                      ],
                    ],
                  ),
                ),
    );
  }

  Future<void> _showNewsDetail(int newsId) async {
    try {
      final resp = await ApiClient.instance.get('/public/news/$newsId');
      final n = resp['data'] as Map<String, dynamic>;
      if (!mounted) return;
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (ctx) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.7,
          builder: (_, ctrl) => ListView(
            controller: ctrl,
            padding: const EdgeInsets.all(20),
            children: [
              Text(n['title'] ?? '', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text(
                'Oleh ${n['author_name'] ?? 'Admin'} • ${Formatters.dateId(n['published_at'])}',
                style: const TextStyle(color: AuroraTheme.textSecondary, fontSize: 12),
              ),
              const Divider(height: 24),
              Text(n['content'] ?? '', style: const TextStyle(height: 1.6)),
            ],
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Widget _roomPlaceholder() => Container(
        width: 60,
        height: 60,
        color: AuroraTheme.indigo.withValues(alpha: 0.1),
        child: const Icon(Icons.bed, color: AuroraTheme.indigo),
      );

  Widget _sectionTitle(String title, IconData icon, {VoidCallback? onMore}) {
    return Row(
      children: [
        Icon(icon, size: 20, color: AuroraTheme.indigo),
        const SizedBox(width: 6),
        Expanded(
          child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        ),
        if (onMore != null)
          TextButton(onPressed: onMore, child: const Text('Lihat Semua')),
      ],
    );
  }
}

class _RoomMiniCard extends StatelessWidget {
  final Map<String, dynamic> room;
  final VoidCallback onTap;

  const _RoomMiniCard({required this.room, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 215,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => RoomPhotoViewerDialog.showForRoom(
                  context,
                  roomId: (room['id'] as num).toInt(),
                  title: (room['title'] as String?) ?? (room['room_code'] as String?) ?? 'Foto Kamar',
                  fallbackImageUrl: room['cover_image_url'] as String?,
                ),
                child: Stack(
                  children: [
                    SizedBox(
                      height: 112,
                      width: double.infinity,
                      child: room['cover_image_url'] != null
                          ? Image.network(
                              ApiClient.instance.resolveUrl(room['cover_image_url']),
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Container(color: AuroraTheme.indigo.withValues(alpha: 0.1)),
                            )
                          : Container(color: AuroraTheme.indigo.withValues(alpha: 0.1)),
                    ),
                    Positioned(
                      bottom: 6,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.zoom_in, color: Colors.white, size: 14),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          room['room_code'] ?? '',
                          style: const TextStyle(fontWeight: FontWeight.w800, color: AuroraTheme.indigo),
                        ),
                        StatusBadge.forRoom(room['status'] ?? 'AVAILABLE'),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      room['title'] ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${Formatters.rupiah(room['monthly_price'])} / bln',
                      style: const TextStyle(
                        color: AuroraTheme.auroraTeal,
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
