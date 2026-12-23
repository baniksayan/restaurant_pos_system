import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/core/constants/app_assets.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/constants/app_strings.dart';
import 'package:restaurant_pos_system/core/utils/haptic_helper.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/features/auth/providers/auth_provider.dart';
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
            body: Stack(
              children: [
                // Subtle soft indigo wave glow behind top-right hero illustration
                const Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: 290,
                  child: IgnorePointer(
                    child: CustomPaint(painter: _TopHeroWavePainter()),
                  ),
                ),

                SafeArea(
                  bottom: false,
                  child: Column(
                    children: [
                      // Clean top bar matching screenshot
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                        child: Row(
                          children: [
                            Material(
                              color: AppColors.primary.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(12),
                              child: InkWell(
                                onTap:
                                    _isSwitching
                                        ? null
                                        : () => Navigator.of(context).maybePop(),
                                borderRadius: BorderRadius.circular(12),
                                child: const SizedBox(
                                  width: 40,
                                  height: 40,
                                  child: Icon(
                                    Icons.arrow_back_rounded,
                                    size: 20,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Text(
                              AppStrings.auth.switchRole,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Main scrollable body
                      Expanded(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  // Hero Row: Title + Subtitle (left) | SVG Illustration (right)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 6,
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                AppStrings.auth.switchRole,
                                                style: const TextStyle(
                                                  fontSize: 26,
                                                  fontWeight: FontWeight.w800,
                                                  color: AppColors.textPrimary,
                                                  letterSpacing: -0.5,
                                                  height: 1.15,
                                                ),
                                              ),
                                              const SizedBox(height: 8),
                                              const Text(
                                                'Change your active role for\nthis session.',
                                                style: TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w500,
                                                  color:
                                                      AppColors.textSecondary,
                                                  height: 1.38,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        SvgPicture.asset(
                                          AppAssets.switchRoleIllustration,
                                          width: 148,
                                          fit: BoxFit.contain,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 12),

                                  // Signed-in Context Card
                                  _buildContextCard(
                                    displayName: displayName,
                                    email: email,
                                    restaurantName: restaurantName,
                                    currentRoleLabel:
                                        currentRole?.displayName ??
                                        authProvider.userRole ??
                                        'Active Session',
                                  ),
                                  const SizedBox(height: 22),

                                  // Section Heading
                                  const Text(
                                    'Choose a Role',
                                    style: TextStyle(
                                      fontSize: 18.5,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.textPrimary,
                                      letterSpacing: -0.3,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    AppStrings.auth.chooseRoleSubtitle,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                      color: AppColors.textSecondary,
                                      height: 1.35,
                                    ),
                                  ),
                                  const SizedBox(height: 14),

                                  if (_errorMessage != null)
                                    AppMessageBanner(
                                      message: _errorMessage!,
                                      type: MessageBannerType.error,
                                      onDismiss:
                                          () => setState(
                                            () => _errorMessage = null,
                                          ),
                                    ),

                                  if (eligibleRoles.isEmpty)
                                    AppMessageBanner(
                                      message:
                                          AppStrings.auth.accessDeniedMessage,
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
                                      physics:
                                          const NeverScrollableScrollPhysics(),
                                      itemCount: eligibleRoles.length,
                                      separatorBuilder:
                                          (_, __) => const SizedBox(height: 12),
                                      itemBuilder: (context, index) {
                                        final option = eligibleRoles[index];
                                        final isSelected =
                                            selectedOption?.role == option.role;
                                        final isActive =
                                            option.role == currentRole;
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
                                                      _selectedRole =
                                                          option.role;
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
                      ),
                    ],
                  ),
                ),
              ],
            ),
            bottomNavigationBar:
                eligibleRoles.isEmpty
                    ? null
                    : Container(
                      color: AppColors.backgroundEnd,
                      child: SafeArea(
                        top: false,
                        child: Center(
                          heightFactor: 1,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                10,
                                16,
                                18,
                              ),
                              child: _buildPrimarySwitchButton(
                                selectedOption: selectedOption,
                                isAlreadyActive: isAlreadyActive,
                                onPressed:
                                    !_isSwitching &&
                                            selectedOption != null &&
                                            !isAlreadyActive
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

  Widget _buildPrimarySwitchButton({
    required EligibleRoleOption? selectedOption,
    required bool isAlreadyActive,
    required VoidCallback? onPressed,
  }) {
    final bool enabled = onPressed != null;
    final label =
        selectedOption != null && !isAlreadyActive
            ? 'Switch to ${selectedOption.displayLabel}'
            : 'Currently Active Role';

    return Container(
      height: 52,
      decoration: BoxDecoration(
        gradient:
            enabled
                ? const LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [AppColors.primary, AppColors.primaryDark],
                )
                : null,
        color: enabled ? null : AppColors.border,
        borderRadius: BorderRadius.circular(18),
        boxShadow:
            enabled
                ? [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.34),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ]
                : null,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(18),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.swap_horiz_rounded,
                  size: 21,
                  color: enabled ? Colors.white : AppColors.textSecondary,
                ),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: enabled ? Colors.white : AppColors.textSecondary,
                    letterSpacing: 0.1,
                  ),
                ),
              ],
            ),
          ),
        ),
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
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.06),
            blurRadius: 16,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(
              Icons.badge_outlined,
              color: AppColors.primary,
              size: 26,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                    letterSpacing: -0.2,
                  ),
                ),
                if (email.isNotEmpty && email != displayName) ...[
                  const SizedBox(height: 2),
                  Text(
                    email,
                    style: const TextStyle(
                      fontSize: 12.8,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                if (restaurantName.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      const Icon(
                        Icons.storefront_outlined,
                        size: 14.5,
                        color: AppColors.textPrimary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          restaurantName,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    'Current Role: $currentRoleLabel',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryDark,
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

  List<_RoleFeatureChip> _featuresForRole(AppRole role) {
    switch (role) {
      case AppRole.chef:
        return const [
          _RoleFeatureChip(
            icon: Icons.tv_rounded,
            label: 'View Orders',
          ),
          _RoleFeatureChip(
            icon: Icons.timer_outlined,
            label: 'Manage Kitchen',
          ),
        ];
      case AppRole.posOperator:
        return const [
          _RoleFeatureChip(
            icon: Icons.table_restaurant_outlined,
            label: 'Manage Tables',
          ),
          _RoleFeatureChip(
            icon: Icons.credit_card_rounded,
            label: 'Billing & Payments',
          ),
        ];
      case AppRole.waiter:
        return const [
          _RoleFeatureChip(
            icon: Icons.table_restaurant_outlined,
            label: 'Take Orders',
          ),
          _RoleFeatureChip(
            icon: Icons.room_service_outlined,
            label: 'Serve Guests',
          ),
        ];
    }
  }

  Color _tileBgForRole(AppRole role) {
    switch (role) {
      case AppRole.chef:
        return AppColors.accent.withValues(alpha: 0.1);
      case AppRole.posOperator:
        return AppColors.primary.withValues(alpha: 0.1);
      case AppRole.waiter:
        return AppColors.info.withValues(alpha: 0.1);
    }
  }

  Color _tileIconColorForRole(AppRole role) {
    switch (role) {
      case AppRole.chef:
        return AppColors.accent;
      case AppRole.posOperator:
        return AppColors.primary;
      case AppRole.waiter:
        return AppColors.info;
    }
  }

  Widget _buildRoleOptionCard({
    required EligibleRoleOption option,
    required bool isSelected,
    required bool isActive,
    VoidCallback? onTap,
  }) {
    final features = _featuresForRole(option.role);
    final tileBg = _tileBgForRole(option.role);
    final tileIconColor = _tileIconColorForRole(option.role);

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isSelected ? AppColors.primary : AppColors.border,
          width: isSelected ? 1.8 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color:
                isSelected
                    ? AppColors.primary.withValues(alpha: 0.1)
                    : AppColors.cardShadow,
            blurRadius: isSelected ? 14 : 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: tileBg,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(
                    option.role.icon,
                    color: tileIconColor,
                    size: 27,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              option.displayLabel,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary,
                                letterSpacing: -0.2,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (isActive) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.success.withValues(
                                  alpha: 0.14,
                                ),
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
                          fontSize: 12.8,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 9),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children:
                            features.map((f) {
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color:
                                      isSelected
                                          ? AppColors.primary.withValues(
                                            alpha: 0.08,
                                          )
                                          : AppColors.backgroundStart,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      f.icon,
                                      size: 12.5,
                                      color: AppColors.textPrimary,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      f.label,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                _buildRadioIndicator(isSelected),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRadioIndicator(bool isSelected) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: isSelected ? AppColors.primary : AppColors.textHint,
          width: isSelected ? 2.2 : 1.8,
        ),
      ),
      child:
          isSelected
              ? Center(
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: const BoxDecoration(
                    color: AppColors.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              )
              : null,
    );
  }
}

class _RoleFeatureChip {
  final IconData icon;
  final String label;

  const _RoleFeatureChip({required this.icon, required this.label});
}

class _TopHeroWavePainter extends CustomPainter {
  const _TopHeroWavePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final path =
        Path()
          ..moveTo(size.width * 0.36, size.height)
          ..quadraticBezierTo(
            size.width * 0.56,
            size.height * 0.48,
            size.width * 0.74,
            size.height * 0.28,
          )
          ..quadraticBezierTo(
            size.width * 0.9,
            size.height * 0.08,
            size.width,
            size.height * 0.16,
          )
          ..lineTo(size.width, size.height)
          ..close();

    final upperBlob =
        Path()
          ..moveTo(size.width * 0.54, 0)
          ..lineTo(size.width, 0)
          ..lineTo(size.width, size.height * 0.72)
          ..quadraticBezierTo(
            size.width * 0.82,
            size.height * 0.96,
            size.width * 0.62,
            size.height * 0.58,
          )
          ..quadraticBezierTo(
            size.width * 0.45,
            size.height * 0.24,
            size.width * 0.54,
            0,
          )
          ..close();

    canvas.drawPath(
      upperBlob,
      Paint()..color = AppColors.primaryLight.withValues(alpha: 0.14),
    );
    canvas.drawPath(
      path,
      Paint()..color = AppColors.primary.withValues(alpha: 0.06),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
