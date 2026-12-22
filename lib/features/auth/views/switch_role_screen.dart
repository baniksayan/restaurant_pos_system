import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/constants/app_strings.dart';
import 'package:restaurant_pos_system/core/utils/haptic_helper.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/features/auth/providers/auth_provider.dart';
import 'package:restaurant_pos_system/shared/widgets/buttons/animated_button.dart';
import 'package:restaurant_pos_system/shared/widgets/feedback/app_message_banner.dart';
import 'package:restaurant_pos_system/shared/widgets/overlays/hourglass_loading_overlay.dart';

/// Dedicated screen allowing an authenticated user with multiple eligible roles
/// (`Chef`, `POS Operator`, `Waiter`) to switch their active client viewing
/// interface cleanly without signing out or altering server-side permissions.
class SwitchRoleScreen extends StatefulWidget {
  const SwitchRoleScreen({super.key});

  @override
  State<SwitchRoleScreen> createState() => _SwitchRoleScreenState();
}

class _SwitchRoleScreenState extends State<SwitchRoleScreen> {
  AppRole? _selectedRole;
  bool _isSwitching = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final authProvider = context.read<AuthProvider>();
    final eligible = authProvider.eligibleRoles;
    if (authProvider.activeAppRole != null &&
        eligible.any((option) => option.role == authProvider.activeAppRole)) {
      _selectedRole = authProvider.activeAppRole;
    } else if (eligible.isNotEmpty) {
      _selectedRole = eligible.first.role;
    }
  }

  String _resolveUserDisplayName(AuthProvider authProvider) {
    final userDetails = HiveService.getAuthData()?.data?.userDetails;
    if (userDetails != null) {
      final fullName = [
        userDetails.firstName,
        userDetails.lastName,
      ].where((s) => s != null && s.trim().isNotEmpty).join(' ').trim();
      if (fullName.isNotEmpty) return fullName;
    }
    final email = HiveService.getLoggedInEmail() ?? authProvider.currentUser;
    if (email != null && email.trim().isNotEmpty) return email.trim();
    return 'Staff Account';
  }

  Future<void> _confirmSwitch(
    AuthProvider authProvider,
    EligibleRoleOption option,
  ) async {
    await HapticHelper.triggerFeedback();
    if (!mounted || _isSwitching) return;

    setState(() {
      _isSwitching = true;
      _errorMessage = null;
    });

    final ok = await authProvider.switchActiveRole(context, option);
    if (!mounted) return;

    if (ok) {
      final targetRoute = option.role.isChefInterface ? '/chef' : '/dashboard';
      Navigator.of(context, rootNavigator: true).pushNamedAndRemoveUntil(
        targetRoute,
        (_) => false,
      );
      return;
    }

    setState(() {
      _isSwitching = false;
      _errorMessage =
          authProvider.errorMessage ?? AppStrings.auth.couldNotSignIn;
    });
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = context.watch<AuthProvider>();
    final eligibleRoles = authProvider.eligibleRoles;
    final currentRole = authProvider.activeAppRole;
    final restaurantName = (authProvider.restaurantName ?? '').trim();
    final email =
        (HiveService.getLoggedInEmail() ?? authProvider.currentUser ?? '')
            .trim();
    final displayName = _resolveUserDisplayName(authProvider);

    EligibleRoleOption? selectedOption;
    for (final option in eligibleRoles) {
      if (option.role == _selectedRole) {
        selectedOption = option;
        break;
      }
    }
    selectedOption ??= eligibleRoles.isNotEmpty ? eligibleRoles.first : null;

    final isAlreadyActive =
        selectedOption != null && selectedOption.role == currentRole;

    return PopScope(
      canPop: !_isSwitching,
      child: Stack(
        children: [
          Scaffold(
            backgroundColor: AppColors.backgroundEnd,
            appBar: AppBar(
              title: Text(
                AppStrings.auth.switchRole,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              centerTitle: false,
              backgroundColor: AppColors.surface,
              foregroundColor: AppColors.textPrimary,
              elevation: 0,
              surfaceTintColor: Colors.transparent,
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(1),
                child: Container(height: 1, color: AppColors.border),
              ),
            ),
            body: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildContextCard(
                        displayName: displayName,
                        email: email,
                        restaurantName: restaurantName,
                        currentRoleLabel:
                            currentRole?.displayName ??
                            authProvider.userRole ??
                            'Active Session',
                      ),
                      const SizedBox(height: 20),
                      Text(
                        AppStrings.auth.chooseRole,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        AppStrings.auth.chooseRoleSubtitle,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (_errorMessage != null)
                        AppMessageBanner(
                          message: _errorMessage!,
                          type: MessageBannerType.error,
                          onDismiss: () => setState(() => _errorMessage = null),
                        ),
                      if (eligibleRoles.isEmpty)
                        AppMessageBanner(
                          message: AppStrings.auth.accessDeniedMessage,
                          type: MessageBannerType.error,
                          margin: EdgeInsets.zero,
                        )
                      else ...[
                        if (eligibleRoles.length == 1)
                          const AppMessageBanner(
                            message:
                                'Only one eligible application role is assigned to your account for this restaurant.',
                            type: MessageBannerType.info,
                          ),
                        ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: eligibleRoles.length,
                          separatorBuilder:
                              (_, __) => const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            final option = eligibleRoles[index];
                            final isSelected =
                                selectedOption?.role == option.role;
                            final isActive = option.role == currentRole;
                            return _buildRoleOptionCard(
                              option: option,
                              isSelected: isSelected,
                              isActive: isActive,
                              onTap:
                                  _isSwitching
                                      ? null
                                      : () {
                                        HapticHelper.triggerFeedback();
                                        setState(() {
                                          _selectedRole = option.role;
                                          _errorMessage = null;
                                        });
                                      },
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            bottomNavigationBar:
                eligibleRoles.isEmpty
                    ? null
                    : Container(
                      decoration: const BoxDecoration(
                        color: AppColors.surface,
                        border: Border(
                          top: BorderSide(color: AppColors.border, width: 1),
                        ),
                      ),
                      child: SafeArea(
                        top: false,
                        child: Center(
                          heightFactor: 1,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                12,
                                16,
                                16,
                              ),
                              child: AnimatedButton(
                                width: double.infinity,
                                height: 50,
                                text:
                                    selectedOption != null && !isAlreadyActive
                                        ? 'Switch to ${selectedOption.displayLabel}'
                                        : 'Currently Active Role',
                                isLoading: _isSwitching,
                                isEnabled:
                                    !_isSwitching &&
                                    selectedOption != null &&
                                    !isAlreadyActive,
                                backgroundColor: AppColors.primary,
                                onPressed:
                                    selectedOption != null && !isAlreadyActive
                                        ? () => _confirmSwitch(
                                          authProvider,
                                          selectedOption!,
                                        )
                                        : null,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
          ),
          if (_isSwitching)
            Positioned.fill(
              child: HourglassLoadingOverlay(
                message:
                    selectedOption != null
                        ? 'Switching to ${selectedOption.displayLabel}...'
                        : 'Switching role...',
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildContextCard({
    required String displayName,
    required String email,
    required String restaurantName,
    required String currentRoleLabel,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
        boxShadow: const [
          BoxShadow(
            color: AppColors.cardShadow,
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.badge_outlined,
              color: AppColors.primary,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                if (email.isNotEmpty && email != displayName) ...[
                  const SizedBox(height: 2),
                  Text(
                    email,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                if (restaurantName.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(
                        Icons.storefront_outlined,
                        size: 14,
                        color: AppColors.textSecondary,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          restaurantName,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: AppColors.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    'Current Role: $currentRoleLabel',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRoleOptionCard({
    required EligibleRoleOption option,
    required bool isSelected,
    required bool isActive,
    VoidCallback? onTap,
  }) {
    final borderColor =
        isSelected
            ? AppColors.primary
            : (isActive
                ? AppColors.success.withValues(alpha: 0.45)
                : AppColors.border);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color:
                isSelected
                    ? AppColors.primary.withValues(alpha: 0.06)
                    : AppColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: borderColor,
              width: isSelected ? 1.8 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color:
                      isSelected
                          ? AppColors.primary.withValues(alpha: 0.14)
                          : AppColors.cardBackground,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  option.role.icon,
                  color:
                      isSelected ? AppColors.primary : AppColors.textSecondary,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            option.displayLabel,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color:
                                  isSelected
                                      ? AppColors.primary
                                      : AppColors.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (isActive) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.success.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Text(
                              'Active',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppColors.success,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      option.role.subtitle,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Icon(
                isSelected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                color: isSelected ? AppColors.primary : AppColors.textHint,
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
