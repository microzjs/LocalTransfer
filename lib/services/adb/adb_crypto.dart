import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Pure-Dart RSA-2048 keypair & Android ADB public key / token signer.
class AdbKeyPair {
  static const _kStorageKey = 'lt_adb_rsa_keypair_v1';
  static const int _keyBits = 2048;
  static const int _keyBytes = 256;
  static const int _numWords = 64; // 2048 / 32

  // ASN.1 SHA-1 DigestInfo prefix expected by Android adbd
  static final Uint8List _sha1DigestInfo = Uint8List.fromList([
    0x30, 0x21, 0x30, 0x09, 0x06, 0x05, 0x2b, 0x0e,
    0x03, 0x02, 0x1a, 0x05, 0x00, 0x04, 0x14,
  ]);

  final BigInt modulus; // n
  final BigInt publicExponent; // e
  final BigInt privateExponent; // d

  const AdbKeyPair({
    required this.modulus,
    required this.publicExponent,
    required this.privateExponent,
  });

  /// Load persisted RSA-2048 keypair or generate & save a new one.
  static Future<AdbKeyPair> loadOrGenerate() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_kStorageKey);
    if (saved != null && saved.isNotEmpty) {
      try {
        final m = jsonDecode(saved) as Map<String, dynamic>;
        return AdbKeyPair(
          modulus: BigInt.parse(m['n'] as String, radix: 16),
          publicExponent: BigInt.parse(m['e'] as String, radix: 16),
          privateExponent: BigInt.parse(m['d'] as String, radix: 16),
        );
      } catch (_) {}
    }

    final generated = generateNew();
    await prefs.setString(
      _kStorageKey,
      jsonEncode({
        'n': generated.modulus.toRadixString(16),
        'e': generated.publicExponent.toRadixString(16),
        'd': generated.privateExponent.toRadixString(16),
      }),
    );
    return generated;
  }

  static AdbKeyPair generateNew() {
    final rnd = FortunaRandom();
    final secureRand = Random.secure();
    final seed = Uint8List.fromList(
      List<int>.generate(32, (_) => secureRand.nextInt(256)),
    );
    rnd.seed(KeyParameter(seed));

    final keyGen = RSAKeyGenerator()
      ..init(
        ParametersWithRandom(
          RSAKeyGeneratorParameters(BigInt.from(65537), _keyBits, 64),
          rnd,
        ),
      );
    final pair = keyGen.generateKeyPair();
    final pub = pair.publicKey;
    final priv = pair.privateKey;
    return AdbKeyPair(
      modulus: pub.modulus!,
      publicExponent: pub.publicExponent!,
      privateExponent: priv.privateExponent!,
    );
  }

  /// Sign a 20-byte ADB AUTH token using PKCS#1 v1.5 (without re-hashing token).
  Uint8List signToken(Uint8List token) {
    final digestAndToken = Uint8List(_sha1DigestInfo.length + token.length)
      ..setRange(0, _sha1DigestInfo.length, _sha1DigestInfo)
      ..setRange(_sha1DigestInfo.length, _sha1DigestInfo.length + token.length, token);

    final psLen = _keyBytes - 3 - digestAndToken.length;
    final em = Uint8List(_keyBytes);
    em[0] = 0x00;
    em[1] = 0x01;
    for (int i = 0; i < psLen; i++) {
      em[2 + i] = 0xFF;
    }
    em[2 + psLen] = 0x00;
    em.setRange(3 + psLen, _keyBytes, digestAndToken);

    final mInt = _bytesToBigIntBE(em);
    final sigInt = mInt.modPow(privateExponent, modulus);
    return _bigIntToBytesBE(sigInt, _keyBytes);
  }

  /// Build Android adbd's 524-byte RSAPublicKey struct, base64-encoded + NUL terminated.
  Uint8List encodeAdbPublicKey({String userHost = 'localtransfer@android'}) {
    final r32 = BigInt.one << 32;
    final n0 = modulus % r32;
    final n0Inv = (r32 - n0.modInverse(r32)) % r32;

    final r = BigInt.one << _keyBits;
    final rr = (r * r) % modulus;

    // 524 bytes: len(4) + n0inv(4) + n(256) + rr(256) + exponent(4)
    final buf = ByteData(524);
    int offset = 0;

    buf.setUint32(offset, _numWords, Endian.little);
    offset += 4;
    buf.setUint32(offset, n0Inv.toInt(), Endian.little);
    offset += 4;

    BigInt curN = modulus;
    for (int i = 0; i < _numWords; i++) {
      buf.setUint32(offset, (curN % r32).toInt(), Endian.little);
      offset += 4;
      curN = curN >> 32;
    }

    BigInt curRR = rr;
    for (int i = 0; i < _numWords; i++) {
      buf.setUint32(offset, (curRR % r32).toInt(), Endian.little);
      offset += 4;
      curRR = curRR >> 32;
    }

    buf.setUint32(offset, publicExponent.toInt(), Endian.little);

    final b64 = base64Encode(buf.buffer.asUint8List());
    return Uint8List.fromList([...utf8.encode('$b64 $userHost'), 0]);
  }

  static BigInt _bytesToBigIntBE(Uint8List bytes) {
    BigInt result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b);
    }
    return result;
  }

  static Uint8List _bigIntToBytesBE(BigInt value, int length) {
    final out = Uint8List(length);
    BigInt cur = value;
    for (int i = length - 1; i >= 0; i--) {
      out[i] = (cur & BigInt.from(0xFF)).toInt();
      cur = cur >> 8;
    }
    return out;
  }
}
