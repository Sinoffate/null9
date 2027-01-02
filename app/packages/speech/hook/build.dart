import 'package:code_assets/code_assets.dart';
import 'package:flutter_rust_bridge_hooks/flutter_rust_bridge_hooks.dart';

/// Builds the Rust half. Phones do without it, because they have a part of their own in
/// SpeechChannel.kt.
///
/// It does not use the bridge. This builder is here because it also keeps the paths short
/// enough for Windows.
void main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  final system = input.config.code.targetOS;
  if (system != OS.linux && system != OS.windows) return;
  await FlutterRustBridgeNativeAssetsBuilder(
    assetName: 'src/library.dart',
    extraCargoBuildArgs: const ['--locked'],
    extraCargoEnvironmentVariables: {
      // One place for the tests and the app, or each would compile everything again.
      'CARGO_TARGET_DIR': input.packageRoot.resolve('rust/target').toFilePath(),
    },
  ).run(input: input, output: output);
});
