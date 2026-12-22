import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'channel.dart';
import 'errors.dart';
import 'files.dart';

/// Writes JSON so that a crash never leaves a half-written file.
class JsonFile {
  JsonFile(this.file);
  final File file;
  Future<void> _last = Future.value();

  Object? readSync() {
    try {
      return file.existsSync() ? jsonDecode(file.readAsStringSync()) : null;
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> write(Object? value) {
    final text = jsonEncode(value);
    final result = _last.then((_) async {
      await file.parent.create(recursive: true);
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(text, flush: true);
      await temp.rename(file.path);
    });
    _last = result.catchError((_) {});
    return result;
  }
}

class Peer {
  Peer({
    required this.fingerprint,
    required this.name,
    required this.platform,
    this.autoAccept = false,
    this.address,
    this.port = 0,
  });

  final String fingerprint;
  String name;
  String platform;
  bool autoAccept;

  /// Last known address, used when discovery does not work.
  String? address;
  int port;

  Map<String, dynamic> toJson() => {
    'fingerprint': fingerprint,
    'name': name,
    'platform': platform,
    'autoAccept': autoAccept,
    'address': address,
    'port': port,
  };

  factory Peer.fromJson(Map<String, dynamic> json) => Peer(
    fingerprint: json.field('fingerprint'),
    name: json.field('name'),
    platform: json.field('platform'),
    autoAccept: json.field('autoAccept'),
    address: json.field('address'),
    port: json.field('port'),
  );
}

class PeerStore extends ChangeNotifier {
  PeerStore(Directory dir) : _file = JsonFile(File('${dir.path}/peers.json')) {
    final json = _file.readSync();
    if (json is List) {
      for (final item in json) {
        final peer = Peer.fromJson(item as Map<String, dynamic>);
        _peers[peer.fingerprint] = peer;
      }
    }
  }

  final JsonFile _file;
  final _peers = <String, Peer>{};

  List<Peer> get all => List.unmodifiable(_peers.values);
  Peer? operator [](String fingerprint) => _peers[fingerprint];

  Future<void> save(Peer peer) {
    _peers[peer.fingerprint] = peer;
    return _changed();
  }

  Future<void> remove(String fingerprint) {
    _peers.remove(fingerprint);
    return _changed();
  }

  Future<void> _changed() {
    notifyListeners();
    return _file.write([for (final peer in _peers.values) peer.toJson()]);
  }
}

/// Progress of one incoming transfer, stored as an append-only log.
class IncomingJournal {
  IncomingJournal._(this._file, this.peer, this.peerName, this.entries);

  final File _file;
  final String peer;
  final String peerName;
  final List<FileEntry> entries;

  /// Kept open, because opening a file for every line is slow on Windows.
  RandomAccessFile? _log;

  /// Partial files by entry index.
  final parts = <int, String>{};

  /// Final locations by entry index.
  final done = <int, String>{};

  static File _path(Directory dir, String id) =>
      File('${dir.path}/incoming/$id.jsonl');

  static Future<IncomingJournal> create(
    Directory dir,
    String id,
    String peer,
    String peerName,
    List<FileEntry> entries,
  ) async {
    final journal = IncomingJournal._(_path(dir, id), peer, peerName, entries);
    await journal._file.parent.create(recursive: true);
    await journal._file.writeAsString(
      '${jsonEncode({'peer': peer, 'name': peerName, 'entries': entries})}\n',
      flush: true,
    );
    return journal;
  }

  static Future<IncomingJournal?> load(Directory dir, String id) =>
      _load(_path(dir, id));

  static Future<IncomingJournal?> _load(File file) async {
    if (!await file.exists()) return null;
    try {
      final lines = await file.readAsLines();
      final head = jsonDecode(lines.first) as Map<String, dynamic>;
      final journal = IncomingJournal._(
        file,
        head.field('peer'),
        head.field('name'),
        [
          for (final e in head.field<List>('entries'))
            FileEntry.fromJson(e as Map<String, dynamic>),
        ],
      );
      for (final line in lines.skip(1)) {
        final Map<String, dynamic> event;
        try {
          event = jsonDecode(line) as Map<String, dynamic>;
        } on FormatException {
          break; // The last line was cut off by a crash.
        }
        final index = event.field<int>('i');
        final part = event['part'] as String?;
        final location = event['done'] as String?;
        if (location != null) {
          journal.done[index] = location;
          journal.parts.remove(index);
        } else if (part != null) {
          journal.parts[index] = part;
        } else {
          journal.parts.remove(index);
        }
      }
      return journal;
    } catch (_) {
      // An unreadable journal only means the transfer starts from zero.
      return null;
    }
  }

  Future<void> _append(Map<String, dynamic> event) async {
    final log = _log ??= await _file.open(mode: FileMode.append);
    await log.writeString('${jsonEncode(event)}\n');
  }

  Future<void> close() async {
    await _log?.close();
    _log = null;
  }

  Future<void> setPart(int index, String ref) {
    parts[index] = ref;
    return _append({'i': index, 'part': ref});
  }

  Future<void> clearPart(int index) {
    parts.remove(index);
    return _append({'i': index});
  }

  Future<void> setDone(int index, String location) {
    parts.remove(index);
    done[index] = location;
    return _append({'i': index, 'done': location});
  }

  Future<void> delete() async {
    await close();
    if (await _file.exists()) await _file.delete();
  }

  /// Removes partial files of transfers nobody resumed for a week.
  static Future<void> cleanUp(Directory dir, ReceiveStorage storage) async {
    final folder = Directory('${dir.path}/incoming');
    if (!await folder.exists()) return;
    final limit = DateTime.now().subtract(const Duration(days: 7));
    await for (final file in folder.list()) {
      if (file is! File || (await file.lastModified()).isAfter(limit)) continue;
      final journal = await _load(file);
      for (final ref in journal?.parts.values ?? const <String>[]) {
        try {
          await storage.discard(ref);
        } catch (_) {
          // The drive or permission may be gone; the journal still expires.
        }
      }
      await file.delete();
    }
  }
}

/// Outgoing transfers that can be resumed after an app restart.
class OutgoingStore {
  OutgoingStore(Directory dir) : _dir = Directory('${dir.path}/outgoing');
  final Directory _dir;

  File _path(String id) => File('${_dir.path}/$id.json');

  Future<void> save(String id, Peer peer, List<SourceItem> items) =>
      JsonFile(_path(id))
          .write({'peer': peer.fingerprint, 'name': peer.name, 'items': items});

  Future<void> delete(String id) async {
    final file = _path(id);
    if (await file.exists()) await file.delete();
  }

  Future<List<(String, String, String, List<SourceItem>)>> loadAll() async {
    final result = <(String, String, String, List<SourceItem>)>[];
    if (!await _dir.exists()) return result;
    final limit = DateTime.now().subtract(const Duration(days: 7));
    await for (final file in _dir.list()) {
      if (file is! File || !file.path.endsWith('.json')) continue;
      if ((await file.lastModified()).isBefore(limit)) {
        await file.delete();
        continue;
      }
      final json = JsonFile(file).readSync();
      if (json is! Map<String, dynamic>) continue;
      try {
        result.add((
          file.uri.pathSegments.last.replaceAll('.json', ''),
          json.field('peer'),
          json.field('name'),
          [
            for (final item in json.field<List>('items'))
              SourceItem.fromJson(item as Map<String, dynamic>),
          ],
        ));
      } on LanDropException {
        await file.delete();
      }
    }
    return result;
  }
}

class HistoryFile {
  const HistoryFile(this.name, this.size, this.location);
  final String name;
  final int size;
  final String location;

  Map<String, dynamic> toJson() => {'n': name, 's': size, 'l': location};
}

class HistoryRecord {
  const HistoryRecord({
    required this.outgoing,
    required this.peerName,
    required this.time,
    required this.status,
    required this.count,
    required this.bytes,
    required this.files,
  });

  final bool outgoing;
  final String peerName;
  final DateTime time;
  final String status;
  final int count;
  final int bytes;

  /// The first files of the transfer; very large folders are not listed fully.
  final List<HistoryFile> files;

  Map<String, dynamic> toJson() => {
    'out': outgoing,
    'peer': peerName,
    'time': time.millisecondsSinceEpoch,
    'status': status,
    'count': count,
    'bytes': bytes,
    'files': files,
  };

  factory HistoryRecord.fromJson(Map<String, dynamic> json) => HistoryRecord(
    outgoing: json.field('out'),
    peerName: json.field('peer'),
    time: DateTime.fromMillisecondsSinceEpoch(json.field('time')),
    status: json.field('status'),
    count: json.field('count'),
    bytes: json.field('bytes'),
    files: [
      for (final f in json.field<List>('files'))
        HistoryFile(f['n'] as String, f['s'] as int, f['l'] as String),
    ],
  );
}

class HistoryStore extends ChangeNotifier {
  HistoryStore(Directory dir)
    : _file = JsonFile(File('${dir.path}/history.json')) {
    final json = _file.readSync();
    if (json is List) {
      records.addAll(
        json.map((e) => HistoryRecord.fromJson(e as Map<String, dynamic>)),
      );
    }
  }

  static const maxRecords = 300;
  static const maxFiles = 100;

  final JsonFile _file;
  final records = <HistoryRecord>[];

  Future<void> add(HistoryRecord record) {
    records.insert(0, record);
    if (records.length > maxRecords) records.length = maxRecords;
    notifyListeners();
    return _file.write(records);
  }

  Future<void> clear() {
    records.clear();
    notifyListeners();
    return _file.write(records);
  }
}
