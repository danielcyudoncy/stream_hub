// main.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:media_kit/media_kit.dart';
import 'core/bindings/app_binding.dart';
import 'core/constants/app_constants.dart';
import 'core/helpers/platform_helper.dart';
import 'core/localization/app_translations.dart';
import 'core/logging/logging_service.dart';
import 'core/media/player/playback_lifecycle_guard.dart';
import 'core/network/app_http_overrides.dart';
import 'core/theme/app_theme.dart';
import 'core/routes/app_pages.dart';
import 'core/services/clean_logo_service.dart';
import 'core/services/screen_awake_service.dart';
import 'data/models/settings_model.dart';
import 'data/models/cache_info.dart';
import 'modules/provider_manager/models/provider_model.dart';
import 'data/models/profile_model.dart';
import 'data/services/database_service.dart';
import 'data/services/firebase_service.dart';
import 'shared/widgets/tv_remote_key_telemetry.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Bound Flutter in-memory decoded image cache to prevent OOMs during rapid fling scrolling
  PaintingBinding.instance.imageCache.maximumSizeBytes = 100 << 20; // 100 MB max
  PaintingBinding.instance.imageCache.maximumSize = 100; // max 100 decoded images
  HttpOverrides.global = AppHttpOverrides();
  MediaKit.ensureInitialized();
  await PlaybackLifecycleGuard.cleanupOrphanedPlayers();
  await PlatformHelper.initialize();
  unawaited(CleanLogoService.ensureLoaded());
  await Hive.initFlutter();
  Hive.registerAdapter(ProviderModelAdapter());
  Hive.registerAdapter(ProfileModelAdapter());
  Hive.registerAdapter(CacheInfoAdapter());
  Hive.registerAdapter(SettingsModelAdapter());
  Get.put<LoggingService>(LoggingService(), permanent: true);
  Get.put<ScreenAwakeService>(
    ScreenAwakeService(logger: Get.find<LoggingService>()),
    permanent: true,
  );
  final databaseService = DatabaseService();
  await databaseService.init();
  Get.put<DatabaseService>(databaseService, permanent: true);
  final firebaseService = FirebaseService();
  await firebaseService.init();
  Get.put<FirebaseService>(firebaseService, permanent: true);
  runApp(const StreamHubApp());
}

class AppScrollBehavior extends MaterialScrollBehavior {
  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
  };
}

class StreamHubApp extends StatelessWidget {
  const StreamHubApp({super.key});

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: ThemeMode.dark,
      initialBinding: AppBinding(),
      initialRoute: AppConstants.splashRoute,
      getPages: AppPages.pages,
      navigatorObservers: [GetObserver()],
      translations: AppTranslations(),
      locale: const Locale('en', 'US'),
      fallbackLocale: const Locale('en', 'US'),
      supportedLocales: const [Locale('en', 'US')],
      scrollBehavior: AppScrollBehavior(),
      builder: (context, child) =>
          TvRemoteKeyTelemetry(child: child ?? const SizedBox.shrink()),
    );
  }
}
