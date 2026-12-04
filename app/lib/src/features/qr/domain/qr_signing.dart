import 'package:cryptography/cryptography.dart';

import 'base64url.dart';
import 'qr_document.dart';

/// The device key pair used to sign online codes and the ID of its registered
/// public half.
class QrSigningKey {
  const QrSigningKey({
    required SimpleKeyPair keyPair,
    required String keyId,
    required String publicKey,
  }) : this._(keyId, publicKey, keyPair, null);

  const QrSigningKey.withSigner({
    required String keyId,
    required String publicKey,
    required Future<List<int>> Function(List<int>) sign,
  }) : this._(keyId, publicKey, null, sign);

  const QrSigningKey._(this.keyId, this.publicKey, this._keyPair, this._sign);

  final SimpleKeyPair? _keyPair;
  final Future<List<int>> Function(List<int>)? _sign;

  Future<List<int>> sign(List<int> bytes, {Ed25519? algorithm}) async {
    final sign = _sign;
    if (sign != null) return sign(bytes);
    return (await (algorithm ?? Ed25519()).sign(
      bytes,
      keyPair: _keyPair!,
    )).bytes;
  }

  /// Server ID of the registered public key, sent inside signed payloads.
  final String keyId;

  /// Unpadded base64url of the 32 public key bytes.
  final String publicKey;
}

/// Signs an online payload with the device key.
///
/// The signature is made over the exact bytes of the JSON document, which
/// travel base64url-encoded inside the QR code; the server verifies them with
/// the registered public key (ТЗ п. 5.1.1, модуль 5, пункт 1).
Future<QrScanDocument> signOnlineQr({
  required QrSigningKey key,
  required String listingId,
  required String interactionId,
  required String presenterId,
  required DateTime issuedAt,
  required String nonce,
  Ed25519? algorithm,
}) async {
  final payload = QrPayload(
    listingId: listingId,
    interactionId: interactionId,
    presenterId: presenterId,
    keyId: key.keyId,
    issuedAt: issuedAt.toUtc(),
    nonce: nonce,
  );
  return signQrPayload(
    key: key,
    encodedPayload: base64UrlNoPadding(payload.bytes),
    algorithm: algorithm,
  );
}

/// Signs the exact bytes carried inside the QR document.
Future<QrScanDocument> signQrPayload({
  required QrSigningKey key,
  required String encodedPayload,
  Ed25519? algorithm,
}) async {
  final bytes = tryBase64UrlDecode(encodedPayload);
  if (bytes == null) throw const FormatException('Invalid QR payload encoding');
  final signature = await key.sign(bytes, algorithm: algorithm);
  return QrScanDocument(
    payload: encodedPayload,
    signature: base64UrlNoPadding(signature),
  );
}
