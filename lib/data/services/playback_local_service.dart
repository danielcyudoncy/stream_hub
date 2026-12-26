import 'dart:async';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:stream_hub/core/helpers/profile_key_helper.dart';
import 'package:stream_hub/core/logging/logging_service.dart';
import 'package:stream_hub/data/models/playback_analytics_model.dart';
import 'package:stream_hub/data/models/playback_session_model.dart';
import 'package:stream_hub/data/models/player_settings_model.dart';
import 'package:stream_hub/data/services/active_profile_service.dart';

class PlaybackSessionModelAdapter extends TypeAdapter<PlaybackSessionModel> {
  @override
  final int typeId = 10;

  @override
  PlaybackSessionModel read(BinaryReader reader) {
    return PlaybackSessionModel(
      id: reader.readString(),
      itemId: reader.readString(),
      providerType: reader.readString(),
      resumePosition: Duration(milliseconds: reader.readInt()),
      completionPercentage: reader.readDouble(),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(reader.readInt()),
    );
  }

  @override
  void write(BinaryWriter writer, PlaybackSessionModel obj) {
    writer.writeString(obj.id);
    writer.writeString(obj.itemId);
    writer.writeString(obj.providerType);
    writer.writeInt(obj.resumePosition.inMilliseconds);
    writer.writeDouble(obj.completionPercentage);
    writer.writeInt(obj.updatedAt.millisecondsSinceEpoch);
  }
}

class PlaybackAnalyticsModelAdapter extends TypeAdapter<PlaybackAnalyticsModel> {
  @override
  final int typeId = 11;

  @override
  PlaybackAnalyticsModel read(BinaryReader reader) {
    final sessionId = reader.readString();
    final itemId = reader.readString();
    final providerType = reader.readString();
    final startedAt = DateTime.fromMillisecondsSinceEpoch(reader.readInt());
    final endedAtMs = reader.readInt();
    return PlaybackAnalyticsModel(
      sessionId: sessionId,
      itemId: itemId,
      providerType: providerType,
      startedAt: startedAt,
      endedAt: endedAtMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(endedAtMs)
          : null,
      totalWatchTimeSeconds: reader.readInt(),
      bufferedTimeSeconds: reader.readInt(),
      channelChanges: reader.readInt(),
      seekCount: reader.readInt(),
      pauseCount: reader.readInt(),
      errorCount: reader.readInt(),
      completionPercentage: reader.readDouble(),
      lastError: reader.readString(),
      startupTimeMs: reader.readInt(),
    );
  }

  @override
  void write(BinaryWriter writer, PlaybackAnalyticsModel obj) {
    writer.writeString(obj.sessionId);
    writer.writeString(obj.itemId);
    writer.writeString(obj.providerType);
    writer.writeInt(obj.startedAt.millisecondsSinceEpoch);
    writer.writeInt(obj.endedAt?.millisecondsSinceEpoch ?? 0);
    writer.writeInt(obj.totalWatchTimeSeconds);
    writer.writeInt(obj.bufferedTimeSeconds);
    writer.writeInt(obj.channelChanges);
    writer.writeInt(obj.seekCount);
    writer.writeInt(obj.pauseCount);
    writer.writeInt(obj.errorCount);
    writer.writeDouble(obj.completionPercentage);
    writer.writeString(obj.lastError ?? '');
    writer.writeInt(obj.startupTimeMs);
  }
}

class PlayerSettingsModelAdapter extends TypeAdapter<PlayerSettingsModel> {
  @override
  final int typeId = 12;

  @override
  PlayerSettingsModel read(BinaryReader reader) {
    final id = reader.readString();
    final defaultQuality = reader.readString();
    final preferredAudioLanguage = reader.readString();
    final preferredSubtitleLanguage = reader.readString();
    final hardwareDecode = reader.readBool();
    final bufferSizeSeconds = reader.readInt();
    final autoResume = reader.readBool();
    final autoFullscreen = reader.readBool();
    final defaultSpeed = reader.readDouble();
    final defaultAspectRatio = reader.readString();
    final rememberPosition = reader.readBool();
    final skipForwardSeconds = reader.readInt();
    final skipBackwardSeconds = reader.readInt();
    final enableSubtitlesByDefault = reader.readBool();
    final enableGestures = reader.readBool();
    final enableKeyboardShortcuts = reader.readBool();
    final enableTvRemote = reader.readBool();
    final updatedAt = DateTime.fromMillisecondsSinceEpoch(reader.readInt());
    final preferredPlayer = reader.availableBytes > 0 ? reader.readString() : 'auto';
    final autoplayNextEpisode = reader.availableBytes > 0 ? reader.readBool() : true;
    final autoSkipIntro = reader.availableBytes > 0 ? reader.readBool() : false;
    final subtitleFontSize = reader.availableBytes > 0 ? reader.readDouble() : 28.0;

    return PlayerSettingsModel(
      id: id,
      defaultQuality: defaultQuality,
      preferredAudioLanguage: preferredAudioLanguage,
      preferredSubtitleLanguage: preferredSubtitleLanguage,
      hardwareDecode: hardwareDecode,
      bufferSizeSeconds: bufferSizeSeconds,
      autoResume: autoResume,
      autoFullscreen: autoFullscreen,
      defaultSpeed: defaultSpeed,
      defaultAspectRatio: defaultAspectRatio,
      rememberPosition: rememberPosition,
      skipForwardSeconds: skipForwardSeconds,
      skipBackwardSeconds: skipBackwardSeconds,
      enableSubtitlesByDefault: enableSubtitlesByDefault,
      enableGestures: enableGestures,
      enableKeyboardShortcuts: enableKeyboardShortcuts,
      enableTvRemote: enableTvRemote,
      updatedAt: updatedAt,
      preferredPlayer: preferredPlayer,
      autoplayNextEpisode: autoplayNextEpisode,
      autoSkipIntro: autoSkipIntro,
      subtitleFontSize: subtitleFontSize,
    );
  }

  @override
  void write(BinaryWriter writer, PlayerSettingsModel obj) {
    writer.writeString(obj.id);
    writer.writeString(obj.defaultQuality);
    writer.writeString(obj.preferredAudioLanguage);
    writer.writeString(obj.preferredSubtitleLanguage);
    writer.writeBool(obj.hardwareDecode);
    writer.writeInt(obj.bufferSizeSeconds);
    writer.writeBool(obj.autoResume);
    writer.writeBool(obj.autoFullscreen);
    writer.writeDouble(obj.defaultSpeed);
    writer.writeString(obj.defaultAspectRatio);
    writer.writeBool(obj.rememberPosition);
    writer.writeInt(obj.skipForwardSeconds);
    writer.writeInt(obj.skipBackwardSeconds);
    writer.writeBool(obj.enableSubtitlesByDefault);
    writer.writeBool(obj.enableGestures);
    writer.writeBool(obj.enableKeyboardShortcuts);
    writer.writeBool(obj.enableTvRemote);
    writer.writeInt(obj.updatedAt.millisecondsSinceEpoch);
    writer.writeString(obj.preferredPlayer);
    writer.writeBool(obj.autoplayNextEpisode);
    writer.writeBool(obj.autoSkipIntro);
    writer.writeDouble(obj.subtitleFontSize);
  }
}


class PlaybackLocalService {
  static const String boxSessions = 'playback_sessions';
  static const String boxAnalytics = 'playback_analytics';
  static const String boxSettings = 'player_settings';

  final LoggingService logger;
  Box<PlaybackSessionModel>? _sessionsBox;
  Box<PlaybackAnalyticsModel>? _analyticsBox;
  Box<PlayerSettingsModel>? _settingsBox;

  PlaybackLocalService({LoggingService? logger})
      : logger = logger ?? LoggingService();

  /// Opens the Hive boxes backing sessions, analytics, and player settings.
  ///
  /// Safe to call more than once: boxes are only opened when not already open,
  /// so the type adapters are never registered twice.
  Future<PlaybackLocalService> init() async {
    if (!Hive.isAdapterRegistered(10)) {
      Hive.registerAdapter(PlaybackSessionModelAdapter());
    }
    _sessionsBox = Hive.isBoxOpen(boxSessions)
        ? Hive.box<PlaybackSessionModel>(boxSessions)
        : await Hive.openBox<PlaybackSessionModel>(boxSessions);

    if (!Hive.isAdapterRegistered(11)) {
      Hive.registerAdapter(PlaybackAnalyticsModelAdapter());
    }
    _analyticsBox = Hive.isBoxOpen(boxAnalytics)
        ? Hive.box<PlaybackAnalyticsModel>(boxAnalytics)
        : await Hive.openBox<PlaybackAnalyticsModel>(boxAnalytics);

    if (!Hive.isAdapterRegistered(12)) {
      Hive.registerAdapter(PlayerSettingsModelAdapter());
    }
    _settingsBox = Hive.isBoxOpen(boxSettings)
        ? Hive.box<PlayerSettingsModel>(boxSettings)
        : await Hive.openBox<PlayerSettingsModel>(boxSettings);

    logger.info('PlaybackLocalService initialized', tag: 'PlaybackLocalService');
    return this;
  }

  String get _profileId {
    if (Get.isRegistered<ActiveProfileService>()) {
      return Get.find<ActiveProfileService>().currentProfileId;
    }
    return '';
  }

  String _watchKey(String itemId) =>
      ProfileKeyHelper.watchKey(_profileId, itemId);

  Future<void> saveSession(PlaybackSessionModel model) async {
    // Store under a profile-scoped key; the model's own id stays as the raw itemId.
    await _sessionsBox?.put(_watchKey(model.id), model);
  }

  Future<PlaybackSessionModel?> getSession(String id) async {
    return _sessionsBox?.get(_watchKey(id));
  }

  Future<List<PlaybackSessionModel>> getAllSessions() async {
    final box = _sessionsBox;
    if (box == null) return const [];
    // Filter to only this profile's sessions.
    final list = box.keys
        .where((k) => ProfileKeyHelper.isWatchKeyForProfile(k.toString(), _profileId))
        .map((k) => box.get(k))
        .whereType<PlaybackSessionModel>()
        .toList();
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  Future<void> deleteSession(String id) async {
    await _sessionsBox?.delete(_watchKey(id));
  }

  Future<void> clearSessions() async {
    await _sessionsBox?.clear();
  }

  Future<void> saveAnalytics(PlaybackAnalyticsModel model) async {
    await _analyticsBox?.put(model.sessionId, model);
  }

  Future<List<PlaybackAnalyticsModel>> getAnalytics({int limit = 100}) async {
    final all = _analyticsBox?.values.toList() ?? [];
    all.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return all.take(limit).toList();
  }

  Future<void> saveSettings(PlayerSettingsModel model) async {
    await _settingsBox?.put('player_settings', model);
  }

  Future<PlayerSettingsModel?> getSettings() async {
    return _settingsBox?.get('player_settings');
  }

  Future<void> clearAll() async {
    await _sessionsBox?.clear();
    await _analyticsBox?.clear();
    await _settingsBox?.clear();
  }
}
