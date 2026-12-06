// Persistence for the Hermes gadget device credential.
//
// The credential is the device key itself (32 random bytes, base64). It is
// generated once, kept in flutter_secure_storage, and reused on every
// reconnect: the gateway enrolls it on first contact and afterwards only
// ever sees HMAC proofs derived from it. Losing it means a brand-new
// device identity (new `hg-…` id) that must be paired again — the gateway's
// `hermes gadget forget <id>` is the server-side reset for a stale id.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'hermes_protocol.dart';

/// Where the client reads/writes its device credential. Injectable so the
/// client core can be unit-tested without platform storage.
abstract interface class HermesCredentialStore {
  /// The stored device key (base64), or null when none exists yet.
  Future<String?> readDeviceKey();

  /// Persists [keyBase64] as the device key.
  Future<void> writeDeviceKey(String keyBase64);

  /// Forgets the device key (next connect enrolls a new identity).
  Future<void> deleteDeviceKey();
}

/// [HermesCredentialStore] backed by flutter_secure_storage.
class SecureHermesCredentialStore implements HermesCredentialStore {
  SecureHermesCredentialStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const String storageKey = 'hermes_gadget_device_key';

  final FlutterSecureStorage _storage;

  @override
  Future<String?> readDeviceKey() => _storage.read(key: storageKey);

  @override
  Future<void> writeDeviceKey(String keyBase64) =>
      _storage.write(key: storageKey, value: keyBase64);

  @override
  Future<void> deleteDeviceKey() => _storage.delete(key: storageKey);
}

/// In-memory store for tests and previews.
class MemoryHermesCredentialStore implements HermesCredentialStore {
  String? _key;

  @override
  Future<String?> readDeviceKey() async => _key;

  @override
  Future<void> writeDeviceKey(String keyBase64) async => _key = keyBase64;

  @override
  Future<void> deleteDeviceKey() async => _key = null;
}

/// A resolved device identity: the key bytes plus everything derived.
class HermesDeviceIdentity {
  const HermesDeviceIdentity({required this.key, required this.deviceId});

  /// The 32-byte device key.
  final Uint8List key;

  /// `hg-…` id derived from [key].
  final String deviceId;

  /// Base64 of [key] — the enrollment `auth` payload and storage form.
  String get keyBase64 => base64Encode(key);
}

/// Loads the persisted identity, generating + persisting a fresh key on
/// first use. A stored value that does not decode to a valid 32-byte key
/// is replaced (it could never authenticate anyway).
Future<HermesDeviceIdentity> loadOrCreateIdentity(
  HermesCredentialStore store,
) async {
  final stored = await store.readDeviceKey();
  if (stored != null) {
    try {
      final key = base64Decode(stored);
      final id = deviceIdForKey(key);
      if (id != null) {
        return HermesDeviceIdentity(key: Uint8List.fromList(key), deviceId: id);
      }
    } on FormatException {
      // Fall through and replace the unusable value.
    }
  }
  final key = generateDeviceKey();
  final identity = HermesDeviceIdentity(
    key: key,
    deviceId: deviceIdForKey(key)!,
  );
  await store.writeDeviceKey(identity.keyBase64);
  return identity;
}
