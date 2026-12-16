import 'package:flutter/material.dart';
import '../../core/api_client.dart';
import '../../core/auth_state.dart';
import '../../core/theme.dart';

enum _AuthMode { login, register, forgot, reset }

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  _AuthMode _mode = _AuthMode.login;
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  bool _acceptPolicies = false;
  bool _submitting = false;
  bool _obscure = true;
  String? _infoMessage;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _passCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_mode == _AuthMode.register && !_acceptPolicies) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Harap setujui Syarat & Ketentuan serta Kebijakan Privasi.')),
      );
      return;
    }

    setState(() {
      _submitting = true;
      _infoMessage = null;
    });

    try {
      final auth = AuthScope.of(context);
      if (_mode == _AuthMode.login) {
        await auth.login(_emailCtrl.text, _passCtrl.text);
      } else if (_mode == _AuthMode.register) {
        final regResp = await ApiClient.instance.post(
          '/auth/register',
          body: {
            'name': _nameCtrl.text.trim(),
            'email': _emailCtrl.text.trim(),
            'phone': _phoneCtrl.text.trim().isEmpty ? null : _phoneCtrl.text.trim(),
            'password': _passCtrl.text,
            'accept_policies': true,
          },
        );
        final devCode = regResp['data']?['dev_verification_code'];
        await auth.login(_emailCtrl.text, _passCtrl.text);
        if (mounted && devCode != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Akun dibuat! Kode verifikasi email (dev): $devCode')),
          );
        }
      } else if (_mode == _AuthMode.forgot) {
        final resp = await ApiClient.instance.post(
          '/auth/forgot-password',
          body: {'email': _emailCtrl.text.trim()},
        );
        final devTok = resp['data']?['dev_reset_token'];
        setState(() {
          _mode = _AuthMode.reset;
          if (devTok != null) _tokenCtrl.text = devTok.toString();
          _infoMessage =
              'Instruksi reset password dikirim.${devTok != null ? ' (Token dev terisi otomatis)' : ''}';
        });
      } else if (_mode == _AuthMode.reset) {
        await ApiClient.instance.post(
          '/auth/reset-password',
          body: {'token': _tokenCtrl.text.trim(), 'new_password': _passCtrl.text},
        );
        setState(() {
          _mode = _AuthMode.login;
          _passCtrl.clear();
          _infoMessage = 'Password berhasil diubah. Silakan login dengan password baru.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _configureServerUrl() async {
    final ctrl = TextEditingController(text: ApiClient.instance.baseUrl);
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Konfigurasi URL Server API'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Web/Chrome: http://localhost:3000\nEmulator Android: http://10.0.2.2:3000\nPerangkat fisik: http://<IP-PC>:3000',
              style: TextStyle(fontSize: 12, color: AuroraTheme.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              decoration: const InputDecoration(labelText: 'Base URL'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          ElevatedButton(
            onPressed: () async {
              await ApiClient.instance.setBaseUrl(ctrl.text);
              if (ctx.mounted) Navigator.pop(ctx);
              setState(() {});
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (_mode) {
      _AuthMode.login => 'Masuk ke Aurora Kost',
      _AuthMode.register => 'Daftar Akun Baru',
      _AuthMode.forgot => 'Lupa Password',
      _AuthMode.reset => 'Reset Password',
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          IconButton(
            onPressed: _configureServerUrl,
            icon: const Icon(Icons.dns_outlined),
            tooltip: 'Pengaturan Server API',
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.nights_stay_rounded, size: 52, color: AuroraTheme.auroraTeal),
                  const SizedBox(height: 8),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Server: ${ApiClient.instance.baseUrl}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 11, color: AuroraTheme.textSecondary),
                  ),
                  const SizedBox(height: 18),

                  if (_infoMessage != null)
                    Container(
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: AuroraTheme.auroraTeal.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(_infoMessage!, style: const TextStyle(color: AuroraTheme.auroraTeal)),
                    ),

                  if (_mode == _AuthMode.register) ...[
                    TextFormField(
                      controller: _nameCtrl,
                      decoration: const InputDecoration(labelText: 'Nama Lengkap', prefixIcon: Icon(Icons.person_outline)),
                      validator: (v) => (v == null || v.trim().length < 2) ? 'Minimal 2 karakter' : null,
                    ),
                    const SizedBox(height: 12),
                  ],

                  if (_mode != _AuthMode.reset) ...[
                    TextFormField(
                      controller: _emailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.email_outlined)),
                      validator: (v) => (v == null || !v.contains('@')) ? 'Format email tidak valid' : null,
                    ),
                    const SizedBox(height: 12),
                  ],

                  if (_mode == _AuthMode.register) ...[
                    TextFormField(
                      controller: _phoneCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Nomor HP / WhatsApp (Opsional)',
                        prefixIcon: Icon(Icons.phone_outlined),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  if (_mode == _AuthMode.reset) ...[
                    TextFormField(
                      controller: _tokenCtrl,
                      decoration: const InputDecoration(labelText: 'Token Reset Password', prefixIcon: Icon(Icons.key)),
                      validator: (v) => (v == null || v.trim().length < 6) ? 'Token wajib diisi' : null,
                    ),
                    const SizedBox(height: 12),
                  ],

                  if (_mode != _AuthMode.forgot) ...[
                    TextFormField(
                      controller: _passCtrl,
                      obscureText: _obscure,
                      decoration: InputDecoration(
                        labelText: _mode == _AuthMode.reset ? 'Password Baru' : 'Password',
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        ),
                      ),
                      validator: (v) {
                        if (v == null || v.isEmpty) return 'Password wajib diisi';
                        if (_mode != _AuthMode.login && v.length < 8) return 'Password minimal 8 karakter';
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                  ],

                  if (_mode == _AuthMode.register)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _acceptPolicies,
                      onChanged: (v) => setState(() => _acceptPolicies = v ?? false),
                      title: const Text(
                        'Saya menyetujui Syarat & Ketentuan, Kebijakan Privasi, dan Kebijakan Booking/Refund Aurora Kost.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),

                  const SizedBox(height: 8),
                  ElevatedButton(
                    onPressed: _submitting ? null : _submit,
                    child: _submitting
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : Text(switch (_mode) {
                            _AuthMode.login => 'Masuk',
                            _AuthMode.register => 'Daftar Sekarang',
                            _AuthMode.forgot => 'Kirim Token Reset',
                            _AuthMode.reset => 'Simpan Password Baru',
                          }),
                  ),
                  const SizedBox(height: 12),

                  if (_mode == _AuthMode.login) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton(
                          onPressed: () => setState(() => _mode = _AuthMode.forgot),
                          child: const Text('Lupa Password?'),
                        ),
                        TextButton(
                          onPressed: () => setState(() => _mode = _AuthMode.register),
                          child: const Text('Belum punya akun? Daftar'),
                        ),
                      ],
                    ),
                    const Divider(height: 24),
                    const Text(
                      'Akun Demo Seed (Development):',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: AuroraTheme.textSecondary),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        ActionChip(
                          label: const Text('User Nadia'),
                          onPressed: () {
                            _emailCtrl.text = 'nadia@aurorakost.id';
                            _passCtrl.text = 'UserAurora123!';
                          },
                        ),
                        ActionChip(
                          label: const Text('Penghuni Raka'),
                          onPressed: () {
                            _emailCtrl.text = 'raka@aurorakost.id';
                            _passCtrl.text = 'Penghuni123!';
                          },
                        ),
                        ActionChip(
                          label: const Text('Admin Kost'),
                          onPressed: () {
                            _emailCtrl.text = 'admin@aurorakost.id';
                            _passCtrl.text = 'AdminAurora123!';
                          },
                        ),
                      ],
                    ),
                  ] else
                    TextButton(
                      onPressed: () => setState(() => _mode = _AuthMode.login),
                      child: const Text('Kembali ke Halaman Login'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
