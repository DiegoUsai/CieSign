import 'dart:io';

import 'package:firmami_brand/firmami_brand.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la versione mostrata coincide con il pubspec', () {
    final v = RegExp(r'^version: ([\d.]+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1);
    expect(FirmamiInfo.version, v);
  });

  test('le licenze incluse nelle app sono quelle del repository', () {
    expect(
      File('../packages/firmami_brand/assets/THIRD_PARTY_NOTICES.md').readAsStringSync(),
      File('../THIRD_PARTY_NOTICES.md').readAsStringSync(),
    );
  });
}
