import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../../core/routes/app_routes.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../data/services/active_profile_service.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_scaffold.dart';
import '../../../shared/widgets/tv_focusable.dart';
import '../../../shared/widgets/tv_keyboard_aware_scroll_view.dart';
import '../../../shared/widgets/app_text_field.dart';
import 'auth_controller.dart';

class CompleteProfilePage extends StatefulWidget {
  const CompleteProfilePage({super.key});

  @override
  State<CompleteProfilePage> createState() => _CompleteProfilePageState();
}

class _CompleteProfilePageState extends State<CompleteProfilePage> {
  late final AuthController controller;
  final displayNameController = TextEditingController();

  @override
  void initState() {
    super.initState();
    controller = Get.find<AuthController>();
    final existingName = controller.currentUser.value?.displayName;
    if (existingName != null && existingName.isNotEmpty) {
      displayNameController.text = existingName;
    }
  }

  @override
  void dispose() {
    displayNameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AppScaffold(
      title: 'Complete Profile',
      showNavigation: false,
      showAppBar: false,
      body: SafeArea(
        child: TvKeyboardAwareScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          maxWidth: 420.0,
        child: AppCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  TvFocusable(
                    onTap: () => Get.back(),
                    scale: 1.0,
                    borderRadius: AppRadius.medium,
                    child: const IconButton(
                      icon: Icon(AppIcons.back),
                      onPressed: null,
                    ),
                  ),
                  AppSpacing.widthSM,
                  Expanded(
                    child: Text(
                      'Complete Your Profile',
                      style: AppTypography.getTitle(
                        color: colorScheme.onSurface,
                      ).copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              AppSpacing.heightLG,
              Text(
                'Tell us a bit more about yourself to get started.',
                style: AppTypography.getBody(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              AppSpacing.heightLG,
              Obx(
                () => Column(
                  children: [
                    if (controller.errorMessage.value.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: colorScheme.error.withValues(alpha: 0.1),
                          borderRadius: AppRadius.medium,
                          border: Border.all(
                            color: colorScheme.error.withValues(alpha: 0.3),
                            width: 1.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              AppIcons.error,
                              color: colorScheme.error,
                              size: 18.0,
                            ),
                            AppSpacing.widthSM,
                            Expanded(
                              child: Text(
                                controller.errorMessage.value,
                                style: AppTypography.getCaption(
                                  color: colorScheme.error,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    AppSpacing.heightMD,
                    AppTextField(
                      labelText: 'Display Name',
                      hintText: 'How should we call you?',
                      controller: displayNameController,
                      keyboardType: TextInputType.name,
                      prefixIcon: Icons.person_outline,
                      onChanged: (_) => controller.clearError(),
                    ),
                    AppSpacing.heightLG,
                    Obx(
                      () => AppButton.primary(
                        text: 'Continue',
                        isLoading: controller.isLoading.value,
                        onPressed: () async {
                          final name = displayNameController.text.trim();
                          if (name.isNotEmpty) {
                            final current = controller.currentUser.value;
                            if (current != null) {
                              controller.currentUser.value = current.copyWith(
                                displayName: name,
                              );
                            }
                            if (Get.isRegistered<ActiveProfileService>()) {
                              await Get.find<ActiveProfileService>()
                                  .syncWithAuthenticatedUser(displayName: name);
                            }
                          }
                          Get.offAllNamed(AppRoutes.home);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  }
}
