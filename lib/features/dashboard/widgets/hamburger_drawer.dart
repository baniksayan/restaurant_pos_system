// lib/features/dashboard/widgets/hamburger_drawer.dart

import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/core/constants/app_assets.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/constants/app_gradients.dart';
import 'package:restaurant_pos_system/features/orders/views/orders_management_view.dart';
import 'package:restaurant_pos_system/features/orders/views/ready_to_collect_orders_view.dart';
import 'package:restaurant_pos_system/features/payment/views/pending_payments_view.dart';
import 'package:restaurant_pos_system/features/orders/views/reprint_view.dart';
import 'package:restaurant_pos_system/features/billing/widgets/combined_billing_dialog.dart';
import 'package:restaurant_pos_system/features/day_end/providers/day_end_provider.dart';
import 'package:restaurant_pos_system/features/day_end/views/day_end_view.dart';
import 'package:restaurant_pos_system/features/profile/views/profile_view.dart';
import 'package:restaurant_pos_system/shared/widgets/overlays/hourglass_loading_overlay.dart';
import 'package:restaurant_pos_system/shared/widgets/dialogs/sign_out_confirmation_dialog.dart';
import '../providers/dashboard_provider.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/features/auth/providers/auth_provider.dart';
import 'package:restaurant_pos_system/features/auth/views/switch_role_screen.dart';
import 'package:restaurant_pos_system/features/auth/widgets/switch_restaurant_dialog.dart';
import 'package:restaurant_pos_system/core/constants/app_strings.dart';
import 'package:restaurant_pos_system/core/utils/snackbar_helper.dart';
import 'package:restaurant_pos_system/shared/widgets/feedback/app_version_label.dart';

class HamburgerDrawer extends StatefulWidget {
  final String selectedLocation;
  final Function(String) onLocationChanged;
  final Function(String) onStatusFilterChanged;
  final String selectedStatusFilter;

  const HamburgerDrawer({
    super.key,
    required this.selectedLocation,
    required this.onLocationChanged,
    required this.onStatusFilterChanged,
    required this.selectedStatusFilter,
  });

  @override
  State<HamburgerDrawer> createState() => _HamburgerDrawerState();
}

class _HamburgerDrawerState extends State<HamburgerDrawer> {
  @override
  Widget build(BuildContext context) {
    return Drawer(
      backgroundColor: Colors.transparent,
      elevation: 0,
      width: 300,
      child: ClipRRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.45),
              border: Border(
                right: BorderSide(
                  color: Colors.white.withValues(alpha: 0.65),
                  width: 1.5,
                ),
              ),
            ),
            child: SafeArea(
              child: Column(
                children: [
                  // Glassmorphic Drawer Header
                  _buildDrawerHeader(),

                  // Scrollable Content
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Section 1: Locations
                          _buildSectionHeader(
                            'LOCATIONS',
                            Icons.location_on_rounded,
                          ),
                          const SizedBox(height: 6),
                          _buildLocationFilters(),
                          const SizedBox(height: 16),

                          // Section 2: Quick Actions
                          _buildSectionHeader(
                            'QUICK ACTIONS',
                            Icons.grid_view_rounded,
                          ),
                          const SizedBox(height: 6),
                          _buildOrdersManagementTile(),
                          const SizedBox(height: 6),
                          // Bills can be raised and settled later, and a split
                          // bill leaves several open on one order — without a
                          // list of their own the only way back to an unpaid
                          // bill is the table that produced it, which fails
                          // once that table has been reused.
                          _buildCleanNavTile(
                            title: 'Pending Payments',
                            subtitle: 'Collect on unpaid bills',
                            icon: Icons.account_balance_wallet_outlined,
                            onTap: () {
                              Navigator.pop(context);
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const PendingPaymentsView(),
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: 6),
                          _buildCleanNavTile(
                            title: 'Combine / Customer Bill',
                            subtitle: 'Bill multiple tables or by customer',
                            icon: Icons.merge_type_rounded,
                            onTap: () {
                              Navigator.pop(context);
                              CombinedBillingDialog.show(context);
                            },
                          ),
                          const SizedBox(height: 6),
                          // Look back at any past bill or KOT and
                          // reprint/view it — one entry, two tabs, rather
                          // than splitting bills and KOTs across separate
                          // drawer rows.
                          _buildCleanNavTile(
                            title: 'Reprint',
                            subtitle: 'Past bills and KOTs',
                            icon: Icons.print_outlined,
                            onTap: () {
                              Navigator.pop(context);
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const ReprintView(),
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: 6),
                          // Orders prepared by kitchen and waiting to be
                          // collected from the kitchen pass by the waiter.
                          _buildReadyToCollectTile(),
                          const SizedBox(height: 6),
                          _buildDayEndTile(context),
                          const SizedBox(height: 16),

                          // Section 3: Clean Account List (Profile)
                          _buildSectionHeader(
                            'ACCOUNT',
                            Icons.account_circle_rounded,
                          ),
                          const SizedBox(height: 6),
                          _buildCleanAccountList(),
                          const SizedBox(height: 12),
                        ],
                      ),
                    ),
                  ),

                  // App Version Label (Just Above Sign Out Button)
                  const AppVersionLabel(),
                  const SizedBox(height: 6),

                  // Dedicated Logout Button Fixed at Bottom
                  _buildLogoutButton(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title, IconData icon) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 14, color: AppColors.textSecondary),
          const SizedBox(width: 6),
          Text(
            title,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondary,
              letterSpacing: 0.8,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDrawerHeader() {
    final restaurantName = (HiveService.getRestaurantName() ?? '').trim();
    return Container(
      padding: const EdgeInsets.all(16),
      margin: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.75),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              gradient: AppGradients.primary,
              borderRadius: BorderRadius.circular(12),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primary.withValues(alpha: 0.25),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Image.asset(AppAssets.logoTransparent, fit: BoxFit.contain),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  restaurantName.isNotEmpty ? restaurantName : 'WhizEats Pro',
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                    letterSpacing: -0.3,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  widget.selectedLocation.isEmpty
                      ? 'POS System'
                      : widget.selectedLocation,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocationFilters() {
    return Consumer<DashboardProvider>(
      builder: (context, dashboardProvider, child) {
        final locations = dashboardProvider.locations;

        return Column(
          children:
              locations
                  .map((location) => _buildLocationTile(location))
                  .toList(),
        );
      },
    );
  }

  Widget _buildLocationTile(LocationSection location) {
    final isSelected = widget.selectedLocation == location.name;

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            Navigator.pop(context);
            widget.onLocationChanged(location.name);
          },
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color:
                  isSelected
                      ? location.color.withValues(alpha: 0.16)
                      : Colors.white.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color:
                    isSelected
                        ? location.color.withValues(alpha: 0.4)
                        : Colors.white.withValues(alpha: 0.6),
                width: 1,
              ),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color:
                        isSelected
                            ? location.color
                            : location.color.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    location.icon,
                    color: isSelected ? Colors.white : location.color,
                    size: 16,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        location.name,
                        style: TextStyle(
                          color:
                              isSelected ? location.color : AppColors.textPrimary,
                          fontWeight:
                              isSelected ? FontWeight.w700 : FontWeight.w500,
                          fontSize: 13.5,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (location.address != null &&
                          location.address!.trim().isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          location.address!.trim(),
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.textSecondary.withValues(alpha: 0.8),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
                if (isSelected)
                  Icon(
                    Icons.check_circle_rounded,
                    color: location.color,
                    size: 16,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOrdersManagementTile() {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          Navigator.pop(context);
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => const OrdersManagementView(),
            ),
          );
        },
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.6),
              width: 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.receipt_long_rounded,
                  color: AppColors.primary,
                  size: 16,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Orders Management',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                      ),
                    ),
                    Text(
                      'View & track all orders',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.arrow_forward_ios_rounded,
                size: 13,
                color: AppColors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Tile for navigating to the Ready to Collect screen.
  /// Maintained with clean neutral styling without green highlighting or badge quantity,
  /// as active notifications are displayed directly via the main AppBar indicator.
  Widget _buildReadyToCollectTile() {
    return _buildCleanNavTile(
      title: 'Ready to Collect',
      subtitle: 'Collect prepared orders from kitchen',
      icon: Icons.room_service_rounded,
      onTap: () {
        Navigator.pop(context);
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const ReadyToCollectOrdersView(),
          ),
        );
      },
    );
  }

  Widget _buildDayEndTile(BuildContext context) {
    final isClosed = DayEndProvider.maybeOf(context, listen: true)?.isDayClosed ?? false;
    return _buildCleanNavTile(
      title: 'Day-End',
      subtitle:
          isClosed
              ? 'Day closed · View summary'
              : 'Review totals & close business day',
      icon: Icons.event_available_rounded,
      onTap: () {
        Navigator.pop(context);
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const DayEndView()),
        );
      },
    );
  }

  Widget _buildCleanAccountList() {
    return Column(
      children: [
        _buildCleanNavTile(
          title: AppStrings.dashboard.profileTitle,
          subtitle: AppStrings.dashboard.profileSubtitle,
          icon: Icons.person_outline_rounded,
          onTap: () {
            Navigator.pop(context);
            Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const ProfileView()),
            );
          },
        ),
        const SizedBox(height: 6),
        if (AuthProvider.maybeOf(context, listen: true) case final authProvider?
            when authProvider.eligibleRoles.isNotEmpty) ...[
          _buildCleanNavTile(
            title: AppStrings.auth.switchRole,
            subtitle: authProvider.switchRoleMenuSubtitle,
            icon: Icons.badge_outlined,
            onTap: () {
              Navigator.pop(context);
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SwitchRoleScreen()),
              );
            },
          ),
          const SizedBox(height: 6),
        ],
        _buildCleanNavTile(
          title: AppStrings.auth.switchRestaurant,
          subtitle: AppStrings.auth.switchRestaurantSubtitle,
          icon: Icons.swap_horiz_rounded,
          onTap: () {
            Navigator.pop(context);
            SwitchRestaurantDialog.show(context);
          },
        ),
        // Settings and Performance commented out per request
        /*
        const SizedBox(height: 6),
        _buildCleanNavTile(
          title: AppStrings.dashboard.settings,
          subtitle: AppStrings.dashboard.settingsSubtitle,
          icon: Icons.settings_outlined,
          onTap: () {
            Navigator.pop(context);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(AppStrings.dashboard.settingsComingSoon)),
            );
          },
        ),
        const SizedBox(height: 6),
        _buildCleanNavTile(
          title: AppStrings.dashboard.performance,
          subtitle: AppStrings.dashboard.performanceSubtitle,
          icon: Icons.analytics_outlined,
          onTap: () {
            Navigator.pop(context);
            context.read<NavigationProvider>().navigateToReports();
          },
        ),
        */
      ],
    );
  }

  Widget _buildCleanNavTile({
    required String title,
    required String subtitle,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.6),
              width: 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: AppColors.primary, size: 16),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.arrow_forward_ios_rounded,
                size: 13,
                color: AppColors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLogoutButton() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.2),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.5), width: 1),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: _confirmLogout,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: Colors.red.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: Colors.red.withValues(alpha: 0.25),
                width: 1,
              ),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.logout_rounded,
                    color: Colors.redAccent,
                    size: 16,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Sign Out',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.redAccent,
                        ),
                      ),
                      Text(
                        'Log out of your account',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 13,
                  color: Colors.redAccent,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _confirmLogout() {
    SignOutConfirmationDialog.show(
      context,
      message: AppStrings.signOutProConfirm,
      onConfirm: _performLogout,
    );
  }

  Future<void> _performLogout() async {
    try {
      showDialog(
        context: context,
        barrierDismissible: false,
        barrierColor: Colors.transparent,
        builder:
            (context) =>
                const HourglassLoadingOverlay(message: AppStrings.signingOut),
      );

      final authProvider = context.read<AuthProvider>();
      DayEndProvider.maybeOf(context)?.reset();
      await authProvider.logout();

      await Future.delayed(const Duration(milliseconds: 500));

      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        Navigator.of(
          context,
          rootNavigator: true,
        ).pushNamedAndRemoveUntil('/', (Route<dynamic> route) => false);
      }
    } catch (e) {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        AppSnackBar.showError(
          context,
          'Sign out failed: ${e.toString()}',
          duration: const Duration(seconds: 3),
        );
      }
    }
  }
}
