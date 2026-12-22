import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Computes SHA-256 in a separate isolate so the UI stays smooth.
class Hasher {
  Hasher._(this._isolate, this._port, this._commands, this._replies) {
    _replies.listen((message) {
      if (message is String) {
        _results.removeAt(0).complete(message);
      } else {
        _pending--;
        final waiter = _waiter;
        if (waiter != null && _pending < _maxPending) {
          _waiter = null;
          waiter.complete();
        }
      }
    });
  }

  static const _maxPending = 16;

  final Isolate _isolate;
  final ReceivePort _port;
  final SendPort _commands;
  final Stream<Object?> _replies;
  final _results = <Completer<String>>[];
  int _pending = 0;
  Completer<void>? _waiter;

  static Future<Hasher> start() async {
    final port = ReceivePort();
    final isolate = await Isolate.spawn(_run, port.sendPort);
    final replies = port.asBroadcastStream();
    final commands = await replies.first as SendPort;
    return Hasher._(isolate, port, commands, replies);
  }

  /// Adds data to the current file. Waits when the worker falls behind.
  Future<void> add(Uint8List bytes) async {
    _pending++;
    _commands.send(bytes);
    if (_pending >= _maxPending) {
      await (_waiter ??= Completer<void>()).future;
    }
  }

  /// Returns the digest of the current file and starts a new one.
  Future<String> finish() {
    final result = Completer<String>();
    _results.add(result);
    _commands.send(null);
    return result.future;
  }

  void stop() {
    _isolate.kill(priority: Isolate.immediate);
    _port.close();
  }

  static void _run(SendPort replies) {
    final commands = ReceivePort();
    replies.send(commands.sendPort);
    var output = _DigestSink();
    var input = sha256.startChunkedConversion(output);
    commands.listen((message) {
      if (message is Uint8List) {
        input.add(message);
        replies.send(null);
      } else {
        input.close();
        replies.send(output.value.toString());
        output = _DigestSink();
        input = sha256.startChunkedConversion(output);
      }
    });
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
