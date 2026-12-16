import 'package:flutter/material.dart';
import '../../core/api_client.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../widgets/room_photo_viewer.dart';
import '../../widgets/state_views.dart';
import 'room_detail_screen.dart';

class RoomListScreen extends StatefulWidget {
  final VoidCallback onRequireAuth;
  const RoomListScreen({super.key, required this.onRequireAuth});

  @override
  State<RoomListScreen> createState() => _RoomListScreenState();
}

class _RoomListScreenState extends State<RoomListScreen> {
  final _searchCtrl = TextEditingController();
  bool _loading = true;
  Object? _error;
  List<dynamic> _rooms = [];
  List<dynamic> _roomTypes = [];
  List<dynamic> _amenities = [];

  int? _selectedRoomTypeId;
  String? _selectedStatus;
  final Set<int> _selectedAmenityIds = {};
  double? _minPrice;
  double? _maxPrice;
  String _sort = 'featured';

  @override
  void initState() {
    super.initState();
    _loadInitial();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ApiClient.instance;
      final meta = await Future.wait([
        api.get('/public/room-types'),
        api.get('/public/amenities'),
      ]);
      _roomTypes = meta[0]['data'] as List<dynamic>;
      _amenities = meta[1]['data'] as List<dynamic>;
      await _fetchRooms();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _fetchRooms() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final query = <String, String>{'sort': _sort, 'limit': '50'};
      if (_searchCtrl.text.trim().isNotEmpty) query['search'] = _searchCtrl.text.trim();
      if (_selectedRoomTypeId != null) query['room_type_id'] = _selectedRoomTypeId.toString();
      if (_selectedStatus != null) query['status'] = _selectedStatus!;
      if (_minPrice != null) query['min_price'] = _minPrice!.round().toString();
      if (_maxPrice != null) query['max_price'] = _maxPrice!.round().toString();
      if (_selectedAmenityIds.isNotEmpty) {
        query['amenity_ids'] = _selectedAmenityIds.join(',');
      }

      final resp = await ApiClient.instance.get('/public/rooms', query: query);
      if (!mounted) return;
      setState(() {
        _rooms = resp['data'] as List<dynamic>;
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

  Future<void> _openFilterSheet() async {
    int? tempType = _selectedRoomTypeId;
    String? tempStatus = _selectedStatus;
    final tempAmenities = Set<int>.from(_selectedAmenityIds);
    final minCtrl = TextEditingController(text: _minPrice?.round().toString() ?? '');
    final maxCtrl = TextEditingController(text: _maxPrice?.round().toString() ?? '');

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
                const Text('Filter Kamar', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 14),
                const Text('Status Kamar', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Semua'),
                      selected: tempStatus == null,
                      onSelected: (_) => setModal(() => tempStatus = null),
                    ),
                    for (final st in ['AVAILABLE', 'RESERVED', 'OCCUPIED', 'MAINTENANCE'])
                      ChoiceChip(
                        label: Text(Formatters.roomStatusLabel(st)),
                        selected: tempStatus == st,
                        onSelected: (_) => setModal(() => tempStatus = st),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                const Text('Tipe Kamar', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Semua Tipe'),
                      selected: tempType == null,
                      onSelected: (_) => setModal(() => tempType = null),
                    ),
                    for (final rt in _roomTypes)
                      ChoiceChip(
                        label: Text(rt['name'] ?? ''),
                        selected: tempType == (rt['id'] as num).toInt(),
                        onSelected: (_) => setModal(() => tempType = (rt['id'] as num).toInt()),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                const Text('Rentang Harga Bulanan (Rp)', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: minCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Minimum'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: maxCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Maksimum'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Text('Fasilitas', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: _amenities.map((am) {
                    final id = (am['id'] as num).toInt();
                    final selected = tempAmenities.contains(id);
                    return FilterChip(
                      label: Text(am['name'] ?? ''),
                      selected: selected,
                      onSelected: (v) {
                        setModal(() {
                          if (v) {
                            tempAmenities.add(id);
                          } else {
                            tempAmenities.remove(id);
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          setState(() {
                            _selectedRoomTypeId = null;
                            _selectedStatus = null;
                            _selectedAmenityIds.clear();
                            _minPrice = null;
                            _maxPrice = null;
                          });
                          Navigator.pop(ctx);
                          _fetchRooms();
                        },
                        child: const Text('Reset'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () {
                          setState(() {
                            _selectedRoomTypeId = tempType;
                            _selectedStatus = tempStatus;
                            _selectedAmenityIds
                              ..clear()
                              ..addAll(tempAmenities);
                            _minPrice = double.tryParse(minCtrl.text.trim());
                            _maxPrice = double.tryParse(maxCtrl.text.trim());
                          });
                          Navigator.pop(ctx);
                          _fetchRooms();
                        },
                        child: const Text('Terapkan Filter'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasActiveFilter = _selectedRoomTypeId != null ||
        _selectedStatus != null ||
        _selectedAmenityIds.isNotEmpty ||
        _minPrice != null ||
        _maxPrice != null;

    return Scaffold(
      appBar: AppBar(title: const Text('Daftar Kamar Aurora Kost')),
      body: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _fetchRooms(),
                        decoration: InputDecoration(
                          hintText: 'Cari nomor kamar, tipe, atau kata kunci...',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _searchCtrl.text.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    _fetchRooms();
                                  },
                                )
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      onPressed: _openFilterSheet,
                      icon: Badge(
                        isLabelVisible: hasActiveFilter,
                        child: const Icon(Icons.tune),
                      ),
                      tooltip: 'Filter',
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('Urutkan:', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    const SizedBox(width: 8),
                    DropdownButton<String>(
                      value: _sort,
                      underline: const SizedBox.shrink(),
                      items: const [
                        DropdownMenuItem(value: 'featured', child: Text('Rekomendasi')),
                        DropdownMenuItem(value: 'price_asc', child: Text('Harga Termurah')),
                        DropdownMenuItem(value: 'price_desc', child: Text('Harga Tertinggi')),
                        DropdownMenuItem(value: 'newest_available', child: Text('Baru Tersedia')),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          setState(() => _sort = v);
                          _fetchRooms();
                        }
                      },
                    ),
                    const Spacer(),
                    Text('${_rooms.length} kamar', style: const TextStyle(color: AuroraTheme.textSecondary, fontSize: 12)),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const LoadingStateView()
                : _error != null
                    ? ErrorStateView(error: _error!, onRetry: _fetchRooms)
                    : _rooms.isEmpty
                        ? EmptyStateView(
                            icon: Icons.meeting_room_outlined,
                            title: 'Kamar Tidak Ditemukan',
                            subtitle: 'Tidak ada kamar yang cocok dengan pencarian atau filter Anda.',
                            action: SizedBox(
                              width: 180,
                              child: OutlinedButton(
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() {
                                    _selectedRoomTypeId = null;
                                    _selectedStatus = null;
                                    _selectedAmenityIds.clear();
                                    _minPrice = null;
                                    _maxPrice = null;
                                  });
                                  _fetchRooms();
                                },
                                child: const Text('Reset Filter'),
                              ),
                            ),
                          )
                        : RefreshIndicator(
                            onRefresh: _fetchRooms,
                            child: ListView.separated(
                              padding: const EdgeInsets.all(16),
                              itemCount: _rooms.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 12),
                              itemBuilder: (ctx, i) {
                                final r = _rooms[i] as Map<String, dynamic>;
                                final amenities = (r['amenities'] as List<dynamic>? ?? [])
                                    .take(4)
                                    .map((a) => a['name'].toString())
                                    .join(' • ');
                                return Card(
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
                                            roomId: (r['id'] as num).toInt(),
                                            title: (r['title'] as String?) ?? (r['room_code'] as String?) ?? 'Foto Kamar',
                                            fallbackImageUrl: r['cover_image_url'] as String?,
                                          ),
                                          child: Stack(
                                            children: [
                                              SizedBox(
                                                height: 155,
                                                width: double.infinity,
                                                child: r['cover_image_url'] != null
                                                    ? Image.network(
                                                        ApiClient.instance.resolveUrl(r['cover_image_url']),
                                                        fit: BoxFit.cover,
                                                        errorBuilder: (_, _, _) => Container(color: AuroraTheme.indigo.withValues(alpha: 0.12)),
                                                      )
                                                    : Container(color: AuroraTheme.indigo.withValues(alpha: 0.12)),
                                              ),
                                              Positioned(
                                                top: 10,
                                                right: 10,
                                                child: Container(
                                                  decoration: BoxDecoration(
                                                    color: Colors.white,
                                                    borderRadius: BorderRadius.circular(20),
                                                  ),
                                                  child: StatusBadge.forRoom(r['status'] ?? 'AVAILABLE'),
                                                ),
                                              ),
                                              if (r['is_featured'] == true)
                                                Positioned(
                                                  top: 10,
                                                  left: 10,
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                                    decoration: BoxDecoration(
                                                      color: AuroraTheme.auroraGold,
                                                      borderRadius: BorderRadius.circular(20),
                                                    ),
                                                    child: const Text(
                                                      'Unggulan',
                                                      style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                                                    ),
                                                  ),
                                                ),
                                              Positioned(
                                                bottom: 8,
                                                right: 10,
                                                child: Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                  decoration: BoxDecoration(
                                                    color: Colors.black54,
                                                    borderRadius: BorderRadius.circular(14),
                                                  ),
                                                  child: const Row(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Icon(Icons.zoom_in, color: Colors.white, size: 14),
                                                      SizedBox(width: 4),
                                                      Text('Lihat Foto', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      InkWell(
                                        onTap: () async {
                                          await Navigator.of(context).push(
                                            MaterialPageRoute(
                                              builder: (_) => RoomDetailScreen(
                                                roomId: (r['id'] as num).toInt(),
                                                onRequireAuth: widget.onRequireAuth,
                                              ),
                                            ),
                                          );
                                          _fetchRooms();
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.all(14),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Text(
                                                    r['room_code'] ?? '',
                                                    style: const TextStyle(
                                                      color: AuroraTheme.indigo,
                                                      fontWeight: FontWeight.w800,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Text(
                                                    '• ${r['room_type_name']} • Lt.${r['floor']} • ${r['size_label'] ?? '${r['size_m2']} m²'}',
                                                    style: const TextStyle(color: AuroraTheme.textSecondary, fontSize: 12),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                r['title'] ?? '',
                                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                                              ),
                                              if (amenities.isNotEmpty) ...[
                                                const SizedBox(height: 6),
                                                Text(
                                                  amenities,
                                                  style: const TextStyle(color: AuroraTheme.textSecondary, fontSize: 12),
                                                ),
                                              ],
                                              const SizedBox(height: 10),
                                              Row(
                                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                children: [
                                                  Text(
                                                    '${Formatters.rupiah(r['monthly_price'])} / bulan',
                                                    style: const TextStyle(
                                                      color: AuroraTheme.auroraTeal,
                                                      fontWeight: FontWeight.w800,
                                                      fontSize: 16,
                                                    ),
                                                  ),
                                                  Text(
                                                    'Booking fee: ${Formatters.rupiah(r['booking_fee'])}',
                                                    style: const TextStyle(color: AuroraTheme.textSecondary, fontSize: 12),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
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
}
