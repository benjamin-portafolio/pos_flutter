import 'dart:io';

/// Resolve the SDK interpreter, never launch flutter_tester or a shell wrapper.
String realDartExecutable() {
  final name = Platform.isWindows ? 'dart.exe' : 'dart';
  final configured = Platform.environment['DART_SDK'];
  if (configured != null) {
    final executable = File('$configured/bin/$name');
    if (!executable.existsSync()) {
      throw StateError('DART_SDK does not contain $name: $configured');
    }
    return executable.absolute.path;
  }
  // flutter_tester lives below the same Flutter bin/cache as dart-sdk.
  var directory = File(Platform.resolvedExecutable).parent;
  while (true) {
    final executable = File('${directory.path}/dart-sdk/bin/$name');
    if (executable.existsSync()) return executable.absolute.path;
    final parent = directory.parent;
    if (parent.path == directory.path) break;
    directory = parent;
  }
  throw StateError('Set DART_SDK to the verified Flutter Dart SDK directory.');
}
