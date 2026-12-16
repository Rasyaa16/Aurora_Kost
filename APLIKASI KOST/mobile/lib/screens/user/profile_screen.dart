import 'package:flutter/material.dart';
import '../../core/api_client.dart';
import '../../core/auth_state.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../public/property_info_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  Future<void> _editProfile() async {
    final auth = AuthScope.of(context);
    final nameCtrl = TextEditingController(text: auth.user?.name ?? '');
    final emailCtrl = TextEditingController(text: auth.user?.email ?? '');
    final phoneCtrl = TextEditingController(text: auth.user?.phone ?? '');

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ubah Profil'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Nama Lengkap')),
            const SizedBox(height: 10),
            TextField(controller: emailCtrl, decoration: const InputDecoration(labelText: 'Email')),
            const SizedBox(height: 10),
            TextField(controller: phoneCtrl, decoration: const InputDecoration(labelText: 'Nomor HP')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Simpan')),
        ],
      ),
    );
    if (saved != true) return;
    try {
      await ApiClient.instance.patch('/users/me', body: {
        'name': nameCtrl.text.trim(),
        'email': emailCtrl.text.trim(),
        'phone': phoneCtrl.text.trim().isEmpty ? null : phoneCtrl.text.trim(),
      });
      await auth.refreshProfile();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profil berhasil diperbarui.')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _verifyEmail() async {
    final auth = AuthScope.of(context);
    final email = auth.user?.email ?? '';
    try {
      final res = await ApiClient.instance.post('/auth/resend-verification', body: {'email': email});
      final devCode = res['data']?['dev_verification_code']?.toString();
      final codeCtrl = TextEditingController(text: devCode ?? '');
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Verifikasi Email'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Masukkan kode verifikasi yang dikirim ke $email.'),
              const SizedBox(height: 10),
              TextField(controller: codeCtrl, decoration: const InputDecoration(labelText: 'Kode Verifikasi')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Verifikasi')),
          ],
        ),
      );
      if (ok != true) return;
      await ApiClient.instance.post('/auth/verify-email', body: {'email': email, 'code': codeCtrl.text.trim()});
      await auth.refreshProfile();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Email berhasil diverifikasi!')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _verifyPhone() async {
    final auth = AuthScope.of(context);
    try {
      final res = await ApiClient.instance.post('/users/me/verify-phone', body: {});
      final devOtp = res['data']?['dev_otp_code']?.toString();
      final otpCtrl = TextEditingController(text: devOtp ?? '');
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Verifikasi Nomor HP'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Masukkan 6 digit kode OTP.'),
              const SizedBox(height: 10),
              TextField(controller: otpCtrl, decoration: const InputDecoration(labelText: 'Kode OTP')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Konfirmasi')),
          ],
        ),
      );
      if (ok != true) return;
      await ApiClient.instance.post('/users/me/verify-phone/confirm', body: {'otp': otpCtrl.text.trim()});
      await auth.refreshProfile();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Nomor HP terverifikasi!')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _changePassword() async {
    final currCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    bool revokeOthers = true;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Ganti Password'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: currCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Password Saat Ini')),
              const SizedBox(height: 10),
              TextField(controller: newCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Password Baru (min 8 karakter)')),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: revokeOthers,
                onChanged: (v) => setD(() => revokeOthers = v ?? true),
                title: const Text('Cabut sesi perangkat lain', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ubah Password')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await ApiClient.instance.put('/users/me/password', body: {
        'current_password': currCtrl.text,
        'new_password': newCtrl.text,
        'revoke_other_sessions': revokeOthers,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Password berhasil diganti.')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _showMyActivity() async {
    try {
      final resp = await ApiClient.instance.get('/users/me/activity');
      final list = resp['data'] as List<dynamic>;
      if (!mounted) return;
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (ctx) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.65,
          builder: (_, ctrl) => ListView(
            controller: ctrl,
            padding: const EdgeInsets.all(20),
            children: [
              const Text('Riwayat Aktivitas Saya', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              if (list.isEmpty)
                const Text('Belum ada aktivitas tercatat.')
              else
                ...list.map((a) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.history, color: AuroraTheme.auroraTeal),
                      title: Text('${a['category']} • ${a['ref_code']} -> ${a['to_status']}'),
                      subtitle: Text('${a['note'] ?? ''}\n${Formatters.dateTimeWib(a['created_at'])}'),
                    )),
            ],
          ),
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _deactivateAccount() async {
    final passCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nonaktifkan Akun?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Anda tidak dapat login setelah akun dinonaktifkan. Histori transaksi tetap disimpan sesuai kebijakan retensi.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 10),
            TextField(controller: passCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Konfirmasi Password')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AuroraTheme.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Nonaktifkan'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ApiClient.instance.post('/users/me/deactivate', body: {'password': passCtrl.text});
      if (!mounted) return;
      await AuthScope.of(context).logout();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = AuthScope.of(context);
    final user = auth.user;

    return Scaffold(
      appBar: AppBar(title: const Text('Profil & Akun')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 28,
                    backgroundColor: AuroraTheme.midnight,
                    child: Text(
                      (user?.name.isNotEmpty == true ? user!.name[0] : 'A').toUpperCase(),
                      style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(user?.name ?? '', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                        Text(user?.email ?? '', style: const TextStyle(color: AuroraTheme.textSecondary, fontSize: 13)),
                        if (user?.phone != null)
                          Text(user!.phone!, style: const TextStyle(color: AuroraTheme.textSecondary, fontSize: 12)),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          children: [
                            Chip(label: Text(user?.role ?? 'USER', style: const TextStyle(fontSize: 11))),
                            Chip(
                              label: Text(user?.emailVerified == true ? 'Email Terverifikasi' : 'Email Belum Verifikasi',
                                  style: const TextStyle(fontSize: 11)),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Ubah Data Diri'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _editProfile,
                ),
                if (user?.emailVerified != true)
                  ListTile(
                    leading: const Icon(Icons.mark_email_read_outlined),
                    title: const Text('Verifikasi Email'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _verifyEmail,
                  ),
                if (user?.phone != null && user?.phoneVerified != true)
                  ListTile(
                    leading: const Icon(Icons.sms_outlined),
                    title: const Text('Verifikasi Nomor HP (OTP)'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _verifyPhone,
                  ),
                ListTile(
                  leading: const Icon(Icons.lock_reset),
                  title: const Text('Ganti Password'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _changePassword,
                ),
                if (!auth.isAdmin)
                  ListTile(
                    leading: const Icon(Icons.history),
                    title: const Text('Riwayat Aktivitas Saya'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _showMyActivity,
                  ),
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('Informasi Properti, Kontak & Kebijakan'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const PropertyInfoScreen()),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.logout, color: AuroraTheme.warning),
                  title: const Text('Keluar dari Perangkat Ini'),
                  onTap: () => auth.logout(allDevices: false),
                ),
                ListTile(
                  leading: const Icon(Icons.devices_other, color: AuroraTheme.danger),
                  title: const Text('Keluar dari Semua Perangkat'),
                  onTap: () => auth.logout(allDevices: true),
                ),
                if (!auth.isAdmin)
                  ListTile(
                    leading: const Icon(Icons.person_off_outlined, color: AuroraTheme.danger),
                    title: const Text('Nonaktifkan Akun', style: TextStyle(color: AuroraTheme.danger)),
                    onTap: _deactivateAccount,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
