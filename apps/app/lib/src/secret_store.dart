import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sasa_core/sasa_core.dart';

/// Where this device keeps secrets: never the synced folder, never logs.
abstract interface class SecretStore {
  Future<CalDavAccount?> calDavAccount();

  /// Saves [account], or removes the stored one when null.
  Future<void> setCalDavAccount(CalDavAccount? account);

  /// The Zotero Web API key, if one was saved.
  Future<String?> zoteroKey();

  /// Saves [key], or removes the stored one when null.
  Future<void> setZoteroKey(String? key);
}

/// [SecretStore] in the platform keystore: Android Keystore-backed storage,
/// libsecret on Linux (where the `sasa` CLI can read the same entry).
final class SecureSecretStore implements SecretStore {
  SecureSecretStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _keys = [
    SecretKeys.calDavUrl,
    SecretKeys.calDavUsername,
    SecretKeys.calDavPassword,
  ];

  @override
  Future<CalDavAccount?> calDavAccount() async => CalDavAccount.fromSecrets({
    for (final k in _keys) k: await _storage.read(key: k),
  });

  @override
  Future<void> setCalDavAccount(CalDavAccount? account) async {
    if (account == null) {
      for (final k in _keys) {
        await _storage.delete(key: k);
      }
      return;
    }
    for (final MapEntry(:key, :value) in account.toSecrets().entries) {
      await _storage.write(key: key, value: value);
    }
  }

  @override
  Future<String?> zoteroKey() async {
    final k = await _storage.read(key: SecretKeys.zoteroApiKey);
    return k == null || k.isEmpty ? null : k;
  }

  @override
  Future<void> setZoteroKey(String? key) => key == null
      ? _storage.delete(key: SecretKeys.zoteroApiKey)
      : _storage.write(key: SecretKeys.zoteroApiKey, value: key);
}

/// In-memory [SecretStore] for tests.
final class MemorySecretStore implements SecretStore {
  MemorySecretStore([this.account, this.zotero]);

  CalDavAccount? account;
  String? zotero;

  @override
  Future<String?> zoteroKey() async => zotero;

  @override
  Future<void> setZoteroKey(String? key) async => zotero = key;

  @override
  Future<CalDavAccount?> calDavAccount() async => account;

  @override
  Future<void> setCalDavAccount(CalDavAccount? value) async => account = value;
}
