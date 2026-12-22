import 'dart:async';

import 'package:flutter/foundation.dart';

import 'errors.dart';
import 'files.dart';

enum TransferStatus {
  connecting,
  waiting,
  active,
  retrying,

  /// Stopped by a connection problem; can continue later.
  interrupted,
  completed,
  failed,
  declined,
  cancelled;

  bool get isFinal =>
      this == completed ||
      this == failed ||
      this == declined ||
      this == cancelled;

  bool get isRunning =>
      this == connecting ||
      this == waiting ||
      this == active ||
      this == retrying;
}

/// Observable state of one transfer in either direction.
class Transfer extends ChangeNotifier {
  Transfer({
    required this.id,
    required this.outgoing,
    required this.peer,
    required this.peerName,
    required this.entries,
    this._status = TransferStatus.connecting,
  }) : totalBytes = entries.fold(0, (sum, e) => sum + e.size),
       fileCount = entries.where((e) => !e.isDir).length;

  final String id;
  final bool outgoing;
  final String peer;
  final String peerName;
  final List<FileEntry> entries;
  final int totalBytes;
  final int fileCount;

  /// Final location of each finished file, by entry index.
  final locations = <int, String>{};

  TransferStatus _status;
  ErrorCode? error;
  String? currentFile;
  int doneBytes = 0;
  int doneFiles = 0;

  final _samples = <(DateTime, int)>[];
  DateTime _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);
  final _cancel = Completer<void>();

  TransferStatus get status => _status;
  bool get isCancelled => _cancel.isCompleted;
  Future<void> get cancelled => _cancel.future;

  double get progress => totalBytes == 0
      ? (_status == TransferStatus.completed ? 1 : 0)
      : (doneBytes / totalBytes).clamp(0, 1).toDouble();

  /// Bytes per second over the last few seconds.
  double get speed {
    if (_status != TransferStatus.active || _samples.length < 2) return 0;
    final (t0, b0) = _samples.first;
    final (t1, b1) = _samples.last;
    final ms = t1.difference(t0).inMilliseconds;
    return ms <= 0 || b1 <= b0 ? 0 : (b1 - b0) * 1000 / ms;
  }

  Duration? get remaining {
    final bytesPerSecond = speed;
    if (bytesPerSecond <= 0) return null;
    return Duration(
      seconds: ((totalBytes - doneBytes) / bytesPerSecond).ceil(),
    );
  }

  void setStatus(TransferStatus value, [ErrorCode? reason]) {
    _status = value;
    error = reason;
    _samples.clear();
    notifyListeners();
  }

  void setProgress(int bytes) {
    doneBytes = bytes;
    final now = DateTime.now();
    if (now.difference(_lastNotify) < const Duration(milliseconds: 200)) return;
    _lastNotify = now;
    _samples.add((now, bytes));
    while (now.difference(_samples.first.$1) > const Duration(seconds: 4)) {
      _samples.removeAt(0);
    }
    notifyListeners();
  }

  void cancel() {
    if (!_cancel.isCompleted) _cancel.complete();
  }
}

/// A transfer request the user has to accept or decline.
class IncomingOffer {
  IncomingOffer(this.transfer);

  final Transfer transfer;
  final _answer = Completer<bool>();
  final _closed = Completer<void>();

  Future<bool> get answer => _answer.future;

  /// The answer, or null when the question was closed without one.
  Future<bool?> get answerOrNull async =>
      _answer.isCompleted ? await _answer.future : null;

  /// Completes when the question no longer matters.
  Future<void> get closed => _closed.future;
  bool get isClosed => _closed.isCompleted;

  void respond(bool accept) {
    if (!_answer.isCompleted) _answer.complete(accept);
    close();
  }

  void close() {
    if (!_closed.isCompleted) _closed.complete();
  }
}

/// A 6-digit code both users have to compare.
class PairPrompt {
  PairPrompt({required this.code, required this.name, required this.platform});

  final String code;
  final String name;
  final String platform;
  final _answer = Completer<bool>();
  final _closed = Completer<void>();

  Future<bool> get answer => _answer.future;
  Future<void> get closed => _closed.future;
  bool get isClosed => _closed.isCompleted;

  void respond(bool matches) {
    if (!_answer.isCompleted) _answer.complete(matches);
  }

  void close() {
    if (!_closed.isCompleted) _closed.complete();
  }
}
