import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/empty_view.dart';
import '../../../shared/widgets/tv_focusable.dart';
import '../../../shared/widgets/tv_navigation_region.dart';
import '../../../core/services/tv_navigation_service.dart';
import '../controllers/admin_controller.dart';
import '../models/admin_models.dart';

class AdminPage extends GetView<AdminController> {
  const AdminPage({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        leading: Navigator.of(context).canPop()
            ? Padding(
                padding: const EdgeInsets.all(AppSpacing.xs),
                child: TvFocusable(
                  borderRadius: BorderRadius.circular(999),
                  scale: 1.08,
                  onTap: () => Navigator.of(context).maybePop(),
                  child: const Center(child: Icon(Icons.arrow_back)),
                ),
              )
            : null,
        title: const Text('Super Admin Console'),
        actions: [
          Obx(() {
            if (!controller.isAuthorized.value) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(right: AppSpacing.xs),
              child: TvFocusable(
                borderRadius: BorderRadius.circular(999),
                scale: 1.08,
                onTap: controller.isLoading.value ? null : controller.refreshAll,
                child: const Padding(
                  padding: EdgeInsets.all(AppSpacing.xs),
                  child: Icon(Icons.refresh),
                ),
              ),
            );
          }),
        ],
      ),
      body: Obx(() {
        if (controller.isCheckingAccess.value) {
          return const Center(child: CircularProgressIndicator());
        }

        if (!controller.isAuthorized.value) {
          return const EmptyView(
            title: 'Access Denied',
            description:
                'This console is restricted to accounts with the superAdmin claim.',
          );
        }

        if (controller.isLoading.value && controller.users.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }

        return TvNavigationRegion(
          regionId: 'admin_console_body',
          type: TvFocusRegionType.content,
          child: RefreshIndicator(
            onRefresh: controller.refreshAll,
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.md),
              children: [
                _StatsSection(stats: controller.stats.value),
                AppSpacing.heightMD,
                _AdminTabBar(
                  selectedIndex: controller.selectedTabIndex.value,
                  usersCount: controller.users.length,
                  logsCount: controller.auditLogs.length,
                  onSelect: controller.selectTab,
                ),
                AppSpacing.heightMD,
                if (controller.selectedTabIndex.value == 0)
                  _UsersTabBody(
                    controller: controller,
                    colorScheme: colorScheme,
                    onManageUser: (user) => _showManageUserDialog(context, user: user),
                  )
                else
                  _AuditLogsTabBody(
                    controller: controller,
                    colorScheme: colorScheme,
                  ),
              ],
            ),
          ),
        );
      }),
    );
  }

  Future<void> _showManageUserDialog(
    BuildContext context, {
    required AdminUserRecord user,
  }) async {
    final colorScheme = Theme.of(context).colorScheme;
    final isPremium = user.subscription?.isPremiumActive ?? false;

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(user.displayLabel),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (user.email != null && user.email != user.displayLabel)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                  child: Text(
                    user.email!,
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
              _DialogActionTile(
                autofocus: true,
                icon: Icons.all_inclusive,
                label: 'Grant Lifetime Premium',
                onTap: () => Navigator.of(ctx).pop('lifetime'),
              ),
              AppSpacing.heightXS,
              _DialogActionTile(
                icon: Icons.hourglass_bottom_outlined,
                label: 'Grant 30-Day Trial',
                onTap: () => Navigator.of(ctx).pop('trial'),
              ),
              AppSpacing.heightXS,
              _DialogActionTile(
                icon: Icons.date_range_outlined,
                label: 'Grant Custom Days…',
                onTap: () => Navigator.of(ctx).pop('days'),
              ),
              AppSpacing.heightXS,
              _DialogActionTile(
                icon: Icons.workspace_premium_outlined,
                label: 'Grant Owner Lifetime VIP',
                onTap: () => Navigator.of(ctx).pop('owner_vip'),
              ),
              if (isPremium) ...[
                AppSpacing.heightSM,
                const Divider(),
                AppSpacing.heightXS,
                _DialogActionTile(
                  icon: Icons.block_outlined,
                  label: 'Revoke Access',
                  color: colorScheme.error,
                  onTap: () => Navigator.of(ctx).pop('revoke'),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TvFocusable(
            borderRadius: AppRadius.small,
            scale: 1.04,
            onTap: () => Navigator.of(ctx).pop(),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Text('Close'),
            ),
          ),
        ],
      ),
    );

    if (!context.mounted || action == null) return;
    switch (action) {
      case 'lifetime':
        await _confirmGrant(context, user: user, grantType: AdminGrantType.lifetime);
        break;
      case 'trial':
        await _confirmGrant(context, user: user, grantType: AdminGrantType.trial);
        break;
      case 'days':
        await _confirmGrant(context, user: user, grantType: AdminGrantType.days);
        break;
      case 'owner_vip':
        await _confirmGrant(context, user: user, grantType: AdminGrantType.ownerVip);
        break;
      case 'revoke':
        await _confirmRevoke(context, user: user);
        break;
    }
  }

  Future<void> _confirmGrant(
    BuildContext context, {
    required AdminUserRecord user,
    required AdminGrantType grantType,
    int? days,
  }) async {
    int? effectiveDays = days;
    if (grantType == AdminGrantType.days) {
      effectiveDays = await _promptDaysDialog(context);
      if (effectiveDays == null) return;
    }

    if (!context.mounted) return;
    final label = grantType == AdminGrantType.days
        ? '$effectiveDays days of Premium'
        : grantType.label;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Grant Access'),
        content: Text('Grant $label to ${user.displayLabel}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Grant'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await controller.grantSubscription(
      user: user,
      grantType: grantType,
      days: effectiveDays,
    );
  }

  Future<int?> _promptDaysDialog(BuildContext context) {
    return showDialog<int>(
      context: context,
      builder: (_) => const _CustomDaysDialog(),
    );
  }

  Future<void> _confirmRevoke(
    BuildContext context, {
    required AdminUserRecord user,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revoke Access'),
        content: Text(
          'Immediately revoke premium access for ${user.displayLabel}? '
          'This action is logged in admin_audit_logs.',
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await controller.revokeSubscription(user: user);
  }
}

class _AdminTabBar extends StatelessWidget {
  final int selectedIndex;
  final int usersCount;
  final int logsCount;
  final ValueChanged<int> onSelect;

  const _AdminTabBar({
    required this.selectedIndex,
    required this.usersCount,
    required this.logsCount,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _TabPill(
            autofocus: true,
            icon: Icons.people_outline,
            label: 'Users ($usersCount)',
            selected: selectedIndex == 0,
            onTap: () => onSelect(0),
          ),
        ),
        AppSpacing.widthSM,
        Expanded(
          child: _TabPill(
            icon: Icons.history_outlined,
            label: logsCount > 0 ? 'Audit Logs ($logsCount)' : 'Audit Logs',
            selected: selectedIndex == 1,
            onTap: () => onSelect(1),
          ),
        ),
      ],
    );
  }
}

class _TabPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final bool autofocus;
  final VoidCallback onTap;

  const _TabPill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.autofocus = false,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final bg = selected
        ? colorScheme.primaryContainer
        : colorScheme.surfaceContainerHighest.withValues(alpha: 0.6);
    final fg = selected
        ? colorScheme.onPrimaryContainer
        : colorScheme.onSurfaceVariant;

    return TvFocusable(
      autofocus: autofocus,
      scale: 1.03,
      borderRadius: AppRadius.medium,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: AppRadius.medium,
          border: Border.all(
            color: selected
                ? colorScheme.primary.withValues(alpha: 0.6)
                : Colors.transparent,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: fg),
            AppSpacing.widthXS,
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: fg,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UsersTabBody extends StatelessWidget {
  final AdminController controller;
  final ColorScheme colorScheme;
  final ValueChanged<AdminUserRecord> onManageUser;

  const _UsersTabBody({
    required this.controller,
    required this.colorScheme,
    required this.onManageUser,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (controller.errorMessage.value.isNotEmpty) ...[
          _ErrorBanner(
            message: controller.errorMessage.value,
            onRetry: controller.refreshAll,
          ),
          AppSpacing.heightMD,
        ],
        _DpadSearchField(
          onChanged: (value) => controller.searchQuery.value = value,
        ),
        AppSpacing.heightMD,
        Obx(() {
          final list = controller.filteredUsers;
          if (list.isEmpty) {
            return AppCard(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Center(
                  child: Text(
                    controller.searchQuery.value.trim().isEmpty
                        ? 'No users found.'
                        : 'No users match "${controller.searchQuery.value.trim()}".',
                    style: TextStyle(color: colorScheme.onSurfaceVariant),
                  ),
                ),
              ),
            );
          }

          return Column(
            children: [
              for (final user in list) ...[
                _UserTile(
                  user: user,
                  isMutating: controller.isMutating.value,
                  onTap: () => onManageUser(user),
                ),
                AppSpacing.heightXS,
              ],
            ],
          );
        }),
        Obx(() {
          final hasMore = controller.nextPageToken.value != null;
          if (!hasMore) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
            child: Center(
              child: TvFocusable(
                scale: 1.04,
                borderRadius: AppRadius.medium,
                onTap: controller.isLoadingMore.value
                    ? null
                    : controller.loadMoreUsers,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  decoration: BoxDecoration(
                    borderRadius: AppRadius.medium,
                    border: Border.all(color: colorScheme.outlineVariant),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (controller.isLoadingMore.value)
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else
                        const Icon(Icons.expand_more, size: 18),
                      AppSpacing.widthXS,
                      const Text('Load More Users'),
                    ],
                  ),
                ),
              ),
            ),
          );
        }),
      ],
    );
  }
}

class _AuditLogsTabBody extends StatelessWidget {
  final AdminController controller;
  final ColorScheme colorScheme;

  const _AuditLogsTabBody({
    required this.controller,
    required this.colorScheme,
  });

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (controller.isLoadingLogs.value && controller.auditLogs.isEmpty) {
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
          child: Center(child: CircularProgressIndicator()),
        );
      }

      if (controller.logsErrorMessage.value.isNotEmpty) {
        return _ErrorBanner(
          message: controller.logsErrorMessage.value,
          onRetry: controller.loadAuditLogs,
        );
      }

      final logs = controller.auditLogs;
      if (logs.isEmpty) {
        return AppCard(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Center(
              child: Text(
                'No audit log entries recorded yet.',
                style: TextStyle(color: colorScheme.onSurfaceVariant),
              ),
            ),
          ),
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final entry in logs) ...[
            _AuditLogTile(entry: entry),
            AppSpacing.heightXS,
          ],
          if (controller.hasMoreLogs.value)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
              child: Center(
                child: TvFocusable(
                  scale: 1.04,
                  borderRadius: AppRadius.medium,
                  onTap: controller.isLoadingMoreLogs.value
                      ? null
                      : controller.loadMoreAuditLogs,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    decoration: BoxDecoration(
                      borderRadius: AppRadius.medium,
                      border: Border.all(color: colorScheme.outlineVariant),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (controller.isLoadingMoreLogs.value)
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        else
                          const Icon(Icons.expand_more, size: 18),
                        AppSpacing.widthXS,
                        const Text('Load More Logs'),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    });
  }
}

class _AuditLogTile extends StatelessWidget {
  final AdminAuditLogEntry entry;

  const _AuditLogTile({required this.entry});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isRevoke = entry.action.contains('revoke');
    final accent = isRevoke ? colorScheme.error : Colors.green;
    final timestamp = entry.createdAt != null
        ? entry.createdAt!.toLocal().toString().split('.').first
        : 'Pending timestamp';

    return TvFocusable(
      scale: 1.015,
      borderRadius: AppRadius.medium,
      showFocusDecoration: true,
      onTap: () {},
      child: AppCard(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _StatusChip(label: entry.actionLabel, color: accent),
                  _StatusChip(label: entry.source, color: colorScheme.outline),
                ],
              ),
              AppSpacing.heightXS,
              Text(
                'Target: ${entry.targetLabel}',
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              Text(
                'By: ${entry.actorLabel}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
              ),
              if (entry.reason != null && entry.reason!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    'Reason: ${entry.reason}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 4),
              Text(
                timestamp,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DialogActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? color;
  final bool autofocus;
  final VoidCallback onTap;

  const _DialogActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
    this.autofocus = false,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveColor = color ?? Theme.of(context).colorScheme.onSurface;
    return TvFocusable(
      autofocus: autofocus,
      scale: 1.03,
      borderRadius: AppRadius.medium,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(icon, size: 20, color: effectiveColor),
            AppSpacing.widthSM,
            Expanded(
              child: Text(
                label,
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: effectiveColor, fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatsSection extends StatelessWidget {
  final AdminStats? stats;

  const _StatsSection({required this.stats});

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final items = [
      ('Total Users', s?.totalUsers.toString() ?? '—', Icons.people_outline),
      ('Active Paid', s?.activePaid.toString() ?? '—', Icons.workspace_premium_outlined),
      ('Active Trial', s?.activeTrial.toString() ?? '—', Icons.hourglass_bottom_outlined),
      (
        'Comped / VIP',
        s != null ? (s.activeComped + s.activeOwnerVip).toString() : '—',
        Icons.verified_user_outlined,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 680 ? 4 : 2;
        final spacing = AppSpacing.sm;
        final itemWidth = (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final item in items)
              SizedBox(
                width: itemWidth,
                child: AppCard(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          item.$3,
                          size: 20,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        AppSpacing.heightXS,
                        Text(
                          item.$2,
                          style: Theme.of(context)
                              .textTheme
                              .headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          item.$1,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _UserTile extends StatelessWidget {
  final AdminUserRecord user;
  final bool isMutating;
  final VoidCallback onTap;

  const _UserTile({
    required this.user,
    required this.isMutating,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final sub = user.subscription;
    final isPremium = sub?.isPremiumActive ?? false;
    final badgeLabel = sub == null
        ? 'Free'
        : isPremium
            ? (sub.planName.isNotEmpty ? sub.planName : 'Premium')
            : sub.status == 'cancelled'
                ? 'Cancelled'
                : 'Free';

    return TvFocusable(
      scale: 1.02,
      borderRadius: AppRadius.medium,
      onTap: isMutating ? null : onTap,
      child: AppCard(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                backgroundColor: isPremium
                    ? colorScheme.primaryContainer
                    : colorScheme.surfaceContainerHighest,
                child: Icon(
                  user.isSuperAdmin
                      ? Icons.shield_outlined
                      : (isPremium ? Icons.star_outline : Icons.person_outline),
                  color: isPremium
                      ? colorScheme.onPrimaryContainer
                      : colorScheme.onSurfaceVariant,
                ),
              ),
              AppSpacing.widthMD,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: AppSpacing.xs,
                      runSpacing: AppSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          user.displayLabel,
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        if (user.isSuperAdmin)
                          _StatusChip(
                            label: 'Super Admin',
                            color: colorScheme.tertiary,
                          ),
                        _StatusChip(
                          label: badgeLabel,
                          color: isPremium ? Colors.green : colorScheme.outline,
                        ),
                      ],
                    ),
                    if (user.email != null && user.email != user.displayLabel) ...[
                      const SizedBox(height: 2),
                      Text(
                        user.email!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      'UID: ${user.uid}',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                    ),
                    if (user.lastSignInAt != null)
                      Text(
                        'Last sign-in: ${user.lastSignInAt}',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                      ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right,
                color: colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final String label;
  final Color color;

  const _StatusChip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: AppRadius.small,
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

class _DpadSearchField extends StatefulWidget {
  final ValueChanged<String> onChanged;

  const _DpadSearchField({required this.onChanged});

  @override
  State<_DpadSearchField> createState() => _DpadSearchFieldState();
}

class _DpadSearchFieldState extends State<_DpadSearchField> {
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(
      debugLabel: 'AdminSearchField',
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final scope = FocusScope.of(node.context ?? context);
        if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
          scope.focusInDirection(TraversalDirection.down);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
          scope.focusInDirection(TraversalDirection.up);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
    );
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      focusNode: _focusNode,
      onChanged: widget.onChanged,
      decoration: InputDecoration(
        hintText: 'Search users by email, name, or UID',
        prefixIcon: const Icon(Icons.search),
        border: OutlineInputBorder(
          borderRadius: AppRadius.medium,
        ),
        isDense: true,
      ),
    );
  }
}

class _CustomDaysDialog extends StatefulWidget {
  const _CustomDaysDialog();

  @override
  State<_CustomDaysDialog> createState() => _CustomDaysDialogState();
}

class _CustomDaysDialogState extends State<_CustomDaysDialog> {
  final TextEditingController _textController = TextEditingController(text: '30');

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Custom Duration (Days)'),
      content: TextField(
        controller: _textController,
        keyboardType: TextInputType.number,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Days (1 – 3650)',
          border: OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final parsed = int.tryParse(_textController.text.trim());
            if (parsed == null || parsed < 1 || parsed > 3650) return;
            Navigator.of(context).pop(parsed);
          },
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorBanner({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: AppRadius.medium,
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: colorScheme.onErrorContainer),
          AppSpacing.widthSM,
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: colorScheme.onErrorContainer),
            ),
          ),
          TvFocusable(
            borderRadius: AppRadius.small,
            scale: 1.04,
            onTap: onRetry,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(
                'Retry',
                style: TextStyle(
                  color: colorScheme.onErrorContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
