import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/constants/app_strings.dart';
import 'package:restaurant_pos_system/core/utils/app_validators.dart';
import 'package:restaurant_pos_system/core/utils/haptic_helper.dart';
import 'package:restaurant_pos_system/core/utils/url_helper.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/data/models/auth_api_res_model.dart';
import 'package:restaurant_pos_system/features/chef/providers/chef_provider.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/dashboard_provider.dart';
import 'package:restaurant_pos_system/shared/widgets/animations/fade_in_animation.dart';
import 'package:restaurant_pos_system/shared/widgets/buttons/animated_button.dart';
import 'package:restaurant_pos_system/shared/widgets/dialogs/access_denied_dialog.dart';
import 'package:restaurant_pos_system/shared/widgets/feedback/app_message_banner.dart';
import 'package:restaurant_pos_system/shared/widgets/forms/custom_text_field.dart';
import '../providers/auth_provider.dart';

class LoginForm extends StatefulWidget {
  final VoidCallback onForgotPassword;
  final VoidCallback onLoginSuccess;

  const LoginForm({
    super.key,
    required this.onForgotPassword,
    required this.onLoginSuccess,
  });

  @override
  State<LoginForm> createState() => _LoginFormState();
}

class _LoginFormState extends State<LoginForm> {
  final _emailFormKey = GlobalKey<FormState>();
  final _passwordFormKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _agreeToTerms = true;

  @override
  void initState() {
    super.initState();
    _emailController.addListener(_clearErrorOnTyping);
    _passwordController.addListener(_clearErrorOnTyping);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final auth = context.read<AuthProvider>();
      if (auth.pendingEmail.isNotEmpty && _emailController.text.isEmpty) {
        _emailController.text = auth.pendingEmail;
      }
    });
  }

  void _clearErrorOnTyping() {
    if (!mounted) return;
    final auth = context.read<AuthProvider>();
    if (auth.errorMessage != null) {
      auth.clearError();
    }
  }

  @override
  void dispose() {
    _emailController.removeListener(_clearErrorOnTyping);
    _passwordController.removeListener(_clearErrorOnTyping);
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _handleEmailSubmit() async {
    if (!_agreeToTerms) return;
    if (_emailFormKey.currentState?.validate() != true) return;
    if (!mounted) return;

    HapticHelper.triggerFeedback();

    final authProvider = context.read<AuthProvider>();
    final ok = await authProvider.lookupRestaurants(_emailController.text);
    if (ok && mounted) {
      _passwordController.clear();
    }
  }

  void _handleRestaurantConfirm(AuthProvider authProvider) {
    if (authProvider.selectedRestaurant == null || authProvider.isLoading) {
      return;
    }
    HapticHelper.triggerFeedback();
    _passwordController.clear();
    authProvider.confirmRestaurantSelection();
  }

  Future<void> _handlePasswordSubmit() async {
    if (_passwordFormKey.currentState?.validate() != true) return;
    if (!mounted) return;

    HapticHelper.triggerFeedback();

    final authProvider = context.read<AuthProvider>();
    final outcome = await authProvider.submitPassword(
      context,
      _passwordController.text,
    );
    if (!mounted) return;

    if (outcome == LoginOutcome.accessDenied || authProvider.accessDenied) {
      await _showAccessDeniedDialog(authProvider);
      return;
    }

    if (outcome == LoginOutcome.authenticated && mounted) {
      await _navigateAfterAuth();
    }
  }

  Future<void> _handleRoleConfirm(AuthProvider authProvider) async {
    final chosen = authProvider.pendingSelectedRole;
    if (chosen == null || authProvider.isLoading) return;

    HapticHelper.triggerFeedback();
    final outcome = await authProvider.completeRoleSelection(context, chosen);
    if (!mounted) return;

    if (outcome == LoginOutcome.authenticated) {
      await _navigateAfterAuth();
    }
  }

  Future<void> _handleOutletSelect(Location outlet) async {
    if (!mounted) return;
    HapticHelper.triggerFeedback();

    final authProvider = context.read<AuthProvider>();
    if (authProvider.isLoading) return;

    final ok = await authProvider.completeOutletSelection(context, outlet);
    if (ok && mounted) {
      await _navigateAfterAuth();
    }
  }

  Future<void> _navigateAfterAuth() async {
    if (!mounted) return;
    final apiLocations = HiveService.getLocations();

    if (HiveService.isChefLoggedIn()) {
      if (apiLocations.isNotEmpty && mounted) {
        try {
          await context.read<ChefProvider>().updateLocationsFromApi(
            apiLocations,
          );
        } catch (_) {}
        if (mounted) {
          try {
            context.read<DashboardProvider>().updateLocationsFromApi(
              apiLocations,
            );
          } catch (_) {}
        }
      }
      if (mounted) {
        Navigator.of(context).pushReplacementNamed('/chef');
      }
      return;
    }

    if (apiLocations.isNotEmpty && mounted) {
      try {
        context.read<DashboardProvider>().updateLocationsFromApi(apiLocations);
      } catch (_) {}
    }

    widget.onLoginSuccess();
  }

  Future<void> _showAccessDeniedDialog(AuthProvider authProvider) async {
    await AccessDeniedDialog.show(
      context,
      onDismiss: () {
        authProvider.clearAccessDenied();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return FadeInAnimation(
      delay: const Duration(milliseconds: 600),
      child: Consumer<AuthProvider>(
        builder: (context, auth, _) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (auth.errorMessage != null && auth.errorMessage!.isNotEmpty)
                AppMessageBanner(
                  message: auth.errorMessage!,
                  type: MessageBannerType.error,
                  onDismiss: () => auth.clearError(),
                ),
              _buildStepBody(auth),
            ],
          );
        },
      ),
    );
  }

  Widget _buildStepBody(AuthProvider auth) {
    switch (auth.loginStep) {
      case LoginStep.email:
        return _buildEmailStep(auth);
      case LoginStep.chooseRestaurant:
        return _buildRestaurantPickerStep(auth);
      case LoginStep.password:
        return _buildPasswordStep(auth);
      case LoginStep.chooseRole:
        return _buildRolePickerStep(auth);
      case LoginStep.chooseOutlet:
        return _buildOutletPickerStep(auth);
    }
  }

  Widget _buildEmailStep(AuthProvider auth) {
    final isEnabled = _agreeToTerms && !auth.isLoading;
    return Form(
      key: _emailFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CustomTextField(
            label: AppStrings.auth.emailAddress,
            hintText: AppStrings.auth.enterEmailAddress,
            controller: _emailController,
            prefixIcon: Icons.email_outlined,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.done,
            enabled: !auth.isLoading,
            onFieldSubmitted: (_) {
              if (isEnabled) _handleEmailSubmit();
            },
            validator: AppValidators.email,
          ),
          const SizedBox(height: 14),
          _buildTermsAndPrivacyConsent(),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: AnimatedButton(
              text: AppStrings.auth.continueLabel,
              onPressed: isEnabled ? _handleEmailSubmit : null,
              isEnabled: isEnabled,
              isLoading: auth.isLoading,
              backgroundColor: AppColors.primary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRestaurantPickerStep(AuthProvider auth) {
    final selectedSiteId = auth.selectedRestaurant?.siteId;
    final canContinue = auth.selectedRestaurant != null && !auth.isLoading;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildIdentityChip(
          icon: Icons.email_outlined,
          label: auth.pendingEmail,
          actionLabel: 'Change',
          onAction:
              auth.isLoading
                  ? null
                  : () {
                    auth.goBackToEmail();
                  },
        ),
        const SizedBox(height: 14),
        Text(
          AppStrings.auth.chooseRestaurantSubtitle,
          style: const TextStyle(
            fontSize: 13,
            color: AppColors.textSecondary,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 14),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 240),
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: auth.availableRestaurants.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final restaurant = auth.availableRestaurants[index];
              final isSelected =
                  selectedSiteId != null &&
                  selectedSiteId == restaurant.siteId;
              return _buildSelectionTile(
                icon: Icons.storefront_rounded,
                title: restaurant.name,
                isSelected: isSelected,
                onTap:
                    auth.isLoading
                        ? null
                        : () {
                          HapticHelper.triggerFeedback();
                          auth.setSelectedRestaurant(restaurant);
                        },
              );
            },
          ),
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: AnimatedButton(
            text: AppStrings.auth.continueLabel,
            onPressed:
                canContinue ? () => _handleRestaurantConfirm(auth) : null,
            isEnabled: canContinue,
            isLoading: auth.isLoading,
            backgroundColor: AppColors.primary,
          ),
        ),
      ],
    );
  }

  Widget _buildPasswordStep(AuthProvider auth) {
    final isEnabled = !auth.isLoading;
    final hasMultiRestaurants = auth.availableRestaurants.isNotEmpty;

    return Form(
      key: _passwordFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (auth.selectedRestaurant != null) ...[
            _buildIdentityChip(
              icon: Icons.storefront_rounded,
              label: auth.selectedRestaurant!.name,
              actionLabel: hasMultiRestaurants ? 'Change' : null,
              onAction:
                  (hasMultiRestaurants && !auth.isLoading)
                      ? () {
                        _passwordController.clear();
                        auth.goBackToRestaurantPicker();
                      }
                      : null,
            ),
            const SizedBox(height: 8),
          ],
          _buildIdentityChip(
            icon: Icons.email_outlined,
            label: auth.pendingEmail,
            actionLabel: 'Change',
            onAction:
                auth.isLoading
                    ? null
                    : () {
                      _passwordController.clear();
                      _emailController.text = auth.pendingEmail;
                      auth.goBackToEmail();
                    },
          ),
          const SizedBox(height: 16),
          CustomTextField(
            label: AppStrings.auth.password,
            hintText: AppStrings.auth.enterPassword,
            controller: _passwordController,
            prefixIcon: Icons.lock_outline,
            obscureText: _obscurePassword,
            textInputAction: TextInputAction.done,
            enabled: !auth.isLoading,
            onFieldSubmitted: (_) {
              if (isEnabled) _handlePasswordSubmit();
            },
            suffixIcon: IconButton(
              icon: Icon(
                _obscurePassword ? Icons.visibility_off : Icons.visibility,
                color: AppColors.textSecondary,
              ),
              onPressed: () {
                setState(() {
                  _obscurePassword = !_obscurePassword;
                });
              },
            ),
            validator:
                (value) => AppValidators.required(value, 'your password'),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: AnimatedButton(
              text: AppStrings.auth.signIn,
              onPressed: isEnabled ? _handlePasswordSubmit : null,
              isEnabled: isEnabled,
              isLoading: auth.isLoading,
              backgroundColor: AppColors.primary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRolePickerStep(AuthProvider auth) {
    final selectedRole = auth.pendingSelectedRole?.role;
    final canContinue =
        auth.pendingSelectedRole != null && !auth.isLoading;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildIdentityChip(
          icon: Icons.person_outline_rounded,
          label: auth.pendingEmail,
          actionLabel: 'Back',
          onAction:
              auth.isLoading
                  ? null
                  : () {
                    _passwordController.clear();
                    auth.goBackToEmail();
                  },
        ),
        const SizedBox(height: 14),
        Text(
          AppStrings.auth.chooseRoleSubtitle,
          style: const TextStyle(
            fontSize: 13,
            color: AppColors.textSecondary,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 14),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 240),
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: auth.pendingEligibleRoles.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final option = auth.pendingEligibleRoles[index];
              final isSelected = selectedRole == option.role;
              return _buildSelectionTile(
                icon: option.role.icon,
                title: option.displayLabel,
                subtitle: option.role.subtitle,
                isSelected: isSelected,
                onTap:
                    auth.isLoading
                        ? null
                        : () {
                          HapticHelper.triggerFeedback();
                          auth.setSelectedRoleDraft(option);
                        },
              );
            },
          ),
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: AnimatedButton(
            text: AppStrings.auth.continueLabel,
            onPressed: canContinue ? () => _handleRoleConfirm(auth) : null,
            isEnabled: canContinue,
            isLoading: auth.isLoading,
            backgroundColor: AppColors.primary,
          ),
        ),
      ],
    );
  }

  Widget _buildOutletPickerStep(AuthProvider auth) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildIdentityChip(
          icon: Icons.person_outline_rounded,
          label: auth.pendingEmail,
          actionLabel: 'Back',
          onAction:
              auth.isLoading
                  ? null
                  : () {
                    _passwordController.clear();
                    auth.goBackToEmail();
                  },
        ),
        const SizedBox(height: 14),
        Text(
          AppStrings.auth.chooseOutletSubtitle,
          style: const TextStyle(
            fontSize: 13,
            color: AppColors.textSecondary,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 14),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: auth.pendingOutlets.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final outlet = auth.pendingOutlets[index];
              final name =
                  (outlet.locationName ?? '').trim().isNotEmpty
                      ? outlet.locationName!.trim()
                      : 'Outlet ${outlet.locationId ?? index + 1}';
              final address = (outlet.locAddress ?? '').trim();
              return _buildSelectionTile(
                icon: Icons.location_on_outlined,
                title: name,
                subtitle: address.isNotEmpty ? address : outlet.locationType,
                isLoading: auth.isLoading,
                onTap: auth.isLoading ? null : () => _handleOutletSelect(outlet),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildIdentityChip({
    required IconData icon,
    required String label,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppColors.primary.withValues(alpha: 0.16),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, size: 17, color: AppColors.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                actionLabel,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.primary,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSelectionTile({
    required IconData icon,
    required String title,
    String? subtitle,
    bool isSelected = false,
    bool isLoading = false,
    VoidCallback? onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color:
                isSelected
                    ? AppColors.primary.withValues(alpha: 0.08)
                    : Colors.white.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color:
                  isSelected
                      ? AppColors.primary
                      : const Color(0xFFE2E8F0),
              width: isSelected ? 1.5 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color:
                      isSelected
                          ? AppColors.primary
                          : AppColors.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  icon,
                  size: 19,
                  color: isSelected ? Colors.white : AppColors.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight:
                            isSelected ? FontWeight.w700 : FontWeight.w600,
                        color:
                            isSelected
                                ? AppColors.primary
                                : AppColors.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (subtitle != null && subtitle.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle.trim(),
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              if (isLoading)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (isSelected)
                const Icon(
                  Icons.check_circle_rounded,
                  size: 20,
                  color: AppColors.primary,
                )
              else
                const Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 14,
                  color: AppColors.textSecondary,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTermsAndPrivacyConsent() {
    return InkWell(
      onTap: () {
        setState(() {
          _agreeToTerms = !_agreeToTerms;
        });
      },
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 24,
              width: 24,
              child: Checkbox(
                value: _agreeToTerms,
                onChanged: (val) {
                  setState(() {
                    _agreeToTerms = val ?? false;
                  });
                },
                activeColor: AppColors.primary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    AppStrings.auth.iAgreeToThe,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                      height: 1.35,
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => UrlHelper.openUrl(
                      context,
                      AppStrings.termsAndConditionsUrl,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        AppStrings.auth.termsAndConditions,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.primary,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.underline,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ),
                  Text(
                    AppStrings.auth.and,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                      height: 1.35,
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => UrlHelper.openUrl(
                      context,
                      AppStrings.privacyPolicyUrl,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        AppStrings.auth.privacyPolicy,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.primary,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.underline,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
