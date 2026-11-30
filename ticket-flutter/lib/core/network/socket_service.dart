import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import '../config/app_config.dart';

class SocketEvent {
  const SocketEvent(this.name, this.payload);

  final String name;
  final dynamic payload;
}

class SocketService {
  io.Socket? _socket;
  final _eventsController = StreamController<SocketEvent>.broadcast();

  Stream<SocketEvent> get events => _eventsController.stream;
  bool get isConnected => _socket?.connected ?? false;

  void connect({String? userId}) {
    if (_socket != null) {
      if (userId != null && userId.isNotEmpty) {
        _socket!.emit('join_user_room', userId);
      }
      return;
    }

    final socket = io.io(
      AppConfig.socketUrl,
      io.OptionBuilder()
          .setTransports(['polling', 'websocket'])
          .enableReconnection()
          .setTimeout(5000)
          .build(),
    );

    socket.onConnect((_) {
      if (userId != null && userId.isNotEmpty) {
        socket.emit('join_user_room', userId);
      }
      _eventsController.add(const SocketEvent('connect', null));
    });

    for (final eventName in const [
      'data_synced',
      'ticket_lock_changed',
      'ticket_updated',
      'sheet_presence_updated',
      'sheet_cell_updated',
      'notification_received',
    ]) {
      socket.on(eventName, (data) {
        _eventsController.add(SocketEvent(eventName, data));
      });
    }

    _socket = socket;
  }

  void emit(String event, [dynamic data]) {
    _socket?.emit(event, data);
  }

  void disconnect() {
    _socket?.disconnect();
    _socket?.dispose();
    _socket = null;
  }

  void dispose() {
    disconnect();
    _eventsController.close();
  }
}

final socketServiceProvider = Provider<SocketService>((ref) {
  final service = SocketService();
  ref.onDispose(service.dispose);
  return service;
});
