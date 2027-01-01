import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call_check/findings.dart';
import 'package:null9/call_check/this_device.dart';

void main() {
  test('Tells which way to the internet is used', () {
    const wifi = ConnectivityResult.wifi;
    const mobile = ConnectivityResult.mobile;
    expect(networkOf([wifi]), Network.wifi);
    expect(networkOf([mobile, wifi]), Network.wifi);
    expect(networkOf([mobile, ConnectivityResult.vpn]), Network.mobile);
    expect(networkOf([wifi, ConnectivityResult.ethernet]), Network.cable);
    expect(networkOf([ConnectivityResult.other]), isNull);
  });

  test('Calls the system by its name, and nothing more', () {
    expect(
      systemInWords('windows', '"Windows 10 Pro" 10.0 (Build 22631)'),
      'Windows 11',
    );
    expect(
      systemInWords('windows', '"Windows 10 Home" 10.0 (Build 19045)'),
      'Windows 10',
    );
    expect(systemInWords('linux', 'Linux 6.1 ann@desk #1'), 'Linux');
    expect(systemInWords('android', 'S928BXXU ann'), 'Android');
  });
}
