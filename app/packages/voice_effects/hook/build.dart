import 'package:code_assets/code_assets.dart';
import 'package:flutter_rust_bridge_hooks/flutter_rust_bridge_hooks.dart';

/// Builds the Rust half, for every system.
///
/// It does not use the bridge. This builder is here because it also keeps the paths short
/// enough for Windows.
void main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  await FlutterRustBridgeNativeAssetsBuilder(
    assetName: 'src/library.dart',
    extraCargoBuildArgs: const ['--locked'],
    extraCargoEnvironmentVariables: {
      // One place for the tests and the app, or each would compile everything again.
      'CARGO_TARGET_DIR': input.packageRoot.resolve('rust/target').toFilePath(),
    },
  ).run(input: input, output: output);
});
