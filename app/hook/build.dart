import 'dart:io';

import 'package:flutter_rust_bridge_hooks/flutter_rust_bridge_hooks.dart';

/// OpenSSL, which seals the stored private messages, needs a whole Perl to build. The one that
/// comes with Git for Windows lacks parts, and is often found first.
final _windowsPerl = File(r'C:\Strawberry\perl\bin\perl.exe');

/// Builds the call key library into the app.
void main(List<String> args) => build(args, (input, output) async {
  await FlutterRustBridgeNativeAssetsBuilder(
    assetName: 'call/keys/frb_generated.io.dart',
    cratePath: '../call-keys/bridge',
    extraCargoBuildArgs: const ['--locked'],
    extraCargoEnvironmentVariables: {
      if (Platform.isWindows && _windowsPerl.existsSync())
        'OPENSSL_SRC_PERL': _windowsPerl.path,
    },
  ).run(input: input, output: output);
});
