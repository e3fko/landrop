import 'dart:io';

/// Every failure the user can see. The UI maps each code to a clear message.
enum ErrorCode {
  noNetwork,
  differentNetwork,
  unreachable,
  portBlocked,
  diskFull,
  connectionLost,
  notPaired,
  wrongDevice,
  declined,
  cancelled,
  checksum,
  protocol,
  versionMismatch,
  storage,
  sourceUnavailable,
  busy,
  pairingRejected,
  pairingExpired;

  static ErrorCode parse(Object? value) => ErrorCode.values.firstWhere(
    (e) => e.name == value,
    orElse: () => ErrorCode.protocol,
  );
}

class LanDropException implements Exception {
  const LanDropException(this.code, [this.detail]);

  final ErrorCode code;
  final String? detail;

  @override
  String toString() =>
      'LanDropException(${code.name}${detail == null ? '' : ': $detail'})';
}

/// ENOSPC, ERROR_HANDLE_DISK_FULL and ERROR_DISK_FULL.
bool isDiskFull(FileSystemException e) {
  final code = e.osError?.errorCode;
  return Platform.isWindows ? code == 112 || code == 39 : code == 28;
}

/// Converts a local file error into the matching user-facing error.
LanDropException storageError(Object e) {
  if (e is LanDropException) return e;
  if (e is FileSystemException && isDiskFull(e)) {
    return const LanDropException(ErrorCode.diskFull);
  }
  return LanDropException(ErrorCode.storage, '$e');
}
