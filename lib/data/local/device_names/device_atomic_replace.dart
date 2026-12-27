import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';

/// Windows explicitly replaces the destination; no delete/rename gap.
Future<void> deviceAtomicReplace(File source, File destination) async {
  if (!Platform.isWindows) {
    await source.rename(destination.path);
    return;
  }
  final kernel = DynamicLibrary.open('kernel32.dll');
  final move = kernel
      .lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32),
        int Function(Pointer<Utf16>, Pointer<Utf16>, int)
      >('MoveFileExW');
  final lastError = kernel.lookupFunction<Uint32 Function(), int Function()>(
    'GetLastError',
  );
  final from = source.absolute.path.toNativeUtf16(),
      to = destination.absolute.path.toNativeUtf16();
  try {
    if (move(from, to, 0x1 | 0x8) == 0) {
      final error = lastError();
      throw FileSystemException(
        'No se pudo reemplazar la configuración de nombres.',
        destination.path,
        OSError('MoveFileExW', error),
      );
    }
  } finally {
    calloc.free(from);
    calloc.free(to);
  }
}
