import 'package:flutter_rust_bridge_hooks/flutter_rust_bridge_hooks.dart';

/// Builds the call key library into the app.
void main(List<String> args) => build(args, (input, output) async {
  await const FlutterRustBridgeNativeAssetsBuilder(
    assetName: 'call/keys/frb_generated.io.dart',
    cratePath: '../call-keys/bridge',
    extraCargoBuildArgs: ['--locked'],
  ).run(input: input, output: output);
});
