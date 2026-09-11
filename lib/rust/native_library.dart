import 'dart:ffi';
import 'dart:io';

/// One lazy handle per isolate. Do not send library handles between isolates.
final _nativeLibrary = NativeLibraryLoader(Platform.operatingSystem);

DynamicLibrary get bakaNativeLibrary => _nativeLibrary.library;

/// Central platform policy, with injectable operations for host-side tests.
/// iOS requires the static archive and its exported ABI to be linked into the
/// app; process lookup alone does not perform or verify that integration.
class NativeLibraryLoader {
  NativeLibraryLoader(
    this.operatingSystem, {
    DynamicLibrary Function(String)? openLibrary,
    DynamicLibrary Function()? processLibrary,
  }) : _open = openLibrary ?? DynamicLibrary.open,
       _process = processLibrary ?? DynamicLibrary.process;

  final String operatingSystem;
  final DynamicLibrary Function(String) _open;
  final DynamicLibrary Function() _process;

  late final DynamicLibrary library = switch (operatingSystem) {
    'ios' => _process(),
    'android' || 'linux' => _open('libbaka_ffi.so'),
    'macos' => _open('libbaka_ffi.dylib'),
    'windows' => _open('baka_ffi.dll'),
    _ => throw UnsupportedError('Baka FFI platform: $operatingSystem'),
  };
}
