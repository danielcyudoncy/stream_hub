import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/empty_view.dart';
import '../controllers/admin_controller.dart';
import '../models/admin_models.dart';

class AdminPage extends GetView<AdminController> {
  const AdminPage({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Super Admin Console'),
        actions: [
          Obx(() {
            if (!controller.isAuthorized.value) return const SizedBox.shrink();
            return IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh',
              onPressed: controller.isLoading.value ? null : controller.refreshAll,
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

        return RefreshIndicator(
          onRefresh: controller.refreshAll,
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              if (controller.errorMessage.value.isNotEmpty) ...[
                _ErrorBanner(
                  message: controller.errorMessage.value,
                  onRetry: controller.refreshAll,
                ),
                AppSpacing.heightMD,
              ],
              _StatsSection(stats: controller.stats.value),
              AppSpacing.heightLG,
              TextField(
                onChanged: (value) => controller.searchQuery.value = value,
                decoration: InputDecoration(
                  hintText: 'Search users by email, name, or UID',
                  prefixIcon: const Icon(Icons.search),
                  border: OutlineInputBorder(
                    borderRadius: AppRadius.medium,
                  ),
                  isDense: true,
                ),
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
                        onGrant: (grantType, days) => _confirmGrant(
                          context,
                          user: user,
                          grantType: grantType,
                          days: days,
                        ),
                        onRevoke: () => _confirmRevoke(context, user: user),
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
                    child: OutlinedButton.icon(
                      onPressed: controller.isLoadingMore.value
                          ? null
                          : controller.loadMoreUsers,
                      icon: controller.isLoadingMore.value
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.expand_more),
                      label: const Text('Load More Users'),
                    ),
                  ),
                );
              }),
            ],
          ),
        );
      }),
    );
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

  Future<int?> _promptDaysDialog(BuildContext context) async {
    final textController = TextEditingController(text: '30');
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Custom Duration (Days)'),
        content: TextField(
          controller: textController,
          keyboardType: TextInputType.number,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Days (1 – 3650)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final parsed = int.tryParse(textController.text.trim());
              if (parsed == null || parsed < 1 || parsed > 3650) return;
              Navigator.of(ctx).pop(parsed);
            },
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    textController.dispose();
    return result;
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
  final void Function(AdminGrantType grantType, int? days) onGrant;
  final VoidCallback onRevoke;

  const _UserTile({
    required this.user,
    required this.isMutating,
    required this.onGrant,
    required this.onRevoke,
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

    return AppCard(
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
                        color: isPremium
                            ? Colors.green
                            : colorScheme.outline,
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
            PopupMenuButton<String>(
              enabled: !isMutating,
              tooltip: 'Manage access',
              onSelected: (value) {
                switch (value) {
                  case 'lifetime':
                    onGrant(AdminGrantType.lifetime, null);
                    break;
                  case 'owner_vip':
                    onGrant(AdminGrantType.ownerVip, null);
                    break;
                  case 'trial':
                    onGrant(AdminGrantType.trial, null);
                    break;
                  case 'days':
                    onGrant(AdminGrantType.days, null);
                    break;
                  case 'revoke':
                    onRevoke();
                    break;
                }
              },
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 'lifetime',
                  child: Text('Grant Lifetime Premium'),
                ),
                const PopupMenuItem(
                  value: 'trial',
                  child: Text('Grant 30-Day Trial'),
                ),
                const PopupMenuItem(
                  value: 'days',
                  child: Text('Grant Custom Days…'),
                ),
                const PopupMenuItem(
                  value: 'owner_vip',
                  child: Text('Grant Owner Lifetime VIP'),
                ),
                if (isPremium) const PopupMenuDivider(),
                if (isPremium)
                  PopupMenuItem(
                    value: 'revoke',
                    child: Text(
                      'Revoke Access',
                      style: TextStyle(color: colorScheme.error),
                    ),
                  ),
              ],
            ),
          ],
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
          TextButton(
            onPressed: onRetry,
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}
