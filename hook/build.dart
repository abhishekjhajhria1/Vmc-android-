// Build hook: compiles the Rust motion engine in `rust/` with Cargo and
// bundles the resulting shared library with the app.
//
// Flutter runs this automatically for `flutter run`, `flutter build` and
// `flutter test`. Requirements: a Rust toolchain (https://rustup.rs) and, for
// Android, the targets from `rustup target add aarch64-linux-android
// armv7-linux-androideabi x86_64-linux-android`.

import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

const _crateName = 'vmc_core';

/// Must match `@DefaultAsset` in lib/src/engine/native.dart.
const _assetName = 'src/engine/native.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;

    final code = input.config.code;
    final os = code.targetOS;
    final triple = _rustTriple(os, code.targetArchitecture);
    final crateDir = input.packageRoot.resolve('rust/');
    final targetDir = input.outputDirectoryShared.resolve('cargo/');

    final environment = <String, String>{};
    if (os == OS.android) {
      final compiler = code.cCompiler?.compiler;
      if (compiler == null) {
        throw BuildError(
          message:
              'The Android NDK was not found. Install it with Android '
              'Studio (SDK Manager > SDK Tools > NDK) and try again.',
        );
      }
      final api = code.android.targetNdkApi;
      final key = triple.toUpperCase().replaceAll('-', '_');
      final is64Bit =
          code.targetArchitecture == Architecture.arm64 ||
          code.targetArchitecture == Architecture.x64;
      environment['CARGO_TARGET_${key}_LINKER'] = compiler.toFilePath();
      environment['CARGO_TARGET_${key}_RUSTFLAGS'] = [
        '-C link-arg=--target=${_clangTriple(code.targetArchitecture)}$api',
        // Google Play requires 16 KB page alignment for 64-bit libraries.
        if (is64Bit) '-C link-arg=-Wl,-z,max-page-size=16384',
      ].join(' ');
    }

    final cargo = _findCargo();
    final result = await Process.run(cargo, [
      'build',
      '--release',
      '--locked',
      '--target',
      triple,
      '--manifest-path',
      crateDir.resolve('Cargo.toml').toFilePath(),
      '--target-dir',
      targetDir.toFilePath(),
    ], environment: environment);
    if (result.exitCode != 0) {
      final missingTarget = '${result.stderr}'.contains('target may not be installed');
      throw BuildError(
        message: [
          'Building the Rust motion engine failed (cargo exit code ${result.exitCode}).',
          if (missingTarget) 'Fix: rustup target add $triple',
          '${result.stderr}',
        ].join('\n'),
      );
    }

    final library = targetDir.resolve('$triple/release/${os.dylibFileName(_crateName)}');
    if (!File.fromUri(library).existsSync()) {
      throw BuildError(message: 'Cargo finished but $library is missing.');
    }

    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: _assetName,
        linkMode: DynamicLoadingBundled(),
        file: library,
      ),
    );
    output.dependencies.addAll([
      crateDir.resolve('Cargo.toml'),
      crateDir.resolve('Cargo.lock'),
      crateDir.resolve('src/'),
    ]);
  });
}

String _rustTriple(OS os, Architecture arch) {
  final triple = switch ((os, arch)) {
    (OS.android, Architecture.arm64) => 'aarch64-linux-android',
    (OS.android, Architecture.arm) => 'armv7-linux-androideabi',
    (OS.android, Architecture.x64) => 'x86_64-linux-android',
    (OS.android, Architecture.ia32) => 'i686-linux-android',
    (OS.linux, Architecture.x64) => 'x86_64-unknown-linux-gnu',
    (OS.linux, Architecture.arm64) => 'aarch64-unknown-linux-gnu',
    (OS.macOS, Architecture.arm64) => 'aarch64-apple-darwin',
    (OS.macOS, Architecture.x64) => 'x86_64-apple-darwin',
    (OS.windows, Architecture.x64) => 'x86_64-pc-windows-msvc',
    (OS.windows, Architecture.arm64) => 'aarch64-pc-windows-msvc',
    _ => null,
  };
  if (triple == null) {
    throw BuildError(message: 'Unsupported target for the Rust engine: $os $arch');
  }
  return triple;
}

/// The NDK clang `--target` prefix; the API level is appended.
String _clangTriple(Architecture arch) => switch (arch) {
  Architecture.arm64 => 'aarch64-linux-android',
  Architecture.arm => 'armv7a-linux-androideabi',
  Architecture.x64 => 'x86_64-linux-android',
  Architecture.ia32 => 'i686-linux-android',
  _ => throw BuildError(message: 'Unsupported Android architecture: $arch'),
};

/// Hooks run with a reduced environment, so look in rustup's default
/// location if `cargo` is not on PATH.
String _findCargo() {
  final exe = Platform.isWindows ? 'cargo.exe' : 'cargo';
  final separator = Platform.isWindows ? ';' : ':';
  final path = Platform.environment['PATH'] ?? '';
  for (final dir in path.split(separator)) {
    if (dir.isNotEmpty && File('$dir${Platform.pathSeparator}$exe').existsSync()) {
      return '$dir${Platform.pathSeparator}$exe';
    }
  }
  final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
  if (home != null) {
    final candidate = File([home, '.cargo', 'bin', exe].join(Platform.pathSeparator));
    if (candidate.existsSync()) return candidate.path;
  }
  throw BuildError(
    message: 'Cargo (Rust) was not found. Install Rust from https://rustup.rs and try again.',
  );
}
