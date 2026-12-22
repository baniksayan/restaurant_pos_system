import 'package:flutter/material.dart';

/// Holds the global root navigator key so session expiration (401 refresh failure
/// or 403 inactive restaurant) can redirect back to `/login` from any screen.
class AppNavigator {
  AppNavigator._();

  static final GlobalKey<NavigatorState> rootNavigatorKey =
      GlobalKey<NavigatorState>();
}
