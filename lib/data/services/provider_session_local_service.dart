import 'dart:async';
import 'dart:math';
import 'package:hive/hive.dart';
import 'package:stream_hub/core/logging/logging_service.dart';

/// Persisted representation of a [ProviderSession].
///
/// Sensitive fields (tokens, credentials, cookies) are stored encrypted by the
/// session cache layer; this model only carries opaque blobs.
class ProviderSessionCacheModel extends HiveObject {
  final String providerId;
  final int providerTypeIndex;
  final String sessionId;
  final Map<String, dynamic> data;

  ProviderSessionCacheModel({
    required this.providerId,
    required this.providerTypeIndex,
    required this.sessionId,
    required this.data,
  });
}

class ProviderSessionCacheModelAdapter
    extends TypeAdapter<ProviderSessionCacheModel> {
  @override
  final int typeId = 20;

  @override
  ProviderSessionCacheModel read(BinaryReader reader) {
    return ProviderSessionCacheModel(
      providerId: reader.readString(),
      providerTypeIndex: reader.readInt(),
      sessionId: reader.readString(),
      data: Map<String, dynamic>.from(reader.readMap().cast<String, dynamic>()),
    );
  }

  @override
  void write(BinaryWriter writer, ProviderSessionCacheModel obj) {
    writer.writeString(obj.providerId);
    writer.writeInt(obj.providerTypeIndex);
    writer.writeString(obj.sessionId);
    writer.writeMap(obj.data);
  }
}

/// Hive-backed persistence for provider sessions.
class ProviderSessionLocalService {
  static const String boxName = 'provider_sessions';
  static const String _metaBoxName = 'provider_session_meta';
  static const String _keyEntry = 'session_obfuscation_key';

  final LoggingService logger;
  Box<ProviderSessionCacheModel>? _box;
  Box? _metaBox;
  Future<void>? _initFuture;
  List<int>? _cachedKey;

  ProviderSessionLocalService({LoggingService? logger})
      : logger = logger ?? LoggingService();

  /// Opens the Hive box. Idempotent: safe to call from the binding, from the
  /// splash screen and from every persistence method.
  Future<void> init() => _initFuture ??= _open();

  Future<void> _open() async {
    if (!Hive.isBoxOpen(boxName)) {
      if (!Hive.isAdapterRegistered(20)) {
        Hive.registerAdapter(ProviderSessionCacheModelAdapter());
      }
      _box = await Hive.openBox<ProviderSessionCacheModel>(boxName);
    } else {
      _box = Hive.box<ProviderSessionCacheModel>(boxName);
    }
    _metaBox = Hive.isBoxOpen(_metaBoxName)
        ? Hive.box(_metaBoxName)
        : await Hive.openBox(_metaBoxName);
    logger.info('ProviderSessionLocalService initialized', tag: 'SessionCache');
  }

  /// Returns a persistent per-install 32-byte key stored in [_metaBoxName]
  /// so encrypted provider sessions survive app restarts.
  Future<List<int>> getOrCreateEncryptionKey() async {
    if (_cachedKey != null) return _cachedKey!;
    try {
      await init();
      final existing = _metaBox?.get(_keyEntry);
      if (existing is List && existing.length >= 16) {
        _cachedKey = existing.map((e) => (e as num).toInt()).toList();
        return _cachedKey!;
      }
      final secureRandom = Random.secure();
      final generated = List<int>.generate(32, (_) => secureRandom.nextInt(256));
      await _metaBox?.put(_keyEntry, generated);
      _cachedKey = generated;
      return generated;
    } catch (e) {
      _initFuture = null;
      logger.warning(
        'Falling back to in-memory session key (meta box unavailable): $e',
        tag: 'SessionCache',
      );
      final secureRandom = Random.secure();
      _cachedKey = List<int>.generate(32, (_) => secureRandom.nextInt(256));
      return _cachedKey!;
    }
  }

  Future<void> save(ProviderSessionCacheModel model) async {
    await init();
    await _box?.put(model.providerId, model);
  }

  Future<ProviderSessionCacheModel?> get(String providerId) async {
    await init();
    return _box?.get(providerId);
  }

  Future<List<ProviderSessionCacheModel>> getAll() async {
    await init();
    return _box?.values.toList() ?? [];
  }

  Future<void> delete(String providerId) async {
    await init();
    await _box?.delete(providerId);
  }

  Future<void> clear() async {
    await init();
    await _box?.clear();
  }
}
