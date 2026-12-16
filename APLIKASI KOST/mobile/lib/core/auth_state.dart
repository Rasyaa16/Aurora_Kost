import 'package:flutter/material.dart';
import 'api_client.dart';

class UserProfile {
  final int id;
  final String name;
  final String email;
  final String? phone;
  final String role; // USER | ADMIN
  final String accountStatus;
  final bool emailVerified;
  final bool phoneVerified;
  final String? avatarUrl;

  UserProfile({
    required this.id,
    required this.name,
    required this.email,
    this.phone,
    required this.role,
    required this.accountStatus,
    required this.emailVerified,
    required this.phoneVerified,
    this.avatarUrl,
  });

  bool get isAdmin => role == 'ADMIN';
  bool get isUser => role == 'USER';

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    return UserProfile(
      id: (json['id'] as num).toInt(),
      name: (json['name'] as String?) ?? '',
      email: (json['email'] as String?) ?? '',
      phone: json['phone'] as String?,
      role: (json['role'] as String?) ?? 'USER',
      accountStatus: (json['account_status'] as String?) ?? 'ACTIVE',
      emailVerified: json['email_verified'] == true,
      phoneVerified: json['phone_verified'] == true,
      avatarUrl: json['avatar_url'] as String?,
    );
  }
}

class AuthState extends ChangeNotifier {
  AuthState() {
    ApiClient.instance.onSessionExpired = _handleSessionExpired;
  }

  bool _initialized = false;
  UserProfile? _user;
  int _unreadNotifications = 0;
  int? pendingRoomBookingId;
  String? sessionExpiredMessage;

  bool get initialized => _initialized;
  bool get isLoggedIn => _user != null;
  bool get isGuest => _user == null;
  bool get isAdmin => _user?.isAdmin ?? false;
  UserProfile? get user => _user;
  int get unreadNotifications => _unreadNotifications;

  Future<void> initialize() async {
    await ApiClient.instance.init();
    if (ApiClient.instance.accessToken != null) {
      try {
        await refreshProfile();
        await refreshUnreadCount();
      } catch (_) {
        await ApiClient.instance.clearTokens();
        _user = null;
      }
    }
    _initialized = true;
    notifyListeners();
  }

  Future<void> refreshProfile() async {
    final resp = await ApiClient.instance.get('/users/me');
    final data = resp['data'] as Map<String, dynamic>;
    _user = UserProfile.fromJson(data);
    notifyListeners();
  }

  Future<void> refreshUnreadCount() async {
    if (!isLoggedIn) {
      _unreadNotifications = 0;
      notifyListeners();
      return;
    }
    try {
      final resp = await ApiClient.instance.get('/notifications/unread-count');
      _unreadNotifications = ((resp['data']['unread_count']) as num).toInt();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> login(String email, String password) async {
    final resp = await ApiClient.instance.post(
      '/auth/login',
      body: {'email': email.trim(), 'password': password, 'device_name': 'Aurora Kost Android'},
    );
    final data = resp['data'] as Map<String, dynamic>;
    await ApiClient.instance.saveTokens(
      data['access_token'] as String,
      data['refresh_token'] as String,
    );
    _user = UserProfile.fromJson(data['user'] as Map<String, dynamic>);
    sessionExpiredMessage = null;
    await refreshUnreadCount();
    notifyListeners();
  }

  Future<void> logout({bool allDevices = false}) async {
    try {
      await ApiClient.instance.post(allDevices ? '/auth/logout-all' : '/auth/logout');
    } catch (_) {}
    await ApiClient.instance.clearTokens();
    _user = null;
    _unreadNotifications = 0;
    pendingRoomBookingId = null;
    notifyListeners();
  }

  void _handleSessionExpired() {
    _user = null;
    _unreadNotifications = 0;
    sessionExpiredMessage = 'Sesi Anda telah kedaluwarsa. Silakan login kembali.';
    notifyListeners();
  }

  void clearSessionExpiredMessage() {
    sessionExpiredMessage = null;
    notifyListeners();
  }
}

class AuthScope extends InheritedNotifier<AuthState> {
  const AuthScope({
    super.key,
    required AuthState notifier,
    required super.child,
  }) : super(notifier: notifier);

  static AuthState of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AuthScope>();
    assert(scope != null, 'AuthScope not found in widget tree');
    return scope!.notifier!;
  }
}
