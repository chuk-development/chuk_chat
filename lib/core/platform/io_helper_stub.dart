// lib/core/platform/io_helper_stub.dart
// Web stub - provides no-op implementations for dart:io types

import 'dart:typed_data';

/// Stub File class for web
class File {
  final String path;
  File(this.path);
  Future<bool> exists() async => false;
  bool existsSync() => false;
  Future<int> length() async => 0;
  Future<DateTime> lastModified() async =>
      DateTime.fromMillisecondsSinceEpoch(0);
  int lengthSync() => 0;
  Future<Uint8List> readAsBytes() async => Uint8List(0);
  Uint8List readAsBytesSync() => Uint8List(0);
  Future<String> readAsString() async => '';
  String readAsStringSync() => '';
  Future<File> writeAsBytes(List<int> bytes, {bool flush = false}) async =>
      this;
  Future<File> writeAsString(String contents, {bool flush = false}) async =>
      this;
  Future<void> delete({bool recursive = false}) async {}
  Future<File> rename(String newPath) async => File(newPath);
  Stream<List<int>> openRead([int? start, int? end]) => Stream.empty();
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async =>
      throw UnsupportedError('No file system on web');
}

/// Stub FileMode for web
class FileMode {
  const FileMode._();
  static const FileMode read = FileMode._();
  static const FileMode write = FileMode._();
}

/// Stub RandomAccessFile for web
class RandomAccessFile {
  Future<RandomAccessFile> writeFrom(List<int> buffer) async => this;
  Future<RandomAccessFile> flush() async => this;
  Future<void> close() async {}
}

/// Stub Directory class for web
class Directory {
  final String path;
  Directory(this.path);
  Future<bool> exists() async => false;
  bool existsSync() => false;
  Future<Directory> create({bool recursive = false}) async => this;
  Future<void> delete({bool recursive = false}) async {}
  Stream<Object> list({bool recursive = false, bool followLinks = true}) =>
      const Stream<Object>.empty();
}

/// Stub Platform class for web
class Platform {
  static const bool isAndroid = false;
  static const bool isIOS = false;
  static const bool isMacOS = false;
  static const bool isWindows = false;
  static const bool isLinux = false;
  static const String pathSeparator = '/';
  static final Map<String, String> environment = {};
  static String get operatingSystem => 'web';
}

/// Stub ProcessResult for web
class ProcessResult {
  final int exitCode;
  final dynamic stdout;
  final dynamic stderr;
  final int pid;
  ProcessResult(this.pid, this.exitCode, this.stdout, this.stderr);
}

/// Stub Process class for web
class Process {
  static ProcessResult runSync(String executable, List<String> arguments) {
    throw UnsupportedError('Process.runSync is not supported on web');
  }
}

/// Stub IOException for web: the common type of every I/O failure, as in
/// dart:io, so a `catch` can name "the network failed" on every platform.
abstract class IOException implements Exception {}

/// Stub SocketException for web
class SocketException implements IOException {
  final String message;
  const SocketException(this.message);
  @override
  String toString() => 'SocketException: $message';
}

/// Stub HttpException for web
class HttpException implements IOException {
  final String message;
  const HttpException(this.message);
  @override
  String toString() => 'HttpException: $message';
}
