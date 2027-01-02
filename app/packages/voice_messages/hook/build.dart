import 'package:code_assets/code_assets.dart';
import 'package:flutter_rust_bridge_hooks/flutter_rust_bridge_hooks.dart';

/// Builds the Rust half, with Opus inside.
///
/// It does not use the bridge. This builder is here because it also keeps the paths short
/// enough for Windows.
void main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  final code = input.config.code;
  await FlutterRustBridgeNativeAssetsBuilder(
    assetName: 'src/library.dart',
    extraCargoBuildArgs: const ['--locked'],
    extraCargoEnvironmentVariables: {
      // One place for the tests and the app, or each would compile everything again.
      'CARGO_TARGET_DIR': input.packageRoot.resolve('rust/target').toFilePath(),
      if (code.targetOS == OS.android) ...{
        'ANDROID_NDK_HOME': _ndkOf(code.cCompiler!.compiler),
        'ANDROID_PLATFORM': 'android-${code.android.targetNdkApi}',
      },
    },
  ).run(input: input, output: output);
});

/// The folder of the NDK that [compiler] is in. The C code of Opus is built with CMake, which
/// needs a file from there.
String _ndkOf(Uri compiler) {
  final path = compiler.toFilePath();
  final end = path.indexOf(RegExp(r'[/\\]toolchains[/\\]llvm[/\\]'));
  if (end < 0) throw StateError('This is no compiler of an NDK: $path');
  return path.substring(0, end);
}
