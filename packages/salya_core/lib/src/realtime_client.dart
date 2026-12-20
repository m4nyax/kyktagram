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
    unawaited(_connectSecure());
  }

  Future<void> _connectSecure() async {
    if (_disposed) return;
    final currentToken = api.accessToken;
    if (currentToken == null || currentToken.isEmpty) return;
    try {
      final ticket = await api.fetchWsTicket();
      if (_disposed || api.accessToken == null || api.accessToken!.isEmpty) return;

      final bool useHandshakeAuth = ticket == null || ticket.isEmpty;
      final uri = Uri.parse(
        useHandshakeAuth
            ? api.resolveWsBareUrl('/ws/realtime')
            : api.resolveWsTicketUrl('/ws/realtime', ticket),
      );
      final ch = WebSocketChannel.connect(uri);
      _channel = ch;

      _sub = ch.stream.listen(
        (raw) {
          if (!identical(_channel, ch) || _disposed) return;
          _connected = true;
          _retryCount = 0;
          try {
            final data = jsonDecode(raw.toString());
            if (data is Map<String, dynamic> && !_controller.isClosed) {
              _controller.add(data);
            }
          } catch (_) {}
        },
        onError: (_) {
          if (identical(_channel, ch)) _scheduleReconnect();
        },
        onDone: () {
          if (identical(_channel, ch)) _scheduleReconnect();
        },
        cancelOnError: true,
      );

      unawaited(
        ch.ready.then(
          (_) {
            if (!identical(_channel, ch) || _disposed) return;
            if (useHandshakeAuth && api.accessToken != null && api.accessToken!.isNotEmpty) {
              try {
                ch.sink.add(jsonEncode({'type': 'AUTH', 'token': api.accessToken}));
              } catch (_) {}
            }
            _connected = true;
            _retryCount = 0;
            _pingTimer?.cancel();
            _pingTimer = Timer.periodic(const Duration(seconds: 20), (_) {
              if (!identical(_channel, ch) || _disposed || !_connected) return;
              try {
                ch.sink.add(jsonEncode({'type': 'PING'}));
              } catch (_) {}
            });
          },
          onError: (_) {
            if (identical(_channel, ch)) _scheduleReconnect();
          },
        ),
      );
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
    _pingTimer = null;
    _sub?.cancel();
    _sub = null;
    final ch = _channel;
    _channel = null;
    if (ch != null) {
      try {
        unawaited(ch.sink.close().catchError((_) {}));
      } catch (_) {}
    }
  }

  void disconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _connected = false;
    _cleanupSocket();
  }

  void dispose() {
    _disposed = true;
    disconnect();
    _controller.close();
  }
}
