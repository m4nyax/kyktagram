import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:salya_core/salya_core.dart';
import 'package:salya_ui_kit/salya_ui_kit.dart';

class CreatePostScreen extends StatefulWidget {
  final SalyaApiClient api;
  const CreatePostScreen({super.key, required this.api});

  @override
  State<CreatePostScreen> createState() => _CreatePostScreenState();
}

class _CreatePostScreenState extends State<CreatePostScreen> {
  final _captionCtrl = TextEditingController();
  final List<File> _photos = [];
  bool _loading = false;

  Future<void> _pickPhotos() async {
    final picker = ImagePicker();
    final picked = await picker.pickMultiImage(imageQuality: 80, maxWidth: 1080);
    if (picked.isNotEmpty) {
      setState(() {
        _photos.addAll(picked.take(3 - _photos.length).map((e) => File(e.path)));
      });
    }
  }

  Future<void> _submit() async {
    setState(() => _loading = true);
    try {
      final res = _photos.isNotEmpty
          ? await widget.api.postMultipart('/api/v1/posts', fields: {'caption': _captionCtrl.text.trim()}, imageFiles: _photos)
          : await widget.api.post('/api/v1/posts', {'caption': _captionCtrl.text.trim()});
      if (mounted) {
        final msg = res['quarantined'] == true
            ? 'Gönderi filtre incelemesine (PanelTagram) alındı.'
            : 'Post yayınlandı!';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Yeni Post (Günde 1)')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _captionCtrl,
              maxLines: 4,
              decoration: const InputDecoration(hintText: 'Neler oluyor? (#etiket kullanabilirsin; telefon, link ve reklam yasaktır)'),
            ),
            const SizedBox(height: 12),
            SalyaButton(label: 'Fotoğraf Seç (${_photos.length}/3 — Video yok)', outlined: true, icon: Icons.photo_library_outlined, onPressed: _photos.length >= 3 ? null : _pickPhotos),
            const Spacer(),
            SalyaButton(label: 'Paylaş', loading: _loading, onPressed: _submit),
          ],
        ),
      ),
    );
  }
}

class CreateStoryScreen extends StatefulWidget {
  final SalyaApiClient api;
  const CreateStoryScreen({super.key, required this.api});

  @override
  State<CreateStoryScreen> createState() => _CreateStoryScreenState();
}

class _CreateStoryScreenState extends State<CreateStoryScreen> {
  final _captionCtrl = TextEditingController();
  File? _photo;
  bool _loading = false;

  Future<void> _pick() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 78, maxWidth: 1080);
    if (f != null) setState(() => _photo = File(f.path));
  }

  Future<void> _submit() async {
    if (_photo == null) return;
    setState(() => _loading = true);
    try {
      await widget.api.postMultipart('/api/v1/stories', fields: {'caption': _captionCtrl.text.trim()}, imageFiles: [_photo!], fileField: 'photo');
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('24 Saatlik Hikaye')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SalyaButton(label: _photo == null ? 'Fotoğraf Seç' : 'Fotoğraf Seçildi ✓', outlined: true, onPressed: _pick),
            const SizedBox(height: 12),
            TextField(controller: _captionCtrl, decoration: const InputDecoration(hintText: 'Kısa açıklama (opsiyonel)')),
            const Spacer(),
            SalyaButton(label: 'Hikayeyi Paylaş (24 Saat)', loading: _loading, onPressed: _photo == null ? null : _submit),
          ],
        ),
      ),
    );
  }
}

class CreateListingScreen extends StatefulWidget {
  final SalyaApiClient api;
  const CreateListingScreen({super.key, required this.api});

  @override
  State<CreateListingScreen> createState() => _CreateListingScreenState();
}

class _CreateListingScreenState extends State<CreateListingScreen> {
  final _titleCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  String _category = 'Elektronik';
  String _condition = 'AZ_KULLANILMIS';
  bool _loading = false;

  Future<void> _submit() async {
    setState(() => _loading = true);
    try {
      await widget.api.post('/api/v1/listings', {
        'title': _titleCtrl.text.trim(),
        'category': _category,
        'priceTry': int.tryParse(_priceCtrl.text.trim()) ?? 0,
        'condition': _condition,
        'description': _descCtrl.text.trim(),
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Yeni İlan')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(controller: _titleCtrl, decoration: const InputDecoration(labelText: 'İlan Başlığı')),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: _category,
            items: ['Elektronik', 'Kitap & Ders', 'Oda Eşyası', 'Giyim', 'Diğer']
                .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                .toList(),
            onChanged: (v) => setState(() => _category = v ?? 'Elektronik'),
            decoration: const InputDecoration(labelText: 'Kategori'),
          ),
          const SizedBox(height: 10),
          TextField(controller: _priceCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Fiyat (₺)')),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: _condition,
            items: const [
              DropdownMenuItem(value: 'SIFIR', child: Text('Sıfır')),
              DropdownMenuItem(value: 'AZ_KULLANILMIS', child: Text('Az Kullanılmış')),
              DropdownMenuItem(value: 'IYI', child: Text('İyi')),
              DropdownMenuItem(value: 'ORTA', child: Text('Orta')),
            ],
            onChanged: (v) => setState(() => _condition = v ?? 'AZ_KULLANILMIS'),
            decoration: const InputDecoration(labelText: 'Ürün Durumu'),
          ),
          const SizedBox(height: 10),
          TextField(controller: _descCtrl, maxLines: 4, decoration: const InputDecoration(labelText: 'Ayrıntılı Açıklama (Telefon/link yasaktır)')),
          const SizedBox(height: 18),
          SalyaButton(label: 'İlanı Yayınla', loading: _loading, onPressed: _submit),
        ],
      ),
    );
  }
}

class CreateGelScreen extends StatefulWidget {
  final SalyaApiClient api;
  const CreateGelScreen({super.key, required this.api});

  @override
  State<CreateGelScreen> createState() => _CreateGelScreenState();
}

class _CreateGelScreenState extends State<CreateGelScreen> {
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _locCtrl = TextEditingController(text: 'Ahmet Bican Erkek KYK');
  final _countCtrl = TextEditingController(text: '2');
  String _category = 'Halı Saha';
  bool _loading = false;

  Future<void> _submit() async {
    setState(() => _loading = true);
    try {
      await widget.api.post('/api/v1/gel', {
        'category': _category,
        'title': _titleCtrl.text.trim(),
        'description': _descCtrl.text.trim(),
        'locationText': _locCtrl.text.trim(),
        'neededCount': int.tryParse(_countCtrl.text.trim()) ?? 2,
        'eventTime': DateTime.now().add(const Duration(hours: 6)).toIso8601String(),
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Yeni Gel Etkinliği')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<String>(
            value: _category,
            items: ['Halı Saha', 'Okey', 'Kahve', 'Maç İzleme', 'Ders Çalışma', 'Diğer']
                .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                .toList(),
            onChanged: (v) => setState(() => _category = v ?? 'Halı Saha'),
            decoration: const InputDecoration(labelText: 'Etkinlik Türü'),
          ),
          const SizedBox(height: 10),
          TextField(controller: _titleCtrl, decoration: const InputDecoration(labelText: 'Başlık')),
          const SizedBox(height: 10),
          TextField(controller: _locCtrl, decoration: const InputDecoration(labelText: 'Konum')),
          const SizedBox(height: 10),
          TextField(controller: _countCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Gereken Kişi Sayısı')),
          const SizedBox(height: 10),
          TextField(controller: _descCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Detaylar')),
          const SizedBox(height: 18),
          SalyaButton(label: 'Daveti Yayınla', loading: _loading, onPressed: _submit),
        ],
      ),
    );
  }
}

class CommentsScreen extends StatefulWidget {
  final SalyaApiClient api;
  final String postId;
  const CommentsScreen({super.key, required this.api, required this.postId});

  @override
  State<CommentsScreen> createState() => _CommentsScreenState();
}

class _CommentsScreenState extends State<CommentsScreen> {
  List<dynamic> _items = [];
  final _ctrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final res = await widget.api.get('/api/v1/posts/${widget.postId}/comments');
    setState(() => _items = (res['items'] as List?) ?? []);
  }

  Future<void> _send() async {
    if (_ctrl.text.trim().isEmpty) return;
    final res = await widget.api.post('/api/v1/posts/${widget.postId}/comments', {'body': _ctrl.text.trim()});
    _ctrl.clear();
    if (res['quarantined'] == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Yorumunuz moderasyon incelemesine alındı.')));
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Yorumlar')),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: _items.length,
              itemBuilder: (_, i) {
                final c = _items[i] as Map;
                return ListTile(title: Text('@${c['username']}', style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text(c['body'] as String));
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Expanded(child: TextField(controller: _ctrl, decoration: const InputDecoration(hintText: 'Yorum yaz...'))),
                const SizedBox(width: 8),
                IconButton(icon: const Icon(Icons.send), onPressed: _send),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class NotificationsScreen extends StatefulWidget {
  final SalyaApiClient api;
  const NotificationsScreen({super.key, required this.api});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<dynamic> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final res = await widget.api.get('/api/v1/notifications');
    setState(() => _items = (res['items'] as List?) ?? []);
    await widget.api.post('/api/v1/notifications/read-all');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Bildirimler')),
      body: _items.isEmpty
          ? const SalyaEmptyState(icon: Icons.notifications_none, title: 'Bildirim yok', subtitle: 'Yeni etkileşimler burada gruplanır.')
          : ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: _items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final n = _items[i] as Map;
                return SalyaCard(child: ListTile(contentPadding: EdgeInsets.zero, title: Text(n['title'] as String), subtitle: Text(n['body'] as String)));
              },
            ),
    );
  }
}

class SearchScreen extends StatefulWidget {
  final SalyaApiClient api;
  const SearchScreen({super.key, required this.api});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _ctrl = TextEditingController();
  List<dynamic> _users = [];
  List<dynamic> _posts = [];

  Future<void> _run(String q) async {
    if (q.trim().length < 2) return;
    final res = await widget.api.get('/api/v1/search', {'q': q.trim()});
    setState(() {
      _users = (res['users'] as List?) ?? [];
      _posts = (res['posts'] as List?) ?? [];
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '@kullanıcı veya #etiket ara...', border: InputBorder.none),
          onChanged: _run,
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (_users.isNotEmpty) ...[
            const Text('KULLANICILAR', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
            ..._users.map((u) => ListTile(title: Text('@${u['username']}'), subtitle: Text(u['display_name'] as String))),
          ],
          if (_posts.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text('GÖNDERİLER', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
            ..._posts.map((p) => ListTile(title: Text('@${p['username']}'), subtitle: Text((p['caption'] as String?) ?? ''))),
          ],
        ],
      ),
    );
  }
}

class DmThreadsScreen extends StatefulWidget {
  final SalyaApiClient api;
  const DmThreadsScreen({super.key, required this.api});

  @override
  State<DmThreadsScreen> createState() => _DmThreadsScreenState();
}

class _DmThreadsScreenState extends State<DmThreadsScreen> {
  List<dynamic> _threads = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final res = await widget.api.get('/api/v1/dm/threads');
    setState(() => _threads = (res['items'] as List?) ?? []);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mesajlar (DM)')),
      body: _threads.isEmpty
          ? const SalyaEmptyState(icon: Icons.chat_bubble_outline, title: 'Mesaj yok', subtitle: 'Yurt içi sohbetler burada görünür (yalnızca metin).')
          : ListView.builder(
              itemCount: _threads.length,
              itemBuilder: (_, i) {
                final t = _threads[i] as Map;
                return ListTile(
                  title: Text('@${t['peer_username']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text((t['last_message'] as String?) ?? ''),
                );
              },
            ),
    );
  }
}

class SavedItemsScreen extends StatefulWidget {
  final SalyaApiClient api;
  const SavedItemsScreen({super.key, required this.api});

  @override
  State<SavedItemsScreen> createState() => _SavedItemsScreenState();
}

class _SavedItemsScreenState extends State<SavedItemsScreen> {
  List<dynamic> _posts = [];
  List<dynamic> _listings = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final res = await widget.api.get('/api/v1/users/me/saved');
    setState(() {
      _posts = (res['posts'] as List?) ?? [];
      _listings = (res['listings'] as List?) ?? [];
    });
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Kaydedilenler'),
          bottom: const TabBar(tabs: [Tab(text: 'Postlar'), Tab(text: 'İlanlar')]),
        ),
        body: TabBarView(
          children: [
            ListView(children: _posts.map((p) => ListTile(title: Text('@${p['username']}'), subtitle: Text((p['caption'] as String?) ?? ''))).toList()),
            ListView(children: _listings.map((l) => ListTile(title: Text('${l['title']} • ${l['price_try']} ₺'), subtitle: Text(l['category'] as String))).toList()),
          ],
        ),
      ),
    );
  }
}

class BlockedUsersScreen extends StatefulWidget {
  final SalyaApiClient api;
  const BlockedUsersScreen({super.key, required this.api});

  @override
  State<BlockedUsersScreen> createState() => _BlockedUsersScreenState();
}

class _BlockedUsersScreenState extends State<BlockedUsersScreen> {
  List<dynamic> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final res = await widget.api.get('/api/v1/users/me/blocked');
    setState(() => _items = (res['items'] as List?) ?? []);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Engellenenler')),
      body: _items.isEmpty
          ? const SalyaEmptyState(icon: Icons.check_circle_outline, title: 'Engellenen kimse yok', subtitle: 'Engellediğiniz kullanıcılar burada listelenir.')
          : ListView.builder(
              itemCount: _items.length,
              itemBuilder: (_, i) {
                final u = _items[i] as Map;
                return ListTile(
                  title: Text('@${u['username']}'),
                  trailing: TextButton(
                    onPressed: () async {
                      await widget.api.post('/api/v1/users/${u['id']}/block');
                      _load();
                    },
                    child: const Text('Engeli Kaldır'),
                  ),
                );
              },
            ),
    );
  }
}
