import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'core/auth_state.dart';
import 'core/theme.dart';
import 'screens/admin/admin_bookings_screen.dart';
import 'screens/admin/admin_dashboard_screen.dart';
import 'screens/admin/admin_more_screen.dart';
import 'screens/admin/admin_payments_screen.dart';
import 'screens/admin/admin_rooms_screen.dart';
import 'screens/public/auth_screen.dart';
import 'screens/public/guest_home_screen.dart';
import 'screens/public/property_info_screen.dart';
import 'screens/public/room_detail_screen.dart';
import 'screens/public/room_list_screen.dart';
import 'screens/user/booking_list_screen.dart';
import 'screens/user/invoices_screen.dart';
import 'screens/user/profile_screen.dart';
import 'screens/user/reports_screen.dart';
import 'screens/user/user_home_screen.dart';
import 'widgets/state_views.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('id_ID', null);
  runApp(const AuroraKostApp());
}

class AuroraKostApp extends StatefulWidget {
  const AuroraKostApp({super.key});

  @override
  State<AuroraKostApp> createState() => _AuroraKostAppState();
}

class _AuroraKostAppState extends State<AuroraKostApp> {
  final AuthState _authState = AuthState();

  @override
  void initState() {
    super.initState();
    _authState.initialize();
  }

  @override
  Widget build(BuildContext context) {
    return AuthScope(
      notifier: _authState,
      child: MaterialApp(
        title: 'Aurora Kost',
        debugShowCheckedModeBanner: false,
        theme: AuroraTheme.light(),
        home: const _RootShell(),
      ),
    );
  }
}

class _RootShell extends StatefulWidget {
  const _RootShell();

  @override
  State<_RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<_RootShell> {
  int _guestTab = 0;
  int _userTab = 0;
  int _adminTab = 0;
  bool _handledPendingRedirect = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = AuthScope.of(context);
    if (auth.sessionExpiredMessage != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final msg = auth.sessionExpiredMessage;
        auth.clearSessionExpiredMessage();
        if (msg != null) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
        }
      });
    }

    // ACC-GUE-04: Return Guest to room detail after login to complete booking
    if (auth.isLoggedIn && !auth.isAdmin && auth.pendingRoomBookingId != null && !_handledPendingRedirect) {
      _handledPendingRedirect = true;
      final roomId = auth.pendingRoomBookingId!;
      auth.pendingRoomBookingId = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _handledPendingRedirect = false;
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => RoomDetailScreen(
              roomId: roomId,
              onRequireAuth: () {},
            ),
          ),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = AuthScope.of(context);

    if (!auth.initialized) {
      return const Scaffold(
        body: LoadingStateView(message: 'Menyiapkan Aurora Kost...'),
      );
    }

    // 1. ADMIN SHELL (PRD 9.4)
    if (auth.isAdmin) {
      final pages = [
        AdminDashboardScreen(onSwitchTab: (i) => setState(() => _adminTab = i)),
        const AdminRoomsScreen(),
        const AdminBookingsScreen(),
        const AdminPaymentsScreen(),
        const AdminMoreScreen(),
      ];
      return Scaffold(
        body: IndexedStack(index: _adminTab, children: pages),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _adminTab,
          onDestinationSelected: (i) => setState(() => _adminTab = i),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'Dashboard'),
            NavigationDestination(icon: Icon(Icons.meeting_room_outlined), selectedIcon: Icon(Icons.meeting_room), label: 'Kamar'),
            NavigationDestination(icon: Icon(Icons.event_note_outlined), selectedIcon: Icon(Icons.event_note), label: 'Booking'),
            NavigationDestination(icon: Icon(Icons.payments_outlined), selectedIcon: Icon(Icons.payments), label: 'Bayar'),
            NavigationDestination(icon: Icon(Icons.tune_outlined), selectedIcon: Icon(Icons.tune), label: 'Kelola'),
          ],
        ),
      );
    }

    // 2. USER / PENGHUNI SHELL (PRD 9.3)
    if (auth.isLoggedIn) {
      final pages = [
        UserHomeScreen(
          onOpenRooms: () => setState(() => _userTab = 1),
          onOpenBookings: () => setState(() => _userTab = 2),
          onOpenInvoices: () => setState(() => _userTab = 3),
          onOpenReports: () => setState(() => _userTab = 4),
        ),
        RoomListScreen(onRequireAuth: () {}),
        const BookingListScreen(),
        const InvoicesScreen(),
        const ReportsScreen(),
        const ProfileScreen(),
      ];
      return Scaffold(
        body: IndexedStack(index: _userTab, children: pages),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _userTab,
          onDestinationSelected: (i) => setState(() => _userTab = i),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Beranda'),
            NavigationDestination(icon: Icon(Icons.search_outlined), selectedIcon: Icon(Icons.search), label: 'Kamar'),
            NavigationDestination(icon: Icon(Icons.bookmark_border), selectedIcon: Icon(Icons.bookmark), label: 'Booking'),
            NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Tagihan'),
            NavigationDestination(icon: Icon(Icons.build_outlined), selectedIcon: Icon(Icons.build), label: 'Laporan'),
            NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profil'),
          ],
        ),
      );
    }

    // 3. GUEST SHELL (PRD 9.2)
    final guestPages = [
      GuestHomeScreen(
        onExploreRooms: () => setState(() => _guestTab = 1),
        onOpenInfo: () => setState(() => _guestTab = 2),
        onOpenAuth: () => setState(() => _guestTab = 3),
      ),
      RoomListScreen(onRequireAuth: () => setState(() => _guestTab = 3)),
      const PropertyInfoScreen(),
      const AuthScreen(),
    ];

    return Scaffold(
      body: IndexedStack(index: _guestTab, children: guestPages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _guestTab,
        onDestinationSelected: (i) => setState(() => _guestTab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Beranda'),
          NavigationDestination(icon: Icon(Icons.meeting_room_outlined), selectedIcon: Icon(Icons.meeting_room), label: 'Kamar'),
          NavigationDestination(icon: Icon(Icons.info_outline), selectedIcon: Icon(Icons.info), label: 'Informasi'),
          NavigationDestination(icon: Icon(Icons.login_outlined), selectedIcon: Icon(Icons.login), label: 'Akun'),
        ],
      ),
    );
  }
}
