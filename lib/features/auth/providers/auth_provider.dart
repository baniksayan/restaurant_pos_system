import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:restaurant_pos_system/core/constants/app_strings.dart';
import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/core/navigation/app_navigator.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/data/models/auth_api_res_model.dart';
import 'package:restaurant_pos_system/data/remote/api_service.dart';
import 'package:restaurant_pos_system/features/billing/providers/billing_provider.dart';
import 'package:restaurant_pos_system/features/billing/providers/tax_provider.dart';
import 'package:restaurant_pos_system/features/chef/providers/chef_provider.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/dashboard_provider.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/navigation_provider.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/table_provider.dart';
import 'package:restaurant_pos_system/features/menu/providers/menu_provider.dart';
import 'package:restaurant_pos_system/features/order_taking/providers/animated_cart_provider.dart';
import 'package:restaurant_pos_system/features/order_taking/providers/order_provider.dart';
import 'package:restaurant_pos_system/features/orders/providers/orders_management_provider.dart';
import 'package:restaurant_pos_system/features/profile/providers/profile_provider.dart';

enum AppRole { chef, posOperator, waiter }

extension AppRoleExt on AppRole {
  String get storageKey {
    switch (this) {
      case AppRole.chef:
        return 'chef';
      case AppRole.posOperator:
        return 'posoperator';
      case AppRole.waiter:
        return 'waiter';
    }
  }

  String get displayName {
    switch (this) {
      case AppRole.chef:
        return 'Chef';
      case AppRole.posOperator:
        return 'POS Operator';
      case AppRole.waiter:
        return 'Waiter';
    }
  }

  String get subtitle {
    switch (this) {
      case AppRole.chef:
        return 'Kitchen Display System (KDS)';
      case AppRole.posOperator:
        return 'Tables, Orders, Billing & Day-End';
      case AppRole.waiter:
        return 'Tables, Order Taking & Service';
    }
  }

  bool get isChefInterface => this == AppRole.chef;

  IconData get icon {
    switch (this) {
      case AppRole.chef:
        return Icons.soup_kitchen_rounded;
      case AppRole.posOperator:
        return Icons.point_of_sale_rounded;
      case AppRole.waiter:
        return Icons.room_service_rounded;
    }
  }

  /// Case-insensitive, whitespace-tolerant hybrid matcher aligned with both
  /// the POS role list (`Chef`, `POSOperator`, `Operator`, `Waiter`) and PDF
  /// Section 2 substring rules (role names containing `"chef"` or `"operator"`).
  static AppRole? fromRoleName(String? rawRoleName) {
    if (rawRoleName == null) return null;
    final normalized =
        rawRoleName.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');
    if (normalized.isEmpty) return null;

    switch (normalized) {
      case 'chef':
        return AppRole.chef;
      case 'posoperator':
      case 'operator':
        return AppRole.posOperator;
      case 'waiter':
        return AppRole.waiter;
      default:
        if (normalized.contains('chef')) {
          return AppRole.chef;
        }
        if (normalized.contains('operator')) {
          return AppRole.posOperator;
        }
        return null;
    }
  }

  static AppRole? fromStorageKey(String? key) {
    if (key == null) return null;
    switch (key.trim().toLowerCase()) {
      case 'chef':
        return AppRole.chef;
      case 'posoperator':
        return AppRole.posOperator;
      case 'waiter':
        return AppRole.waiter;
      default:
        return null;
    }
  }
}

class EligibleRoleOption {
  final AppRole role;
  final Roles serverRole;

  const EligibleRoleOption({
    required this.role,
    required this.serverRole,
  });

  String get displayLabel => role.displayName;
  String get rawRoleName => serverRole.roleName ?? role.displayName;
}

enum LoginStep {
  email,
  chooseRestaurant,
  password,
  chooseRole,
  chooseOutlet,
}

enum LoginOutcome {
  authenticated,
  chooseRole,
  chooseOutlet,
  accessDenied,
  failed,
}

class AuthProvider with ChangeNotifier, WidgetsBindingObserver {
  bool _isAuthenticated = false;
  bool _lifecycleObserverRegistered = false;
  String? _currentUser;
  String? _userRole;
  AppRole? _activeAppRole;
  String? _restaurantName;
  bool _isLoading = false;
  bool _rememberMe = true;
  String? _errorMessage;
  bool _accessDenied = false;

  LoginStep _loginStep = LoginStep.email;
  String _pendingEmail = '';
  List<RestaurantInfo> _availableRestaurants = [];
  RestaurantInfo? _selectedRestaurant;
  AuthApiResModel? _pendingLoginResponse;
  List<EligibleRoleOption> _pendingEligibleRoles = [];
  EligibleRoleOption? _pendingSelectedRole;
  List<Location> _pendingOutlets = [];
  bool _isForcingLogout = false;

  DashboardProvider? _dashboardProvider;
  MenuProvider? _menuProvider;
  TableProvider? _tableProvider;
  AnimatedCartProvider? _animatedCartProvider;
  OrderProvider? _orderProvider;
  BillingProvider? _billingProvider;
  OrdersManagementProvider? _ordersManagementProvider;
  ChefProvider? _chefProvider;
  TaxProvider? _taxProvider;
  ProfileProvider? _profileProvider;

  // ─── Getters ──────────────────────────────────────────────────────────────
  static AuthProvider? maybeOf(
    BuildContext context, {
    bool listen = false,
  }) {
    try {
      return Provider.of<AuthProvider>(context, listen: listen);
    } on ProviderNotFoundException {
      return null;
    }
  }

  bool get isAuthenticated => _isAuthenticated;
  String? get currentUser => _currentUser;
  String? get userRole => _userRole;
  AppRole? get activeAppRole => _activeAppRole;

  /// Eligible application roles (`Chef`, `POSOperator`/`Operator`, `Waiter`)
  /// parsed from the preserved `Auth/Login` response. Ineligible roles such
  /// as `Administrator` are always excluded, and backend roles are never
  /// modified when switching.
  List<EligibleRoleOption> get eligibleRoles {
    final rawRoles =
        HiveService.getAuthData()?.data?.roles ?? HiveService.getRoles();
    return _evaluateRoles(rawRoles).eligibleRoles;
  }

  /// True when the signed-in user has more than one eligible viewing role.
  bool get canSwitchRole => eligibleRoles.length > 1;

  /// Menu subtitle describing the active role and switch availability.
  String get switchRoleMenuSubtitle {
    final activeLabel = _activeAppRole?.displayName ?? _userRole;
    if (activeLabel == null || activeLabel.trim().isEmpty) {
      return AppStrings.auth.switchRoleSubtitle;
    }
    return canSwitchRole
        ? 'Active: $activeLabel • Tap to switch'
        : 'Active: $activeLabel';
  }
  String? get restaurantName =>
      _restaurantName ?? HiveService.getRestaurantName();
  bool get isLoading => _isLoading;
  bool get rememberMe => _rememberMe;
  String? get errorMessage => _errorMessage;
  bool get accessDenied => _accessDenied;

  LoginStep get loginStep => _loginStep;
  String get pendingEmail => _pendingEmail;
  List<RestaurantInfo> get availableRestaurants =>
      List.unmodifiable(_availableRestaurants);
  RestaurantInfo? get selectedRestaurant => _selectedRestaurant;
  List<EligibleRoleOption> get pendingEligibleRoles =>
      List.unmodifiable(_pendingEligibleRoles);
  EligibleRoleOption? get pendingSelectedRole => _pendingSelectedRole;
  List<Location> get pendingOutlets => List.unmodifiable(_pendingOutlets);
  bool get pendingIsChef =>
      _pendingSelectedRole?.role.isChefInterface ?? false;

  // Kept as safe compatibility stubs so legacy navigation guards do not break.
  bool get shouldNavigateDirectlyToMenu => false;
  String? get autoSelectedTableId => null;
  String? get autoSelectedTableName => null;

  /// Registers the forced-logout callback with [ApiService] and observes app
  /// lifecycle transitions so expired tokens refresh proactively on resume.
  void bindSessionCallbacks() {
    ApiService.onForcedLogout = (String reason) async {
      await handleForcedSignOut(reasonMessage: reason);
    };
    if (!_lifecycleObserverRegistered) {
      WidgetsBinding.instance.addObserver(this);
      _lifecycleObserverRegistered = true;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _isAuthenticated) {
      unawaited(_refreshTokenOnResumeIfNeeded());
    }
  }

  Future<void> _refreshTokenOnResumeIfNeeded() async {
    final token = HiveService.getAuthToken();
    final refresh = HiveService.getRefreshToken();
    if (token.isEmpty || refresh.isEmpty) return;
    if (!HiveService.isAccessTokenExpiredOrExpiringSoon()) return;

    final outcome = await ApiService.refreshTokenOnce(failedWithToken: token);
    if (outcome == RefreshOutcome.unauthorized) {
      await handleForcedSignOut(
        reasonMessage: AppStrings.auth.pleaseSignInAgain,
      );
    }
  }

  @override
  void dispose() {
    if (_lifecycleObserverRegistered) {
      WidgetsBinding.instance.removeObserver(this);
      _lifecycleObserverRegistered = false;
    }
    super.dispose();
  }

  void setRememberMe(bool value) {
    _rememberMe = value;
    notifyListeners();
  }

  void clearError() {
    if (_errorMessage == null) return;
    _errorMessage = null;
    notifyListeners();
  }

  void clearAccessDenied() {
    if (!_accessDenied) return;
    _accessDenied = false;
    notifyListeners();
  }

  void resetAutoNavigationFlags() {}

  void goBackToEmail() {
    _loginStep = LoginStep.email;
    _availableRestaurants = [];
    _selectedRestaurant = null;
    _pendingLoginResponse = null;
    _pendingEligibleRoles = [];
    _pendingSelectedRole = null;
    _pendingOutlets = [];
    _errorMessage = null;
    _accessDenied = false;
    notifyListeners();
  }

  void goBackToRestaurantPicker() {
    if (_availableRestaurants.isNotEmpty) {
      _loginStep = LoginStep.chooseRestaurant;
      _errorMessage = null;
      notifyListeners();
    } else {
      goBackToEmail();
    }
  }

  /// Stores the chosen restaurant on the provider without implicitly defaulting
  /// to the first item in the list.
  void setSelectedRestaurant(RestaurantInfo restaurant) {
    _selectedRestaurant = restaurant;
    _errorMessage = null;
    notifyListeners();
  }

  void confirmRestaurantSelection() {
    if (_selectedRestaurant == null) return;
    _loginStep = LoginStep.password;
    _errorMessage = null;
    notifyListeners();
  }

  void selectRestaurant(RestaurantInfo restaurant) {
    _selectedRestaurant = restaurant;
    _loginStep = LoginStep.password;
    _errorMessage = null;
    notifyListeners();
  }

  void setSelectedRoleDraft(EligibleRoleOption option) {
    _pendingSelectedRole = option;
    _errorMessage = null;
    notifyListeners();
  }

  /// Prepares the password screen after logging out for a restaurant switch.
  void prepareRestaurantSwitch({
    required String email,
    required RestaurantInfo restaurant,
  }) {
    _pendingEmail = email.trim();
    _availableRestaurants = [];
    _selectedRestaurant = restaurant;
    _pendingLoginResponse = null;
    _pendingEligibleRoles = [];
    _pendingSelectedRole = null;
    _pendingOutlets = [];
    _loginStep = LoginStep.password;
    _errorMessage = null;
    _accessDenied = false;
    notifyListeners();
  }

  // ─── Startup Session Restore ──────────────────────────────────────────────
  Future<bool> checkAuthState() async {
    _isLoading = true;
    notifyListeners();

    try {
      await Future.delayed(const Duration(seconds: 2));

      final prefs = await SharedPreferences.getInstance();
      final savedUser = prefs.getString('current_user');
      final savedRole = prefs.getString('user_role');
      final rememberMe = prefs.getBool('remember_me') ?? false;

      final authToken = HiveService.getAuthToken();
      final refreshToken = HiveService.getRefreshToken();
      final authData = HiveService.getAuthData();
      final locations = HiveService.getLocations();

      // Require complete new-flow session data (including refreshToken).
      if (!rememberMe ||
          authToken.isEmpty ||
          refreshToken.isEmpty ||
          authData?.data == null ||
          locations.isEmpty) {
        if (authToken.isNotEmpty || HiveService.isChefLoggedIn()) {
          await _clearStoredCredentials();
        }
        _isAuthenticated = false;
        _isLoading = false;
        notifyListeners();
        return false;
      }

      // Re-verify eligible roles from cached login data.
      final roleEval = _evaluateRoles(authData!.data!.roles);
      if (!roleEval.hasAccess) {
        await _clearStoredCredentials();
        _isAuthenticated = false;
        _isLoading = false;
        notifyListeners();
        return false;
      }

      // Restore the user's chosen viewing role context if still valid.
      final storedActiveRole = AppRoleExt.fromStorageKey(
        HiveService.getActiveRole(),
      );
      EligibleRoleOption? resolvedOption;
      if (storedActiveRole != null) {
        resolvedOption = roleEval.eligibleRoles
            .where((e) => e.role == storedActiveRole)
            .firstOrNull;
      }
      if (resolvedOption == null && !roleEval.requiresRoleSelection) {
        resolvedOption = roleEval.eligibleRoles.first;
      }
      if (resolvedOption == null) {
        // Multi-role / mixed-role user had no active role persisted -> re-auth.
        await _clearStoredCredentials();
        _isAuthenticated = false;
        _isLoading = false;
        notifyListeners();
        return false;
      }

      // Refresh proactively on startup if the access token has already expired.
      if (HiveService.isAccessTokenExpiredOrExpiringSoon(
        buffer: const Duration(seconds: 30),
      )) {
        final outcome = await ApiService.refreshTokenOnce(
          failedWithToken: authToken,
        );
        if (outcome == RefreshOutcome.unauthorized) {
          await _clearStoredCredentials();
          _isAuthenticated = false;
          _errorMessage = AppStrings.auth.pleaseSignInAgain;
          _isLoading = false;
          notifyListeners();
          return false;
        }
      }

      // Ensure an outlet is selected (defaulting to the first if missing).
      final currentOutletId = HiveService.getOutletId();
      final hasMatchingOutlet =
          currentOutletId != null &&
          locations.any((l) => l.locationId == currentOutletId);
      if (!hasMatchingOutlet) {
        final first = locations.first;
        if (first.locationId != null && first.locationId! > 0) {
          HiveService.setOutletId(first.locationId!);
          await HiveService.setSelectedLocationId(first.locationId!);
        }
        if ((first.locationName ?? '').isNotEmpty) {
          await HiveService.setSelectedLocationName(first.locationName!);
        }
      }

      await HiveService.setChefSession(resolvedOption.role.isChefInterface);
      await HiveService.saveActiveRole(resolvedOption.role.storageKey);

      _isAuthenticated = true;
      _activeAppRole = resolvedOption.role;
      _currentUser =
          savedUser ??
          HiveService.getLoggedInEmail() ??
          authData.data?.userDetails?.email;
      _userRole = savedRole ?? resolvedOption.rawRoleName;
      _restaurantName = HiveService.getRestaurantName();
      _rememberMe = true;
      _isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error checking auth state: $e');
      }
      _errorMessage = AppStrings.auth.authCheckError;
      _isAuthenticated = false;
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  // ─── Step 1: Lookup Restaurants ───────────────────────────────────────────
  Future<bool> lookupRestaurants(String email) async {
    final trimmed = email.trim();
    _isLoading = true;
    _errorMessage = null;
    _accessDenied = false;
    notifyListeners();

    try {
      final res = await ApiService.lookupRestaurants(email: trimmed);
      if (!res.isSuccess || res.data?.data == null) {
        _errorMessage = res.message;
        _isLoading = false;
        notifyListeners();
        return false;
      }

      _pendingEmail = trimmed;
      final lookup = res.data!.data!;
      final hasMultipleRestaurants =
          (lookup.chooseRestaurant || lookup.restaurants.length > 1) &&
          lookup.restaurants.isNotEmpty;

      if (hasMultipleRestaurants) {
        _availableRestaurants = lookup.restaurants;
        // Never pre-select the first restaurant; require explicit selection.
        _selectedRestaurant = null;
        _loginStep = LoginStep.chooseRestaurant;
      } else {
        _availableRestaurants = [];
        _selectedRestaurant =
            lookup.restaurants.length == 1 ? lookup.restaurants.first : null;
        _loginStep = LoginStep.password;
      }

      _isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AuthProvider] lookupRestaurants error: $e');
      }
      _errorMessage = AppStrings.auth.somethingWentWrong;
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  // ─── Step 2: Login with Password (+ selected siteId) ──────────────────────
  Future<LoginOutcome> submitPassword(
    BuildContext context,
    String password,
  ) async {
    _isLoading = true;
    _errorMessage = null;
    _accessDenied = false;
    notifyListeners();

    try {
      final selectedSiteId = _selectedRestaurant?.siteId;
      final res = await ApiService.login(
        email: _pendingEmail,
        password: password,
        siteId: selectedSiteId,
      );

      if (!res.isSuccess || res.data?.data == null) {
        _errorMessage = res.message;
        _isLoading = false;
        notifyListeners();
        return LoginOutcome.failed;
      }

      final model = res.data!;
      final data = model.data!;

      // 1. Role check (Chef, POSOperator, Operator, Waiter; + contains chef/operator).
      final roleEval = _evaluateRoles(data.roles);
      if (!roleEval.hasAccess) {
        _isAuthenticated = false;
        _accessDenied = true;
        _errorMessage = null;
        _isLoading = false;
        notifyListeners();
        return LoginOutcome.accessDenied;
      }

      // 2. Location check (empty location means user has no outlet).
      final locations = data.location ?? [];
      if (locations.isEmpty) {
        _isAuthenticated = false;
        _errorMessage = AppStrings.auth.noOutletAssigned;
        _isLoading = false;
        notifyListeners();
        return LoginOutcome.failed;
      }

      // 3. Multiple eligible roles or mixed eligible+ineligible roles -> show
      //    Role Selection screen showing ONLY eligible roles.
      if (roleEval.requiresRoleSelection) {
        _pendingLoginResponse = model;
        _pendingEligibleRoles = roleEval.eligibleRoles;
        _pendingSelectedRole = null;
        _pendingOutlets = locations;
        _loginStep = LoginStep.chooseRole;
        _isLoading = false;
        notifyListeners();
        return LoginOutcome.chooseRole;
      }

      final singleRole = roleEval.eligibleRoles.first;

      // 4. Outlet picker when user has more than one outlet.
      if (locations.length > 1) {
        _pendingLoginResponse = model;
        _pendingEligibleRoles = roleEval.eligibleRoles;
        _pendingSelectedRole = singleRole;
        _pendingOutlets = locations;
        _loginStep = LoginStep.chooseOutlet;
        _isLoading = false;
        notifyListeners();
        return LoginOutcome.chooseOutlet;
      }

      // 5. Single eligible role + single outlet: store and enter immediately.
      await _completeAuthenticatedSession(
        context: context.mounted ? context : null,
        model: model,
        chosenRole: singleRole,
        chosenOutlet: locations.first,
      );

      _isLoading = false;
      notifyListeners();
      return LoginOutcome.authenticated;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AuthProvider] submitPassword error: $e');
      }
      _errorMessage = AppStrings.auth.couldNotSignIn;
      _isLoading = false;
      notifyListeners();
      return LoginOutcome.failed;
    }
  }

  // ─── Step 2b: Complete Role Selection (Active Viewing Context) ────────────
  Future<LoginOutcome> completeRoleSelection(
    BuildContext context,
    EligibleRoleOption chosenRole,
  ) async {
    final model = _pendingLoginResponse;
    if (model == null) return LoginOutcome.failed;

    _pendingSelectedRole = chosenRole;
    _errorMessage = null;

    if (_pendingOutlets.length > 1) {
      _loginStep = LoginStep.chooseOutlet;
      notifyListeners();
      return LoginOutcome.chooseOutlet;
    }

    if (_pendingOutlets.isEmpty) {
      _errorMessage = AppStrings.auth.noOutletAssigned;
      notifyListeners();
      return LoginOutcome.failed;
    }

    _isLoading = true;
    notifyListeners();

    try {
      await _completeAuthenticatedSession(
        context: context.mounted ? context : null,
        model: model,
        chosenRole: chosenRole,
        chosenOutlet: _pendingOutlets.first,
      );
      _isLoading = false;
      notifyListeners();
      return LoginOutcome.authenticated;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AuthProvider] completeRoleSelection error: $e');
      }
      _errorMessage = AppStrings.auth.couldNotSignIn;
      _isLoading = false;
      notifyListeners();
      return LoginOutcome.failed;
    }
  }

  // ─── Step 3: Complete Outlet Picker ───────────────────────────────────────
  Future<bool> completeOutletSelection(
    BuildContext context,
    Location outlet,
  ) async {
    final model = _pendingLoginResponse;
    final chosenRole = _pendingSelectedRole;
    if (model == null || chosenRole == null) return false;

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _completeAuthenticatedSession(
        context: context.mounted ? context : null,
        model: model,
        chosenRole: chosenRole,
        chosenOutlet: outlet,
      );
      _isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AuthProvider] completeOutletSelection error: $e');
      }
      _errorMessage = AppStrings.auth.couldNotSignIn;
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Switches the signed-in user's active client viewing role cleanly without
  /// re-authenticating or mutating server-side role assignments.
  Future<bool> switchActiveRole(
    BuildContext context,
    EligibleRoleOption chosenRole,
  ) async {
    final allowed = eligibleRoles;
    EligibleRoleOption? matched;
    for (final option in allowed) {
      if (option.role == chosenRole.role) {
        matched = option;
        break;
      }
    }
    if (matched == null) {
      _errorMessage = AppStrings.auth.accessDeniedSubtitle;
      notifyListeners();
      return false;
    }

    if (_activeAppRole == matched.role && _isAuthenticated) {
      return true;
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final isChef = matched.role.isChefInterface;
      await HiveService.setChefSession(isChef);
      await HiveService.saveActiveRole(matched.role.storageKey);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('user_role', matched.rawRoleName);

      _activeAppRole = matched.role;
      _userRole = matched.rawRoleName;

      if (context.mounted) {
        _captureProviders(context);
        final locations = HiveService.getAuthData()?.data?.location ?? [];
        if (isChef) {
          _tableProvider?.stopPolling();
          await _chefProvider?.updateLocationsFromApi(locations);
          try {
            _dashboardProvider?.updateLocationsFromApi(locations);
          } catch (_) {}
          _chefProvider?.loadFromHive(autoFetch: true);
        } else {
          _chefProvider?.stopPolling();
          _dashboardProvider?.updateLocationsFromApi(locations);
          try {
            Provider.of<NavigationProvider>(
              context,
              listen: false,
            ).navigateToTables();
          } catch (_) {}
          await _initializeDataProviders(context);
        }
      }

      return true;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AuthProvider] switchActiveRole error: $e');
      }
      _errorMessage = AppStrings.auth.couldNotSignIn;
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _completeAuthenticatedSession({
    required BuildContext? context,
    required AuthApiResModel model,
    required EligibleRoleOption chosenRole,
    required Location chosenOutlet,
  }) async {
    final data = model.data!;
    final locations = data.location ?? [];
    final userId = data.userDetails?.userId ?? '';
    final isChef = chosenRole.role.isChefInterface;

    // Preserves the full original server response (including original roles[])
    // without modifying server-side role assignments or permissions.
    await HiveService.saveAuthData(model);
    if ((data.siteId ?? '').isEmpty &&
        (_selectedRestaurant?.siteId ?? '').isNotEmpty) {
      await HiveService.saveSiteId(_selectedRestaurant!.siteId);
    }
    await HiveService.saveLoggedInEmail(
      data.userDetails?.email?.isNotEmpty == true
          ? data.userDetails!.email!
          : _pendingEmail,
    );
    HiveService.setUserId(userId);
    HiveService.setWaiterId(userId);

    if (chosenOutlet.locationId != null && chosenOutlet.locationId! > 0) {
      HiveService.setOutletId(chosenOutlet.locationId!);
      await HiveService.setSelectedLocationId(chosenOutlet.locationId!);
    }
    if ((chosenOutlet.locationName ?? '').isNotEmpty) {
      await HiveService.setSelectedLocationName(chosenOutlet.locationName!);
    }

    await HiveService.setChefSession(isChef);
    await HiveService.saveActiveRole(chosenRole.role.storageKey);

    final prefs = await SharedPreferences.getInstance();
    final userIdentifier =
        data.userDetails?.email?.isNotEmpty == true
            ? data.userDetails!.email!
            : _pendingEmail;
    await prefs.setString('current_user', userIdentifier);
    await prefs.setString('user_role', chosenRole.rawRoleName);
    await prefs.setBool('remember_me', true);

    _isAuthenticated = true;
    _activeAppRole = chosenRole.role;
    _currentUser = userIdentifier;
    _userRole = chosenRole.rawRoleName;
    _restaurantName = data.restaurantName ?? _selectedRestaurant?.name;
    _rememberMe = true;

    // Clear temporary login wizard state
    _pendingLoginResponse = null;
    _pendingEligibleRoles = [];
    _pendingSelectedRole = null;
    _pendingOutlets = [];
    _availableRestaurants = [];
    _selectedRestaurant = null;
    _pendingEmail = '';
    _loginStep = LoginStep.email;

    if (context != null && context.mounted) {
      _captureProviders(context);
      if (isChef) {
        await _chefProvider?.updateLocationsFromApi(locations);
        try {
          _dashboardProvider?.updateLocationsFromApi(locations);
        } catch (_) {}
      } else {
        _dashboardProvider?.updateLocationsFromApi(locations);
        await _initializeDataProviders(context);
      }
    }
  }

  _RoleEvaluation _evaluateRoles(List<Roles>? rawRoles) {
    final List<EligibleRoleOption> eligible = [];
    final Set<AppRole> seen = {};
    bool hasIneligibleRole = false;

    if (rawRoles != null) {
      for (final r in rawRoles) {
        final rawName = r.roleName;
        if (rawName == null || rawName.trim().isEmpty) continue;

        final parsed = AppRoleExt.fromRoleName(rawName);
        if (parsed != null) {
          if (seen.add(parsed)) {
            eligible.add(EligibleRoleOption(role: parsed, serverRole: r));
          }
        } else {
          hasIneligibleRole = true;
        }
      }
    }

    return _RoleEvaluation(
      eligibleRoles: eligible,
      hasIneligibleRole: hasIneligibleRole,
    );
  }

  void _captureProviders(BuildContext context) {
    try {
      _dashboardProvider = Provider.of<DashboardProvider>(
        context,
        listen: false,
      );
      _menuProvider = Provider.of<MenuProvider>(context, listen: false);
      _tableProvider = Provider.of<TableProvider>(context, listen: false);
      _animatedCartProvider = Provider.of<AnimatedCartProvider>(
        context,
        listen: false,
      );
      _orderProvider = Provider.of<OrderProvider>(context, listen: false);
      _billingProvider = Provider.of<BillingProvider>(context, listen: false);
      _ordersManagementProvider = Provider.of<OrdersManagementProvider>(
        context,
        listen: false,
      );
      _chefProvider = Provider.of<ChefProvider>(context, listen: false);
      _taxProvider = Provider.of<TaxProvider>(context, listen: false);
      _profileProvider = Provider.of<ProfileProvider>(context, listen: false);
    } catch (_) {}
  }

  Future<void> _initializeDataProviders(BuildContext context) async {
    try {
      _captureProviders(context);
      if (!context.mounted) return;
      final outletId = HiveService.getOutletId() ?? 0;

      await _tableProvider?.fetchTables().catchError((error) {
        debugPrint('Failed to load tables: $error');
      });

      _tableProvider?.loadOrderChannelTypes().catchError((error) {
        debugPrint('Failed to load order channel types: $error');
      });

      await _taxProvider?.initializeTaxData().catchError((error) {
        debugPrint('Failed to load tax data: $error');
      });

      if (_taxProvider != null && !_taxProvider!.hasTaxData) {
        await Future.delayed(const Duration(seconds: 1));
        await _taxProvider!.refreshTaxData().catchError((error) {
          debugPrint('Second attempt to load tax data failed: $error');
        });
      }

      try {
        final companyInfoResponse = await ApiService.getCompanyInfo();
        final companyInfo = companyInfoResponse?.data;
        if (companyInfoResponse?.isSuccess == true && companyInfo != null) {
          HiveService.saveCompanyInfo(companyInfo.toJson());
          CurrencyConstants.setSymbol(companyInfo.currencySymbol);
        }
      } catch (e) {
        debugPrint('Failed to load company info: $e');
      }

      if (outletId > 0) {
        _menuProvider?.loadMenuData(outletId: outletId).catchError((e) {
          debugPrint('Failed to load menu data: $e');
        });
      }

      _billingProvider?.loadPaymentModes().catchError((e) {
        debugPrint('Failed to preload payment modes: $e');
      });
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error loading post-login data: $e');
      }
    }
  }

  // ─── My Restaurants ───────────────────────────────────────────────────────
  Future<ApiCallResult<MyRestaurantsResponse>> fetchMyRestaurants() {
    return ApiService.myRestaurants();
  }

  // ─── Logout & Forced Session Termination ──────────────────────────────────
  Future<void> logout() async {
    try {
      _isLoading = true;
      notifyListeners();

      final refreshToken = HiveService.getRefreshToken();
      await ApiService.logout(refreshToken: refreshToken);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error calling Auth/Logout (continuing local clear): $e');
      }
    } finally {
      ApiService.clearTokenRefreshCache();
      await _clearStoredCredentials();
      _clearProviderState();
      _resetLocalAuthState();
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> handleForcedSignOut({required String reasonMessage}) async {
    if (_isForcingLogout) return;
    _isForcingLogout = true;
    try {
      ApiService.clearTokenRefreshCache();
      await _clearStoredCredentials();
      _clearProviderState();
      _resetLocalAuthState();
      _errorMessage = reasonMessage;
      notifyListeners();

      final navState = AppNavigator.rootNavigatorKey.currentState;
      if (navState != null) {
        navState.pushNamedAndRemoveUntil('/login', (_) => false);
      }
    } finally {
      _isForcingLogout = false;
    }
  }

  Future<void> forceLogout() async {
    await handleForcedSignOut(reasonMessage: AppStrings.auth.pleaseSignInAgain);
  }

  void _resetLocalAuthState() {
    _isAuthenticated = false;
    _currentUser = null;
    _userRole = null;
    _activeAppRole = null;
    _restaurantName = null;
    _rememberMe = true;
    _errorMessage = null;
    _accessDenied = false;
    _loginStep = LoginStep.email;
    _pendingEmail = '';
    _availableRestaurants = [];
    _selectedRestaurant = null;
    _pendingLoginResponse = null;
    _pendingEligibleRoles = [];
    _pendingSelectedRole = null;
    _pendingOutlets = [];
  }

  Future<void> _clearStoredCredentials() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('current_user');
      await prefs.remove('user_role');
      await prefs.setBool('remember_me', false);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error clearing SharedPreferences: $e');
      }
    }

    try {
      await HiveService.clearAllUserData();
    } catch (hiveError) {
      if (kDebugMode) {
        debugPrint('Error clearing Hive data: $hiveError');
      }
    }
  }

  void _clearProviderState() {
    _menuProvider?.clearMenuData();
    _tableProvider?.reset();
    _dashboardProvider?.reset();
    _animatedCartProvider?.reset();
    _orderProvider?.reset();
    _billingProvider?.reset();
    _ordersManagementProvider?.reset();
    _taxProvider?.reset();
    _chefProvider?.reset();
    _profileProvider?.reset();
  }

  bool get isLoggingOut => _isLoading && !_isAuthenticated;

  void updateUserProfile(String name, String role) {
    _currentUser = name;
    _userRole = role;
    notifyListeners();
  }
}

class _RoleEvaluation {
  final List<EligibleRoleOption> eligibleRoles;
  final bool hasIneligibleRole;

  const _RoleEvaluation({
    required this.eligibleRoles,
    required this.hasIneligibleRole,
  });

  bool get hasAccess => eligibleRoles.isNotEmpty;

  /// Shows the role selection screen when the user has multiple eligible roles
  /// (Scenario E) OR mixed eligible and ineligible roles (Scenario F), so only
  /// eligible roles are ever displayed as selectable options.
  bool get requiresRoleSelection =>
      eligibleRoles.length > 1 ||
      (hasIneligibleRole && eligibleRoles.isNotEmpty);
}
