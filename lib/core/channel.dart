import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'errors.dart';

const maxJsonFrame = 1024 * 1024;
const maxDataFrame = 1024 * 1024;

sealed class Frame {
  const Frame();
}

class JsonFrame extends Frame {
  const JsonFrame(this.json);
  final Map<String, dynamic> json;

  String get type => json['t'] as String;
}

class DataFrame extends Frame {
  const DataFrame(this.bytes);
  final Uint8List bytes;
}

extension ProtocolMap on Map<String, dynamic> {
  T field<T>(String key) {
    final value = this[key];
    if (value is T) return value;
    throw LanDropException(ErrorCode.protocol, 'bad field $key');
  }
}

/// Length-prefixed frames over one TLS connection, with keep-alive.
class PeerChannel {
  PeerChannel(this.socket, {this.silenceLimit = const Duration(seconds: 20)})
    : _input = StreamIterator(socket) {
    socket.setOption(SocketOption.tcpNoDelay, true);
    // Write errors surface through flush(); this avoids an unhandled error.
    unawaited(socket.done.then((_) {}, onError: (_) {}));
    _pinger = Timer.periodic(silenceLimit ~/ 4, (_) {
      unawaited(send({'t': 'ping'}).catchError((_) {}));
    });
  }

  final SecureSocket socket;
  final Duration silenceLimit;
  final StreamIterator<Uint8List> _input;
  late final Timer _pinger;
  final _closed = Completer<void>();

  Uint8List _chunk = Uint8List(0);
  int _pos = 0;
  Future<void> _writes = Future.value();
  bool _reading = false;

  bool get isClosed => _closed.isCompleted;

  Future<void> send(Map<String, dynamic> json) =>
      _write(1, utf8.encode(jsonEncode(json)));

  Future<void> sendData(Uint8List bytes) => _write(2, bytes);

  Future<void> _write(int type, Uint8List payload) {
    // Writes are chained because a socket cannot be used during a flush.
    final result = _writes.then((_) async {
      if (isClosed) throw const LanDropException(ErrorCode.connectionLost);
      final header = ByteData(5)
        ..setUint32(0, payload.length)
        ..setUint8(4, type);
      try {
        socket.add(header.buffer.asUint8List());
        socket.add(payload);
        await Future.any([socket.flush(), _closed.future]);
      } catch (e) {
        throw LanDropException(ErrorCode.connectionLost, '$e');
      }
      if (isClosed) throw const LanDropException(ErrorCode.connectionLost);
    });
    _writes = result.catchError((_) {});
    return result;
  }

  /// Returns the next frame. Keep-alive frames are handled internally.
  Future<Frame> next() async {
    while (true) {
      final header = ByteData.sublistView(await _read(5));
      final length = header.getUint32(0);
      final type = header.getUint8(4);
      if (type == 2) {
        if (length > maxDataFrame) {
          throw const LanDropException(ErrorCode.protocol, 'data too large');
        }
        return DataFrame(await _read(length));
      }
      if (type != 1 || length > maxJsonFrame) {
        throw const LanDropException(ErrorCode.protocol, 'bad frame');
      }
      final bytes = await _read(length);
      final Object? json;
      try {
        json = jsonDecode(utf8.decode(bytes));
      } on FormatException {
        throw const LanDropException(ErrorCode.protocol, 'bad json');
      }
      if (json is! Map<String, dynamic> || json['t'] is! String) {
        throw const LanDropException(ErrorCode.protocol, 'bad message');
      }
      if (json['t'] == 'ping') continue;
      return JsonFrame(json);
    }
  }

  /// Returns the next message and turns `error` and `cancel` into exceptions.
  Future<JsonFrame> nextJson([String? expected]) async {
    final frame = await next();
    if (frame is! JsonFrame) {
      throw const LanDropException(ErrorCode.protocol, 'unexpected data');
    }
    throwIfFailure(frame);
    if (expected != null && frame.type != expected) {
      throw LanDropException(ErrorCode.protocol, 'expected $expected');
    }
    return frame;
  }

  static void throwIfFailure(JsonFrame frame) {
    if (frame.type == 'error') {
      throw LanDropException(ErrorCode.parse(frame.json['code']), 'remote');
    }
    if (frame.type == 'cancel') {
      throw const LanDropException(ErrorCode.cancelled, 'remote');
    }
  }

  Future<Uint8List> _read(int count) async {
    if (_chunk.length - _pos >= count) {
      final view = Uint8List.sublistView(_chunk, _pos, _pos + count);
      _pos += count;
      return view;
    }
    final out = Uint8List(count);
    var filled = 0;
    while (filled < count) {
      if (_pos == _chunk.length) {
        await _fill();
        continue;
      }
      final available = _chunk.length - _pos;
      final take = available < count - filled ? available : count - filled;
      out.setRange(filled, filled + take, _chunk, _pos);
      _pos += take;
      filled += take;
    }
    return out;
  }

  Future<void> _fill() async {
    final bool more;
    _reading = true;
    try {
      more = await _input.moveNext().timeout(silenceLimit);
    } catch (e) {
      destroy();
      throw LanDropException(ErrorCode.connectionLost, '$e');
    } finally {
      _reading = false;
    }
    if (!more) {
      destroy();
      throw const LanDropException(ErrorCode.connectionLost, 'closed');
    }
    _chunk = _input.current;
    _pos = 0;
  }

  /// Delivers [last] if possible, then closes the connection.
  Future<void> closeWith(Map<String, dynamic> last) async {
    try {
      await send(last).timeout(const Duration(seconds: 3));
      await socket.close().timeout(const Duration(seconds: 3));
      // Lets the peer read the message before the socket is torn down.
      if (_reading) {
        await Future.any([
          _closed.future,
          Future<void>.delayed(const Duration(seconds: 2)),
        ]);
      } else {
        while (await _input.moveNext().timeout(const Duration(seconds: 2))) {}
      }
    } catch (_) {
      // The peer is gone or slow; there is nobody left to inform.
    }
    destroy();
  }

  void destroy() {
    if (isClosed) return;
    _closed.complete();
    _pinger.cancel();
    socket.destroy();
  }
}
