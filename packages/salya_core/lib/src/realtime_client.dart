import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'api_client.dart';

/// Kalıcı WebSocket istemcisi: otomatik yeniden bağlanma, 20 sn ping ve merkezi olay yayını
class SalyaRealtimeClient {
  final SalyaApiClient api;
  final _controller = StreamController<Map<String, dynamic>>.broadcast();
  WebSocketChannel? _channel;
  StreamSubscription? _sub;
  Timer? _reconnectTimer;
  Timer? _pingTimer;
  bool _disposed = false;
  bool _connected = false;
  int _retryCount = 0;
  final _rng = Random();

  SalyaRealtimeClient(this.api);

  Stream<Map<String, dynamic>> get events => _controller.stream;
  bool get isConnected => _connected;

  void connect() {
    if (_disposed) return;
    if (api.accessToken == null || api.accessToken!.isEmpty) return;
    _cleanupSocket();
    try {
      final uri = Uri.parse(api.resolveWsUrl('/ws/realtime'));
      _channel = WebSocketChannel.connect(uri);
      _sub = _channel!.stream.listen(
        (raw) {
          _connected = true;
          _retryCount = 0;
          try {
            final data = jsonDecode(raw.toString());
            if (data is Map<String, dynamic>) {
              _controller.add(data);
            }
          } catch (_) {}
        },
        onError: (_) => _scheduleReconnect(),
        onDone: () => _scheduleReconnect(),
        cancelOnError: true,
      );
      _pingTimer?.cancel();
      _pingTimer = Timer.periodic(const Duration(seconds: 20), (_) {
        try {
          _channel?.sink.add(jsonEncode({'type': 'PING'}));
        } catch (_) {}
      });
    } catch (_) {
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    _connected = false;
    _cleanupSocket();
    if (_disposed || api.accessToken == null || api.accessToken!.isEmpty) return;
    _retryCount = (_retryCount + 1).clamp(1, 6);
    final baseMs = [1000, 2000, 3500, 5000, 6500, 8000][_retryCount - 1];
    final jitterMs = _rng.nextInt(1200);
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(milliseconds: baseMs + jitterMs), connect);
  }

  void _cleanupSocket() {
    _pingTimer?.cancel();
    _sub?.cancel();
    try {
      _channel?.sink.close();
    } catch (_) {}
    _channel = null;
    _sub = null;
  }

  void disconnect() {
    _reconnectTimer?.cancel();
    _connected = false;
    _cleanupSocket();
  }

  void dispose() {
    _disposed = true;
    disconnect();
    _controller.close();
  }
}
