import 'package:get/get.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '../../../core/logging/logging_service.dart';
import '../constants/auth_constants.dart';

class AuthLocalStorageService extends GetxService {
  final LoggingService _logger = Get.find<LoggingService>();

  Box? _box;
  Future<AuthLocalStorageService>? _initFuture;

  bool get isInitialized => _box?.isOpen ?? false;

  Future<AuthLocalStorageService> init() {
    if (_box?.isOpen ?? false) {
      return Future.value(this);
    }
    final inFlight = _initFuture;
    if (inFlight != null) {
      return inFlight;
    }
    final future = _performInit();
    _initFuture = future;
    return future;
  }

  Future<AuthLocalStorageService> _performInit() async {
    _logger.info('Initializing AuthLocalStorageService...', tag: 'AuthLocalStorage');
    try {
      _box = await _openBoxSafe(AuthConstants.boxAuth);
      _logger.info('AuthLocalStorageService initialized.', tag: 'AuthLocalStorage');
      return this;
    } finally {
      _initFuture = null;
    }
  }

  Future<Box?> _ensureBox() async {
    if (_box?.isOpen ?? false) return _box;
    await init();
    return _box;
  }

  T? _readValue<T>(String key, String description) {
    final box = _box;
    if (box == null || !box.isOpen) return null;
    try {
      final value = box.get(key);
      return value is T ? value : null;
    } catch (e) {
      _logger.warning('Failed to read $description', tag: 'AuthLocalStorage', error: e);
      return null;
    }
  }

  Future<void> _writeValue(String key, Object? value, String description) async {
    try {
      final box = await _ensureBox();
      if (box == null || !box.isOpen) return;
      await box.put(key, value);
    } catch (e) {
      _logger.warning('Failed to save $description', tag: 'AuthLocalStorage', error: e);
    }
  }

  Future<Box> _openBoxSafe(String name) async {
    try {
      return await Hive.openBox(name);
    } catch (e) {
      _logger.warning('Failed to open box: $name. Recovering...', tag: 'AuthLocalStorage', error: e);
      await Hive.deleteBoxFromDisk(name);
      return await Hive.openBox(name);
    }
  }

  String? getLastEmail() {
    final value = _readValue<String>(AuthConstants.keyLastEmail, 'last email');
    return (value != null && value.isNotEmpty) ? value : null;
  }

  Future<void> saveLastEmail(String email) async {
    await _writeValue(AuthConstants.keyLastEmail, email.trim(), 'last email');
  }

  String? getPreferredLoginMethod() {
    final value = _readValue<String>(
      AuthConstants.keyPreferredLoginMethod,
      'preferred login method',
    );
    return (value != null && value.isNotEmpty) ? value : null;
  }

  Future<void> savePreferredLoginMethod(String method) async {
    await _writeValue(
      AuthConstants.keyPreferredLoginMethod,
      method,
      'preferred login method',
    );
  }

  bool getRememberMe() {
    return _readValue<bool>(AuthConstants.keyRememberMe, 'remember me preference') ?? false;
  }

  Future<void> saveRememberMe(bool value) async {
    await _writeValue(AuthConstants.keyRememberMe, value, 'remember me preference');
  }

  DateTime? getSessionExpiry() {
    final millis = _readValue<int>(AuthConstants.keySessionExpiresAt, 'session expiry');
    return millis != null ? DateTime.fromMillisecondsSinceEpoch(millis) : null;
  }

  Future<void> saveSessionExpiry(DateTime expiry) async {
    await _writeValue(
      AuthConstants.keySessionExpiresAt,
      expiry.millisecondsSinceEpoch,
      'session expiry',
    );
  }

  bool isSessionValid() {
    final expiry = getSessionExpiry();
    if (expiry == null) return false;
    return DateTime.now().isBefore(expiry);
  }

  Future<void> clearAuthSession() async {
    try {
      final box = await _ensureBox();
      if (box == null || !box.isOpen) return;
      await box.delete(AuthConstants.keyLastEmail);
      await box.delete(AuthConstants.keyPreferredLoginMethod);
      await box.delete(AuthConstants.keyRememberMe);
      await box.delete(AuthConstants.keySessionExpiresAt);
      _logger.info('Auth session cleared.', tag: 'AuthLocalStorage');
    } catch (e) {
      _logger.warning('Failed to clear auth session', tag: 'AuthLocalStorage', error: e);
    }
  }
}
