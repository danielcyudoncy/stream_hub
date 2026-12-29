// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:stream_hub/core/media/player/player_settings.dart';
import 'package:stream_hub/core/theme/app_spacing.dart';
import 'package:stream_hub/core/theme/app_typography.dart';
import 'package:stream_hub/core/utils/responsive_helper.dart';
import 'package:stream_hub/shared/widgets/tv_focusable.dart';

class SubtitleSelector extends StatelessWidget {
  final List<dynamic> tracks;
  final String? selectedTrackId;
  final ValueChanged<String> onSelected;
  final VoidCallback? onDisabled;
  final double? subtitleFontSize;
  final ValueChanged<double>? onSubtitleSizeChanged;

  const SubtitleSelector({
    super.key,
    required this.tracks,
    this.selectedTrackId,
    required this.onSelected,
    this.onDisabled,
    this.subtitleFontSize,
    this.onSubtitleSizeChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final currentId = (selectedTrackId ?? 'no').trim().toLowerCase();
    final isOff = currentId == 'no' ||
        currentId == 'none' ||
        currentId == '-1' ||
        currentId.isEmpty;
    final isAuto = currentId == 'auto';

    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: AppSpacing.md),
                decoration: BoxDecoration(
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                Icon(Icons.subtitles_rounded, color: colorScheme.primary, size: 22),
                AppSpacing.widthSM,
                Text(
                  'Subtitles',
                  style: AppTypography.getTitle(color: colorScheme.onSurface).copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                if (tracks.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: colorScheme.primaryContainer.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${tracks.length} Available',
                      style: AppTypography.getCaption(color: colorScheme.primary).copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
            AppSpacing.heightMD,
            _TrackOptionTile(
              title: 'Off',
              subtitle: 'Disable subtitles',
              isSelected: isOff,
              icon: Icons.subtitles_off_outlined,
              onTap: () {
                onSelected('no');
                onDisabled?.call();
              },
            ),
            _TrackOptionTile(
              title: 'Auto',
              subtitle: 'Select default or English track',
              isSelected: isAuto,
              icon: Icons.auto_awesome_rounded,
              onTap: () => onSelected('auto'),
            ),
            ...tracks.map((track) {
              String id = '';
              String label = '';
              String language = '';
              bool isTrackSelected = false;
              if (track is Map) {
                id = track['id']?.toString() ?? '';
                label = track['label']?.toString() ?? '';
                language = track['language']?.toString() ?? '';
                isTrackSelected = track['selected'] == true;
              } else {
                id = track.toString();
                label = id;
              }
              if (label.isEmpty) {
                label = language.isNotEmpty ? language.toUpperCase() : 'Track $id';
              } else if (language.isNotEmpty &&
                  language != 'und' &&
                  !label.toLowerCase().contains(language.toLowerCase())) {
                label = '$label (${language.toUpperCase()})';
              }

              final idLower = id.trim().toLowerCase();
              final isMatch = isTrackSelected ||
                  (!isOff && !isAuto && (currentId == idLower || currentId == label.toLowerCase()));

              return _TrackOptionTile(
                title: label,
                subtitle: language.isNotEmpty && language != 'und' ? 'Language: ${language.toUpperCase()}' : null,
                isSelected: isMatch,
                icon: Icons.closed_caption_rounded,
                onTap: () => onSelected(id),
              );
            }),
            if (subtitleFontSize != null && onSubtitleSizeChanged != null) ...[
              AppSpacing.heightMD,
              Divider(color: colorScheme.outline.withValues(alpha: 0.2)),
              AppSpacing.heightSM,
              SubtitleSizePicker(
                fontSize: subtitleFontSize!,
                onChanged: onSubtitleSizeChanged!,
                showSlider: !ResponsiveHelper.isTV(context),
              ),
            ],
            AppSpacing.heightMD,
          ],
        ),
      ),
    );
  }
}

/// Reusable subtitle size selector with TV-friendly preset chips, optional
/// fine-control slider (mobile/desktop), and a live readability preview.
class SubtitleSizePicker extends StatelessWidget {
  final double fontSize;
  final ValueChanged<double> onChanged;
  final bool showSlider;

  const SubtitleSizePicker({
    super.key,
    required this.fontSize,
    required this.onChanged,
    this.showSlider = true,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final clamped = fontSize.clamp(
      PlayerSettings.minSubtitleFontSize,
      PlayerSettings.maxSubtitleFontSize,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.format_size_rounded, color: colorScheme.primary, size: 20),
            AppSpacing.widthSM,
            Text(
              'Subtitle Size',
              style: AppTypography.getBody(color: colorScheme.onSurface).copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            Text(
              '${clamped.round()} px',
              style: AppTypography.getCaption(color: colorScheme.primary).copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        AppSpacing.heightSM,
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: PlayerSettings.subtitleSizePresets.entries.map((entry) {
            final isSelected = (clamped - entry.value).abs() < 1.0;
            return TvFocusable(
              onTap: () => onChanged(entry.value),
              borderRadius: BorderRadius.circular(10),
              scale: 1.04,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: isSelected
                      ? colorScheme.primary.withValues(alpha: 0.2)
                      : colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isSelected
                        ? colorScheme.primary
                        : colorScheme.outline.withValues(alpha: 0.2),
                    width: isSelected ? 1.5 : 1.0,
                  ),
                ),
                child: Text(
                  entry.key,
                  style: AppTypography.getCaption(
                    color: isSelected ? colorScheme.primary : colorScheme.onSurface,
                  ).copyWith(
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        if (showSlider) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Text(
                '${PlayerSettings.minSubtitleFontSize.round()}',
                style: AppTypography.getCaption(color: colorScheme.onSurfaceVariant),
              ),
              Expanded(
                child: _KeyboardFriendlySubtitleSlider(
                  value: clamped,
                  min: PlayerSettings.minSubtitleFontSize,
                  max: PlayerSettings.maxSubtitleFontSize,
                  onChanged: onChanged,
                ),
              ),
              Text(
                '${PlayerSettings.maxSubtitleFontSize.round()}',
                style: AppTypography.getCaption(color: colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ],
        AppSpacing.heightSM,
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xC0000000),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              'Sample subtitle text',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: (clamped * 0.65).clamp(12.0, 32.0),
                fontWeight: FontWeight.w600,
                height: 1.35,
                shadows: const [
                  Shadow(
                    offset: Offset(0, 1.5),
                    blurRadius: 4.0,
                    color: Color(0xDD000000),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _KeyboardFriendlySubtitleSlider extends StatefulWidget {
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  const _KeyboardFriendlySubtitleSlider({
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  @override
  State<_KeyboardFriendlySubtitleSlider> createState() =>
      _KeyboardFriendlySubtitleSliderState();
}

class _KeyboardFriendlySubtitleSliderState
    extends State<_KeyboardFriendlySubtitleSlider> {
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(
      debugLabel: 'SubtitleSizeSlider',
      onKeyEvent: _handleKeyEvent,
    );
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final scope = FocusScope.of(node.context ?? context);

    if (key == LogicalKeyboardKey.arrowDown) {
      scope.focusInDirection(TraversalDirection.down);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      scope.focusInDirection(TraversalDirection.up);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (widget.value <= widget.min) {
        scope.focusInDirection(TraversalDirection.left);
        return KeyEventResult.handled;
      }
      widget.onChanged((widget.value - 1.0).clamp(widget.min, widget.max));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (widget.value >= widget.max) {
        scope.focusInDirection(TraversalDirection.right);
        return KeyEventResult.handled;
      }
      widget.onChanged((widget.value + 1.0).clamp(widget.min, widget.max));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Slider(
      focusNode: _focusNode,
      value: widget.value,
      min: widget.min,
      max: widget.max,
      divisions: (widget.max - widget.min).round(),
      label: '${widget.value.round()} px',
      onChanged: widget.onChanged,
    );
  }
}

class AudioTrackSelector extends StatelessWidget {
  final List<dynamic> tracks;
  final String? selectedTrackId;
  final ValueChanged<String> onSelected;

  const AudioTrackSelector({
    super.key,
    required this.tracks,
    this.selectedTrackId,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final currentId = (selectedTrackId ?? 'auto').trim().toLowerCase();
    final isAuto = currentId == 'auto' || currentId.isEmpty;

    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: AppSpacing.md),
                decoration: BoxDecoration(
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                Icon(Icons.audiotrack_rounded, color: colorScheme.primary, size: 22),
                AppSpacing.widthSM,
                Text(
                  'Audio Tracks',
                  style: AppTypography.getTitle(color: colorScheme.onSurface).copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                if (tracks.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: colorScheme.primaryContainer.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${tracks.length} Available',
                      style: AppTypography.getCaption(color: colorScheme.primary).copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
            AppSpacing.heightMD,
            _TrackOptionTile(
              title: 'Auto',
              subtitle: 'Default audio track',
              isSelected: isAuto,
              icon: Icons.auto_mode_rounded,
              onTap: () => onSelected('auto'),
            ),
            ...tracks.map((track) {
              String id = '';
              String label = '';
              String language = '';
              bool isTrackSelected = false;
              if (track is Map) {
                id = track['id']?.toString() ?? '';
                label = track['label']?.toString() ?? '';
                language = track['language']?.toString() ?? '';
                isTrackSelected = track['selected'] == true;
              } else {
                id = track.toString();
                label = id;
              }
              if (label.isEmpty) {
                label = language.isNotEmpty ? language.toUpperCase() : 'Track $id';
              } else if (language.isNotEmpty &&
                  language != 'und' &&
                  !label.toLowerCase().contains(language.toLowerCase())) {
                label = '$label (${language.toUpperCase()})';
              }

              final idLower = id.trim().toLowerCase();
              final isMatch = isTrackSelected ||
                  (!isAuto && (currentId == idLower || currentId == label.toLowerCase()));

              return _TrackOptionTile(
                title: label,
                subtitle: language.isNotEmpty && language != 'und' ? 'Language: ${language.toUpperCase()}' : null,
                isSelected: isMatch,
                icon: Icons.volume_up_rounded,
                onTap: () => onSelected(id),
              );
            }),
            AppSpacing.heightMD,
          ],
        ),
      ),
    );
  }
}
class _TrackOptionTile extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool isSelected;
  final IconData icon;
  final VoidCallback onTap;

  const _TrackOptionTile({
    required this.title,
    this.subtitle,
    required this.isSelected,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: TvFocusable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        scale: 1.02,
        child: Container(
          decoration: BoxDecoration(
            color: isSelected
                ? colorScheme.primary.withValues(alpha: 0.15)
                : colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected
                  ? colorScheme.primary
                  : colorScheme.outline.withValues(alpha: 0.15),
              width: isSelected ? 1.5 : 1.0,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: isSelected ? colorScheme.primary : colorScheme.onSurfaceVariant,
                ),
                AppSpacing.widthMD,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: AppTypography.getBody(
                          color: isSelected ? colorScheme.primary : colorScheme.onSurface,
                        ).copyWith(
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          style: AppTypography.getCaption(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (isSelected)
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colorScheme.primary,
                    ),
                    child: Icon(
                      Icons.check_rounded,
                      size: 16,
                      color: colorScheme.onPrimary,
                    ),
                  )
                else
                  Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: colorScheme.outline.withValues(alpha: 0.4),
                        width: 1.5,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
  }
}
