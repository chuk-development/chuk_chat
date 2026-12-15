// lib/core/files/path_provider_stub.dart
// Web stub for package:path_provider
import 'package:chuk_chat/core/platform/io_helper.dart';

Future<Directory> getTemporaryDirectory() async => Directory('/tmp');
Future<Directory> getApplicationDocumentsDirectory() async => Directory('/tmp');
Future<Directory> getApplicationSupportDirectory() async => Directory('/tmp');
