// core/routes/app_routes.dart
class AppRoutes {
  static const String splash = '/splash';
  static const String auth = '/auth';
  static const String authWrapper = '/auth-wrapper';
  static const String login = '/login';
  static const String register = '/register';
  static const String forgotPassword = '/forgot-password';
  static const String emailVerification = '/email-verification';
  static const String completeProfile = '/complete-profile';
  static const String accountLoading = '/account-loading';
  static const String home = '/home';
  static const String syncScreen = '/sync-screen';
  static const String liveTV = '/live-tv';
  static const String freeLiveTV = '/free-live-tv';
  static const String library = '/library';
  static const String movies = '/movies';
  static const String movieDetails = '/movie-details';
  static const String movieGenre = '/movie-genre';
  static const String moviesCategory = '/movies-category';
  static const String series = '/series';
  static const String seriesDetails = '/series-details';
  static const String seriesGenre = '/series-genre';
  static const String seriesCategory = '/series-category';

  static const String search = '/search';
  static const String settings = '/settings';
  static const String subscription = '/subscription';
  static const String paywall = '/subscription';
  static const String providerManager = '/provider-manager';
  static const String providerForm = '/provider-form';
  static const String providerDetails = '/provider-details';
  static const String profile = '/profile';
  static const String about = '/about';
  static const String privacyPolicy = '/privacy-policy';
  static const String termsOfService = '/terms-of-service';
  static const String licenses = '/licenses';
  static const String storage = '/storage';
  static const String downloads = '/downloads';
  static const String categories = '/categories';
  static const String channelDetails = '/channel-details';
  static const String favorites = '/favorites';
  static const String recent = '/recent';
  static const String providerOverview = '/provider-overview';
  static const String libraryOverview = '/library-overview';
  static const String guideSearch = '/guide-search';
  static const String tvGuide = '/tv-guide';
  static const String miniGuide = '/mini-guide';
  static const String programDetails = '/program-details';
  static const String channelTimeline = '/channel-timeline';
  static const String fullscreenPlayer = '/fullscreen-player';
  static const String embeddedPlayer = '/embedded-player';
  static const String miniPlayer = '/mini-player';
  static const String multiView = '/multi-view';
  static const String developer = '/developer';
  static const String admin = '/admin';
  static const String playbackTest = '/developer/playback-test';
  static const String providerTest = '/developer/provider-test';
  static const String streamTest = '/developer/stream-test';
  static const String unknown = '/unknown';

  /// Returns true if the given route has its own dedicated full/embedded player,
  /// so floating or mini player overlays should not be mounted simultaneously.
  static bool hasOwnPlayer(String? route) {
    if (route == null) return false;
    return route == fullscreenPlayer ||
        route == liveTV ||
        route == tvGuide ||
        route == freeLiveTV ||
        route == embeddedPlayer ||
        route == multiView ||
        route == movieDetails ||
        route == seriesDetails ||
        route == channelDetails;
  }
}
