import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// The maths of pairing by comparing a 6-digit code. docs/SECURITY.md,
/// section 4, explains why an attacker in the middle can't make both devices
/// show the same code.
///
/// The initiator is the device where the user picked the other one.

/// A random number (32 bytes, hex) that is used for one pairing only.
String newPairingNonce() => _randomHex(32);

/// A name for one pairing (16 random bytes, hex) that only the two devices
/// know.
String newPairingSession() => _randomHex(16);

/// What the initiator sends first. It fixes [initiatorNonce] without giving
/// it away, so neither side can choose its nonce to get a certain code.
String pairingCommitment({
  required String initiatorId,
  required String responderId,
  required String initiatorNonce,
}) => _hash('cpclipboard-pair-commitment-v1', [
  initiatorId,
  responderId,
  initiatorNonce,
]).toString();

/// The 6 digits that both devices show.
String pairingCode({
  required String initiatorId,
  required String responderId,
  required String initiatorNonce,
  required String responderNonce,
}) {
  final hash = _hash('cpclipboard-pair-code-v1', [
    initiatorId,
    responderId,
    initiatorNonce,
    responderNonce,
  ]);
  // 48 bits are so many more than 6 digits that every code is equally likely.
  final number = hash.bytes
      .take(6)
      .fold(0, (number, byte) => number * 256 + byte);
  return '${number % 1000000}'.padLeft(6, '0');
}

/// SHA-256 of a label and some values. All values are hex of a fixed length
/// for each label, so they can't run into each other.
Digest _hash(String label, List<String> hexValues) =>
    sha256.convert(utf8.encode([label, ...hexValues].join('\n')));

String _randomHex(int bytes) {
  final random = Random.secure();
  return List.generate(
    bytes,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}
