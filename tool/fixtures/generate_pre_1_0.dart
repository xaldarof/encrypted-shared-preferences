// Writes entries in the storage formats used before v1.0, reproducing the
// cipher code from git history, to test that migration reports them as
// unreadable instead of guessing:
//   2673fd2 (2023-01): AES-128-CBC, IV = first 16 chars of the key
//   64403e7 (2023-09): AES-128-CTR (SIC), IV = 16 zero bytes
//   fe2320a (2023-09): Salsa20, IV = first 8 chars of the key
// Run from the package root:  dart run tool/fixtures/generate_pre_1_0.dart
import 'dart:convert';
import 'dart:io';

import 'package:encrypt/encrypt.dart';

const _key = '1111111111111111';

String _cbc(String text) => Encrypter(AES(Key.fromUtf8(_key), mode: AESMode.cbc))
    .encrypt(text, iv: IV.fromUtf8(_key.substring(0, 16)))
    .base64;

String _zeroIvCtr(String text) =>
    Encrypter(AES(Key.fromUtf8(_key))).encrypt(text, iv: IV.fromLength(16)).base64;

String _salsa20(String text) => Encrypter(Salsa20(Key.fromUtf8(_key)))
    .encrypt(text, iv: IV.fromUtf8(_key.substring(0, 8)))
    .base64;

void main() {
  final entries = <String, String>{
    _cbc('cbc-name'): _cbc('cbc-value'),
    _zeroIvCtr('zero-iv-name'): _zeroIvCtr('zero-iv-value'),
    _salsa20('salsa-name'): _salsa20('salsa-value'),
  };
  File('test/fixtures/legacy_pre_1_0.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
    'writtenBy': 'cipher code of commits 2673fd2, 64403e7 and fe2320a',
    'key': _key,
    'sharedPreferences': entries,
  }));
}
