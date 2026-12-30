
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SecureStorageService extends LocalStorage {
  final FlutterSecureStorage storage =
      const FlutterSecureStorage();

  late final SharedPreferencesLocalStorage oldStorage;

  SecureStorageService()
      : oldStorage = SharedPreferencesLocalStorage(
          persistSessionKey: supabasePersistSessionKey,
        );

  @override
  Future<void> initialize() async {
    await oldStorage.initialize();

    final secureSession =
        await storage.read(key: supabasePersistSessionKey);

    if (secureSession == null) {
      final oldSession = await oldStorage.accessToken();

      if (oldSession != null) {
        await storage.write(
          key: supabasePersistSessionKey,
          value: oldSession,
        );

        await oldStorage.removePersistedSession();
      }
    }
  }

  @override
  Future<String?> accessToken() async {
    return storage.read(key: supabasePersistSessionKey);
  }

  @override
  Future<bool> hasAccessToken() async {
    return storage.containsKey(key: supabasePersistSessionKey);
  }

  @override
  Future<void> persistSession(String persistSessionString) async {
    await storage.write(
      key: supabasePersistSessionKey,
      value: persistSessionString,
    );
  }

  @override
  Future<void> removePersistedSession() async {
    await storage.delete(key: supabasePersistSessionKey);
  }
}
