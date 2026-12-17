import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'package:url_launcher/url_launcher.dart';

class AuthScreen extends StatefulWidget {
  final SalyaApiClient api;
  final VoidCallback onAuthenticated;

  const AuthScreen({super.key, required this.api, required this.onAuthenticated});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool _isRegister = false;
  bool _useTempCode = false;
  bool _loading = false;
  String? _error;

  final _serverCtrl = TextEditingController();
  final _idCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _tempCodeCtrl = TextEditingController();

  // Kayıt alanları (Seçenek B: Telegram request_contact + Gmail SMTP OTP)
  final _usernameCtrl = TextEditingController();
  final _displayNameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailOtpCtrl = TextEditingController();
  String? _tgSessionToken;
  bool _tgVerified = false;

  @override
  void initState() {
    super.initState();
    _serverCtrl.text = widget.api.baseUrl;
  }

  Future<void> _startTelegramVerify() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.api.setBaseUrl(_serverCtrl.text);
      final res = await widget.api.post('/api/v1/auth/otp/telegram/start');
      _tgSessionToken = res['sessionToken'] as String;
      final link = res['telegramDeepLink'] as String;
      await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _checkTelegramVerify() async {
    if (_tgSessionToken == null) return;
    try {
      final res = await widget.api.get('/api/v1/auth/otp/telegram/status/$_tgSessionToken');
      if (res['verified'] == true) {
        setState(() {
          _tgVerified = true;
          _phoneCtrl.text = (res['phoneE164'] as String?) ?? _phoneCtrl.text;
        });
      } else {
        setState(() => _error = 'Telegram botundan telefon paylaşımı henüz tamamlanmadı.');
      }
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  Future<void> _sendEmailOtp() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.api.setBaseUrl(_serverCtrl.text);
      await widget.api.post('/api/v1/auth/otp/email/send', {'email': _emailCtrl.text.trim()});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Doğrulama kodu e-posta adresinize gönderildi.')),
        );
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _submit() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.api.setBaseUrl(_serverCtrl.text);
      if (_isRegister) {
        final res = await widget.api.post('/api/v1/auth/register', {
          'username': _usernameCtrl.text.trim(),
          'displayName': _displayNameCtrl.text.trim(),
          'email': _emailCtrl.text.trim(),
          'phoneE164': _phoneCtrl.text.trim(),
          'password': _passCtrl.text,
          'emailOtpCode': _emailOtpCtrl.text.trim(),
          'telegramSessionToken': _tgSessionToken,
          'deviceId': 'android_${_usernameCtrl.text.trim()}',
        });
        await widget.api.saveSession(res['accessToken'] as String, res['user'] as Map<String, dynamic>);
      } else {
        final res = await widget.api.post('/api/v1/auth/login', {
          'identifier': _idCtrl.text.trim(),
          if (_useTempCode) 'tempCode': _tempCodeCtrl.text.trim() else 'password': _passCtrl.text,
          'deviceId': 'android_client',
        });
        await widget.api.saveSession(res['accessToken'] as String, res['user'] as Map<String, dynamic>);
      }
      widget.onAuthenticated();
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 12),
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Image.asset('assets/logos/studio_logo.jpg', width: 78, height: 78, fit: BoxFit.cover),
                ),
              ),
              const SizedBox(height: 14),
              const Text('KYKTagram', textAlign: TextAlign.center, style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              const Text(
                'Ahmet Bican Erkek KYK • Salyasümükoğulları Studio',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 22),
              TextField(
                controller: _serverCtrl,
                decoration: const InputDecoration(labelText: 'Sunucu Adresi (Cloudflare Tunnel URL)', prefixIcon: Icon(Icons.dns_outlined)),
              ),
              const SizedBox(height: 14),
              if (!_isRegister) ...[
                TextField(controller: _idCtrl, decoration: const InputDecoration(labelText: 'Kullanıcı Adı / E-posta / Telefon')),
                const SizedBox(height: 12),
                if (!_useTempCode)
                  TextField(controller: _passCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Şifre'))
                else
                  TextField(controller: _tempCodeCtrl, decoration: const InputDecoration(labelText: 'PanelTagram Geçici Giriş Kodu (8 Hane)')),
                TextButton(
                  onPressed: () => setState(() => _useTempCode = !_useTempCode),
                  child: Text(_useTempCode ? 'Şifre ile giriş yap' : 'Yöneticiden aldığım geçici kod ile gir'),
                ),
              ] else ...[
                TextField(controller: _usernameCtrl, decoration: const InputDecoration(labelText: 'Kullanıcı Adı')),
                const SizedBox(height: 10),
                TextField(controller: _displayNameCtrl, decoration: const InputDecoration(labelText: 'Ad Soyad')),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _emailCtrl, decoration: const InputDecoration(labelText: 'E-posta (Gizli tutulur)'))),
                    const SizedBox(width: 8),
                    SalyaButton(label: 'Kod Al', outlined: true, onPressed: _sendEmailOtp),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(controller: _emailOtpCtrl, decoration: const InputDecoration(labelText: 'E-posta 6 Haneli OTP Kodu')),
                const SizedBox(height: 10),
                SalyaCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('0 TL Telegram Telefon Doğrulama', style: TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      Text(
                        _tgVerified ? 'Telefon doğrulandı: ${_phoneCtrl.text}' : 'Telegram botu ile numaranızı tek dokunuşla doğrulayın.',
                        style: const TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(child: SalyaButton(label: 'Telegram ile Doğrula', outlined: true, onPressed: _startTelegramVerify)),
                          const SizedBox(width: 8),
                          SalyaButton(label: 'Kontrol Et', outlined: true, onPressed: _checkTelegramVerify),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                TextField(controller: _phoneCtrl, decoration: const InputDecoration(labelText: 'Telefon (+905XXXXXXXXX — Gizli)')),
                const SizedBox(height: 10),
                TextField(controller: _passCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Şifre (En az 8 karakter)')),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
              ],
              const SizedBox(height: 16),
              SalyaButton(label: _isRegister ? 'Kayıt Ol' : 'Giriş Yap', loading: _loading, onPressed: _submit),
              const SizedBox(height: 10),
              TextButton(
                onPressed: () => setState(() {
                  _isRegister = !_isRegister;
                  _error = null;
                }),
                child: Text(_isRegister ? 'Zaten hesabın var mı? Giriş Yap' : 'Hesabın yok mu? 0 TL ile Kayıt Ol'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
