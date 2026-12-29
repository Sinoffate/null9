import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:null9/certificates/certificate.dart';

/// A certificate and its public key, from `certificates.txt`.
(CardCertificate, Uint8List) example(String name) =>
    (CardCertificate.read(_part(name, 1)), _part(name, 2));

Uint8List exampleDer(String name) => _part(name, 1);

Uint8List _part(String name, int index) {
  final line = File('test/certificates/certificates.txt')
      .readAsLinesSync()
      .firstWhere((line) => line.startsWith('$name '));
  return base64.decode(line.split(' ')[index]);
}
