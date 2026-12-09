/// Marker capability interface implemented by [PlayerAdapter]s that launch an
/// external native OS Activity/window outside Flutter's widget tree.
abstract interface class ExternalNativePlayerCapable {}

/// Capability interface implemented by adapters that mirror the active channel
/// list and dispatch channel-switch requests back from a native overlay UI.
abstract interface class NativeChannelSwitchCapable {
  set onNextChannelRequested(void Function()? handler);
  set onPreviousChannelRequested(void Function()? handler);
  set onSwitchChannelRequested(
    void Function(int index, String? channelId)? handler,
  );
  set onFetchChannelsRequested(void Function()? handler);

  Future<void> updateChannelList(
    List<Map<String, dynamic>> channels, {
    int currentIndex = -1,
  });
}
