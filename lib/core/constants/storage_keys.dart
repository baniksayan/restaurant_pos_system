class StorageKeys {
  StorageKeys._();

  // Hive Box Names
  static const String tablesBox = 'tables';
  static const String ordersBox = 'orders';
  static const String syncQueueBox = 'sync_queue';
  static const String posBox = 'pos';
  static const String authBox = 'auth';
  static const String secureAuthBox = 'auth_secure';

  // Storage Item Keys
  static const String token = 'token';
  static const String refreshToken = 'refresh_token';
  static const String tokenExpiresAt = 'token_expires_at';
  static const String siteId = 'site_id';
  static const String restaurantName = 'restaurant_name';
  static const String authRoles = 'auth_roles';
  static const String activeRole = 'active_role';
  static const String loggedInEmail = 'logged_in_email';
  static const String authData = 'auth_data';
  static const String userId = 'userId';
  static const String waiterId = 'waiterId';
  static const String outletId = 'outletId';
  static const String companySiteUrl = 'companySiteUrl';
  static const String isChefLoggedIn = 'is_chef_logged_in';
  static const String taxData = 'taxData';
  static const String taxDataTimestamp = 'taxDataTimestamp';
  static const String companyInfo = 'companyInfo';
  static const String hasCheckedInitialPermissions =
      'has_checked_initial_permissions';
  static const String selectedLocationName = 'selected_location_name';
  static const String selectedLocationId = 'selected_location_id';
  static const String locations = 'locations';
  static const String kdsSelectedTabIndex = 'kds_selected_tab_index';
  static const String kdsSelectedStatusFilter = 'kds_selected_status_filter';
}
