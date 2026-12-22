import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';
import 'package:url_launcher/url_launcher.dart';
import 'legal_screen.dart';

class AuthScreen extends StatefulWidget {
  final SalyaApiClient api;
  final VoidCallback onAuthenticated;

  const AuthScreen({super.key, required this.api, required this.onAuthenticated});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool _isRegister = false;
  bool _loading = false;
  String? _error;
  String? _info;

  final _serverCtrl = TextEditingController();
  final _idCtrl = TextEditingController();
  final _passCtrl = TextEditingController();

  final _usernameCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController(text: '+90');
  final _emailOtpCtrl = TextEditingController();
  final _roomCodeCtrl = TextEditingController();
  String _bedNo = '1';
  String? _tgSessionToken;
  bool _tgVerified = false;
  bool _acceptKvkk = false;
  bool _acceptTerms = false;
  static const String _legalVersion = '2026-12-18-v1';

  // P0.2: 15:00 OTP kalan süre sayacı & 45 sn yeniden gönderim bekleme sayacı
  Timer? _otpTimer;
  int _otpRemainingSec = 0;
  int _resendCooldownSec = 0;

  @override
  void initState() {
    super.initState();
    _serverCtrl.text = widget.api.baseUrl;
  }

  @override
  void dispose() {
    _otpTimer?.cancel();
    _serverCtrl.dispose();
    _idCtrl.dispose();
    _passCtrl.dispose();
    _usernameCtrl.dispose();
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _emailOtpCtrl.dispose();
    _roomCodeCtrl.dispose();
    super.dispose();
  }

  void _startOtpCountdown(int expiresSec, int cooldownSec) {
    _otpTimer?.cancel();
    setState(() {
      _otpRemainingSec = expiresSec;
      _resendCooldownSec = cooldownSec;
    });
    _otpTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() {
        if (_otpRemainingSec > 0) _otpRemainingSec--;
        if (_resendCooldownSec > 0) _resendCooldownSec--;
        if (_otpRemainingSec <= 0 && _resendCooldownSec <= 0) t.cancel();
      });
    });
  }

  String _fmtMmSs(int sec) {
    final m = (sec ~/ 60).toString().padLeft(2, '0');
    final s = (sec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _applyServer() async {
    if (_serverCtrl.text.trim().isNotEmpty) {
      await widget.api.setBaseUrl(_serverCtrl.text.trim());
    }
  }

  Future<void> _sendEmailOtp() async {
    if (_resendCooldownSec > 0) return;
    await _applyServer();
    setState(() {
      _loading = true;
      _error = null;
      _info = null;
    });
    try {
      final res = await widget.api.post('/api/v1/auth/otp/email/send', {'email': _emailCtrl.text.trim()});
      final preview = res['devPreviewCode'];
      final expSec = (res['expiresInSeconds'] as num?)?.toInt() ?? 900;
      final cdSec = (res['cooldownSeconds'] as num?)?.toInt() ?? 45;
      _startOtpCountdown(expSec, cdSec);
      setState(() {
        _info = preview != null
            ? 'Geliştirici test kodu: $preview (15 dk geçerli)'
            : '6 haneli doğrulama kodu e-postanıza gönderildi (15 dakika geçerli).';
      });
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _startTelegramVerify() async {
    await _applyServer();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.api.post('/api/v1/auth/otp/telegram/start');
      _tgSessionToken = res['sessionToken'] as String?;
      final link = res['telegramDeepLink'] as String?;
      if (link != null && link.isNotEmpty) {
        await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
      }
      setState(() {
        _info = 'Telegram açıldı. Alttaki "Başlat" (Start) ve ardından "Telefon Numaramı Paylaş" butonuna basıp buraya dönün.';
      });
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _checkTelegramStatus() async {
    if (_tgSessionToken == null) return;
    try {
      final res = await widget.api.get('/api/v1/auth/otp/telegram/status/$_tgSessionToken');
      if (res['verified'] == true) {
        setState(() {
          _tgVerified = true;
          if (res['phoneE164'] != null) _phoneCtrl.text = res['phoneE164'] as String;
          _info = 'Telegram telefon doğrulaması tamamlandı.';
        });
      } else {
        setState(() => _error = 'Henüz Telegram üzerinden numara paylaşılmadı. Botta "Başlat" ve "Numaramı Paylaş" adımlarını tamamlayın.');
      }
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  Future<void> _submit() async {
    await _applyServer();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (_isRegister) {
        final cleanRoom = _roomCodeCtrl.text.trim().toUpperCase();
        if (cleanRoom.isEmpty || !['1', '2', '3', '4'].contains(_bedNo)) {
          setState(() {
            _loading = false;
            _error = 'Oda numarası (örn: A-415) ve yatak numarası (1-4 arası) zorunludur.';
          });
          return;
        }
        if (!_acceptKvkk || !_acceptTerms) {
          setState(() {
            _loading = false;
            _error = 'Kayıt olmak için KVKK Aydınlatma Metni ve Kullanım Koşullarını onaylamalısın.';
          });
          return;
        }
        final res = await widget.api.post('/api/v1/auth/register', {
          'username': _usernameCtrl.text.trim(),
          'displayName': _nameCtrl.text.trim(),
          'roomCode': cleanRoom,
          'bedNo': _bedNo,
          'blockRoom': '$cleanRoom $_bedNo',
          'email': _emailCtrl.text.trim(),
          'phoneE164': _phoneCtrl.text.trim(),
          'password': _passCtrl.text,
          if (_emailOtpCtrl.text.trim().isNotEmpty) 'emailOtpCode': _emailOtpCtrl.text.trim(),
          if (_tgSessionToken != null) 'telegramSessionToken': _tgSessionToken,
          'termsAccepted': _acceptTerms,
          'kvkkAccepted': _acceptKvkk,
          'legalVersion': _legalVersion,
          'deviceId': 'android-kyk-v5',
          'deviceName': 'KYKTagram Android v5.3.0',
        });
        await widget.api.saveSession(
          res['accessToken'] as String,
          res['user'] as Map<String, dynamic>,
          refreshToken: res['refreshToken'] as String?,
        );
      } else {
        final res = await widget.api.post('/api/v1/auth/login', {
          'identifier': _idCtrl.text.trim(),
          'password': _passCtrl.text,
          'deviceId': 'android-kyk-v5',
          'deviceName': 'KYKTagram Android v5.3.0',
        });
        await widget.api.saveSession(
          res['accessToken'] as String,
          res['user'] as Map<String, dynamic>,
          refreshToken: res['refreshToken'] as String?,
        );
      }
      widget.onAuthenticated();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = SalyaTheme.accentText(context);

    return Scaffold(
      body: Stack(
        children: [
          // Arka planda yavaşça nefes alan Volt Limon Ambient Aura
          const Positioned.fill(child: _AuthAmbientGlow()),
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const SizedBox(height: 16),
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: accent.withValues(alpha: 0.55), width: 1.5),
                      boxShadow: [
                        BoxShadow(
                          color: accent.withValues(alpha: isDark ? 0.25 : 0.14),
                          blurRadius: 24,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: Image.asset('assets/logos/kyktagram_logo.jpg', width: 72, height: 72, fit: BoxFit.cover),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Text('KYKTagram', textAlign: TextAlign.center, style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, letterSpacing: 0.4)),
                Text(
                  'Ahmet Bican Erkek KYK · Sayın Studio',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: cs.onSurface.withValues(alpha: 0.65)),
                ),
                const SizedBox(height: 22),
                ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(22),
                        color: isDark
                            ? const Color(0xFF121216).withValues(alpha: 0.65)
                            : Colors.white.withValues(alpha: 0.78),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.14)
                              : Colors.black.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [

            if (!_isRegister) ...[
              TextField(controller: _idCtrl, decoration: const InputDecoration(labelText: 'Kullanıcı Adı / E-posta / Telefon')),
              const SizedBox(height: 10),
              TextField(controller: _passCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Şifre')),
            ] else ...[
              TextField(controller: _usernameCtrl, decoration: const InputDecoration(labelText: 'Kullanıcı Adı (örn: ahmet.kyk)')),
              const SizedBox(height: 10),
              TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: 'Ad Soyad')),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _roomCodeCtrl,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                        labelText: 'Oda No * (örn: A-415)',
                        hintText: 'A-415',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 1,
                    child: DropdownButtonFormField<String>(
                      initialValue: _bedNo,
                      decoration: const InputDecoration(labelText: 'Yatak No *'),
                      items: const [
                        DropdownMenuItem(value: '1', child: Text('1')),
                        DropdownMenuItem(value: '2', child: Text('2')),
                        DropdownMenuItem(value: '3', child: Text('3')),
                        DropdownMenuItem(value: '4', child: Text('4')),
                      ],
                      onChanged: (v) => setState(() => _bedNo = v ?? '1'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(controller: _emailCtrl, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'E-posta (Gizli tutulur)')),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _emailOtpCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: _otpRemainingSec > 0 ? 'E-posta Kodu (${_fmtMmSs(_otpRemainingSec)})' : 'E-posta 6 Haneli Kod',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SalyaButton(
                    label: _resendCooldownSec > 0 ? '${_resendCooldownSec}s' : 'Kod Gönder',
                    outlined: true,
                    onPressed: _loading || _resendCooldownSec > 0 ? null : _sendEmailOtp,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(controller: _phoneCtrl, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Telefon (+90... — Gizli tutulur)')),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: SalyaButton(
                      label: _tgVerified ? 'Telegram Doğrulandı' : '1. Telegram ile Doğrula',
                      outlined: true,
                      icon: Icons.send_outlined,
                      onPressed: _loading ? null : _startTelegramVerify,
                    ),
                  ),
                  if (_tgSessionToken != null && !_tgVerified) ...[
                    const SizedBox(width: 8),
                    SalyaButton(label: '2. Kontrol Et', outlined: true, onPressed: _checkTelegramStatus),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              TextField(controller: _passCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Şifre (en az 8 karakter)')),
              const SizedBox(height: 10),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _acceptKvkk,
                onChanged: (v) => setState(() => _acceptKvkk = v ?? false),
                title: GestureDetector(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => LegalDocumentsScreen(api: widget.api, initialDocId: 'kvkk')),
                  ),
                  child: const Text(
                    'KVKK Aydınlatma Metni ve Gizlilik Politikasını okudum, onaylıyorum.',
                    style: TextStyle(fontSize: 12, decoration: TextDecoration.underline),
                  ),
                ),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _acceptTerms,
                onChanged: (v) => setState(() => _acceptTerms = v ?? false),
                title: GestureDetector(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => LegalDocumentsScreen(api: widget.api, initialDocId: 'terms')),
                  ),
                  child: const Text(
                    'Kullanım Koşullarını (bağımsız öğrenci uygulaması, resmi GSB/KYK uygulaması değildir) kabul ediyorum.',
                    style: TextStyle(fontSize: 12, decoration: TextDecoration.underline),
                  ),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
            ],
            if (_info != null) ...[
              const SizedBox(height: 12),
              Text(_info!, style: TextStyle(color: cs.onSurface.withValues(alpha: 0.85), fontSize: 13)),
            ],
            const SizedBox(height: 16),
            SalyaButton(
              label: _isRegister ? 'Hesap Oluştur' : 'Giriş Yap',
              loading: _loading,
              onPressed: _submit,
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: () => setState(() {
                _isRegister = !_isRegister;
                _error = null;
                _info = null;
              }),
              child: Text(_isRegister ? 'Zaten hesabım var, Giriş Yap' : 'Yeni öğrenci misin? Kayıt Ol'),
            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AuthAmbientGlow extends StatefulWidget {
  const _AuthAmbientGlow();

  @override
  State<_AuthAmbientGlow> createState() => _AuthAmbientGlowState();
}

class _AuthAmbientGlowState extends State<_AuthAmbientGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 5),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, __) {
          final pulse = 0.88 + _ctrl.value * 0.24;
          return Stack(
            children: [
              Positioned(
                top: -90,
                right: -70,
                child: Transform.scale(
                  scale: pulse,
                  child: Container(
                    width: 280,
                    height: 280,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          SalyaTheme.voltLime.withValues(alpha: isDark ? 0.22 : 0.16),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                bottom: -110,
                left: -80,
                child: Transform.scale(
                  scale: 1.15 - _ctrl.value * 0.2,
                  child: Container(
                    width: 300,
                    height: 300,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          SalyaTheme.voltLime.withValues(alpha: isDark ? 0.14 : 0.10),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
