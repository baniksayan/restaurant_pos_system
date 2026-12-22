import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:restaurant_pos_system/core/constants/app_strings.dart';
import 'package:restaurant_pos_system/core/constants/storage_keys.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/data/models/auth_api_res_model.dart';
import 'package:restaurant_pos_system/data/remote/api_service.dart';
import 'package:restaurant_pos_system/features/auth/providers/auth_provider.dart';
import 'package:restaurant_pos_system/features/auth/widgets/login_form.dart';
import 'package:restaurant_pos_system/shared/widgets/dialogs/access_denied_dialog.dart';

Map<String, dynamic> _buildLoginPayload({
  String posToken = 'access-1',
  String refreshToken = 'refresh-1',
  String? tokenExpiresAt,
  String roleName = 'POS Operator',
  List<Map<String, dynamic>>? locations,
  String restaurantName = 'Spice Garden',
  String siteId = '7b1c9a52-1d2e-4f5a-9c33-0a1b2c3d4e5f',
}) {
  final expires =
      tokenExpiresAt ??
      DateTime.now().toUtc().add(const Duration(hours: 24)).toIso8601String();
  return {
    'data': {
      'userDetails': {
        'userId': '11111111-1111-1111-1111-111111111111',
        'companyId': 101,
        'email': 'asha@example.com',
        'userName': 'asha',
        'firstName': 'Asha',
        'lastName': 'Rao',
        'isActive': true,
        'isKotNeeded': true,
      },
      'roles': [
        {
          'roleMappingId': '22222222-2222-2222-2222-222222222222',
          'roleId': '33333333-3333-3333-3333-333333333333',
          'roleName': roleName,
        },
      ],
      'permissionModuleList': [],
      'permissionMenuList': [],
      'bindParentMenu': [],
      'bindMenu': [],
      'location':
          locations ??
          [
            {
              'locationId': 12,
              'locationName': 'Main Outlet',
              'locationType': 'Outlet',
              'locAddress': 'MG Road',
            },
          ],
      'posToken': posToken,
      'refreshToken': refreshToken,
      'tokenExpiresAt': expires,
      'siteId': siteId,
      'restaurantName': restaurantName,
    },
    'message': 'Data Fetched successful',
    'isSuccess': true,
    'statusCode': 200,
  };
}

/// Pumps widget frames while letting real async I/O (such as Hive disk writes)
/// complete inside [WidgetTester.runAsync].
Future<void> _drainAsyncAndPump(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pumpAndSettle();
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('auth_flow_test_');
    Hive.init(tempDir.path);
    await Hive.openBox(StorageKeys.posBox);
    await Hive.openBox(StorageKeys.authBox);
    await Hive.openBox(StorageKeys.secureAuthBox);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await HiveService.clearAllData();
    ApiService.resetAuthStateForTesting();
    ApiService.setConnectivityCheckerForTesting(() async => true);
  });

  tearDown(() {
    ApiService.resetAuthStateForTesting();
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('ApiService Auth & RefreshToken', () {
    test('LookupRestaurants sends no Bearer token and parses restaurants', () async {
      String? authHeader;
      Map<String, dynamic>? sentBody;

      ApiService.setHttpClientForTesting(
        MockClient((req) async {
          authHeader = req.headers['Authorization'];
          sentBody = jsonDecode(req.body) as Map<String, dynamic>;
          expect(req.url.path.endsWith('Auth/LookupRestaurants'), isTrue);
          return http.Response(
            jsonEncode({
              'data': {
                'chooseRestaurant': true,
                'restaurants': [
                  {
                    'siteId': '7b1c9a52-1d2e-4f5a-9c33-0a1b2c3d4e5f',
                    'name': 'Spice Garden',
                  },
                  {
                    'siteId': '2f4e6a80-3b5c-4d7e-8f90-a1b2c3d4e5f6',
                    'name': 'Spice Garden Express',
                  },
                ],
              },
              'message': 'Data Fetched successful',
              'isSuccess': true,
              'statusCode': 200,
            }),
            200,
          );
        }),
      );

      final res = await ApiService.lookupRestaurants(email: 'asha@example.com');
      expect(authHeader, isNull);
      expect(sentBody, {'email': 'asha@example.com'});
      expect(res.isSuccess, isTrue);
      expect(res.data!.data!.chooseRestaurant, isTrue);
      expect(res.data!.data!.restaurants.length, 2);
      expect(res.data!.data!.restaurants.first.name, 'Spice Garden');
    });

    test('Login surfaces 403 Restaurant is inactive without forced logout', () async {
      bool forcedLogoutCalled = false;
      ApiService.onForcedLogout = (_) async {
        forcedLogoutCalled = true;
      };

      ApiService.setHttpClientForTesting(
        MockClient((req) async {
          expect(req.headers['Authorization'], isNull);
          return http.Response('Restaurant is inactive.', 403);
        }),
      );

      final res = await ApiService.login(
        email: 'asha@example.com',
        password: 'secret',
        siteId: null,
      );
      expect(res.isSuccess, isFalse);
      expect(res.statusCode, 403);
      expect(res.message, 'Restaurant is inactive.');
      expect(forcedLogoutCalled, isFalse);
    });

    test(
      'Concurrent 401 responses trigger Auth/RefreshToken once and retry all calls',
      () async {
        await HiveService.saveTokenPair(
          posToken: 'expired-token',
          refreshToken: 'refresh-1',
          tokenExpiresAt:
              DateTime.now()
                  .toUtc()
                  .add(const Duration(hours: 1))
                  .toIso8601String(),
        );

        int refreshCalls = 0;

        ApiService.setHttpClientForTesting(
          MockClient((req) async {
            final path = req.url.path;
            final auth = req.headers['Authorization'];

            if (path.endsWith('Auth/RefreshToken')) {
              refreshCalls++;
              expect(auth, 'Bearer expired-token');
              final body = jsonDecode(req.body) as Map<String, dynamic>;
              expect(body['refreshToken'], 'refresh-1');
              await Future<void>.delayed(const Duration(milliseconds: 20));
              return http.Response(
                jsonEncode({
                  'data': {
                    'posToken': 'fresh-token',
                    'refreshToken': 'refresh-2',
                    'tokenExpiresAt':
                        DateTime.now()
                            .toUtc()
                            .add(const Duration(hours: 24))
                            .toIso8601String(),
                  },
                  'message': 'Data Fetched successful',
                  'isSuccess': true,
                  'statusCode': 200,
                }),
                200,
              );
            }

            if (auth == 'Bearer expired-token') {
              return http.Response(
                jsonEncode({
                  'data': null,
                  'message': 'Please sign in again.',
                  'isSuccess': false,
                  'statusCode': 401,
                }),
                401,
              );
            }

            expect(auth, 'Bearer fresh-token');
            return http.Response(
              jsonEncode({
                'data': [
                  {'siteId': 'site-1', 'name': 'Spice Garden'},
                ],
                'message': 'Data Fetched successful',
                'isSuccess': true,
                'statusCode': 200,
              }),
              200,
            );
          }),
        );

        final results = await Future.wait([
          ApiService.myRestaurants(),
          ApiService.myRestaurants(),
          ApiService.myRestaurants(),
        ]);

        expect(refreshCalls, 1);
        expect(HiveService.getAuthToken(), 'fresh-token');
        expect(HiveService.getRefreshToken(), 'refresh-2');
        for (final r in results) {
          expect(r.isSuccess, isTrue);
          expect(r.data!.data.first.name, 'Spice Garden');
        }
      },
    );

    test(
      '401 during Auth/RefreshToken triggers forced sign-out with Please sign in again.',
      () async {
        await HiveService.saveTokenPair(
          posToken: 'expired-token',
          refreshToken: 'bad-refresh',
          tokenExpiresAt:
              DateTime.now()
                  .toUtc()
                  .add(const Duration(hours: 1))
                  .toIso8601String(),
        );

        String? forcedReason;
        ApiService.onForcedLogout = (reason) async {
          forcedReason = reason;
        };

        ApiService.setHttpClientForTesting(
          MockClient((req) async {
            return http.Response(
              jsonEncode({
                'data': null,
                'message': 'Please sign in again.',
                'isSuccess': false,
                'statusCode': 401,
              }),
              401,
            );
          }),
        );

        final res = await ApiService.myRestaurants();
        expect(res.isSuccess, isFalse);
        expect(forcedReason, AppStrings.auth.pleaseSignInAgain);
      },
    );

    test(
      '403 on authenticated endpoint triggers forced sign-out with Restaurant is inactive.',
      () async {
        await HiveService.saveTokenPair(
          posToken: 'valid-token',
          refreshToken: 'refresh-1',
          tokenExpiresAt:
              DateTime.now()
                  .toUtc()
                  .add(const Duration(hours: 24))
                  .toIso8601String(),
        );

        String? forcedReason;
        ApiService.onForcedLogout = (reason) async {
          forcedReason = reason;
        };

        ApiService.setHttpClientForTesting(
          MockClient((req) async {
            return http.Response('Restaurant is inactive.', 403);
          }),
        );

        final res = await ApiService.myRestaurants();
        expect(res.isSuccess, isFalse);
        expect(res.statusCode, 403);
        expect(forcedReason, 'Restaurant is inactive.');
      },
    );

    test(
      'HiveService parses UTC tokenExpiresAt without trailing Z accurately',
      () async {
        final pastUtcNoZ =
            DateTime.now()
                .toUtc()
                .subtract(const Duration(minutes: 5))
                .toIso8601String()
                .replaceAll('Z', '');
        await HiveService.saveTokenExpiresAt(pastUtcNoZ);
        expect(HiveService.isAccessTokenExpiredOrExpiringSoon(), isTrue);

        final futureUtcNoZ =
            DateTime.now()
                .toUtc()
                .add(const Duration(hours: 2))
                .toIso8601String()
                .replaceAll('Z', '');
        await HiveService.saveTokenExpiresAt(futureUtcNoZ);
        expect(HiveService.isAccessTokenExpiredOrExpiringSoon(), isFalse);
      },
    );

    test(
      'checkAuthState restores valid session and clears session when refresh returns 401',
      () async {
        final model = AuthApiResModel.fromJson(
          _buildLoginPayload(
            posToken: 'old-access',
            refreshToken: 'old-refresh',
            tokenExpiresAt:
                DateTime.now()
                    .toUtc()
                    .subtract(const Duration(minutes: 5))
                    .toIso8601String(),
            roleName: 'Chef',
          ),
        );
        await HiveService.saveAuthData(model);
        HiveService.setOutletId(12);
        await HiveService.setChefSession(true);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('current_user', 'asha@example.com');
        await prefs.setString('user_role', 'Chef');
        await prefs.setBool('remember_me', true);

        // Case 1: Refresh succeeds -> session restored
        ApiService.setHttpClientForTesting(
          MockClient((req) async {
            expect(req.url.path.endsWith('Auth/RefreshToken'), isTrue);
            return http.Response(
              jsonEncode({
                'data': {
                  'posToken': 'new-access',
                  'refreshToken': 'new-refresh',
                  'tokenExpiresAt':
                      DateTime.now()
                          .toUtc()
                          .add(const Duration(hours: 24))
                          .toIso8601String(),
                },
                'isSuccess': true,
                'statusCode': 200,
              }),
              200,
            );
          }),
        );

        final provider1 = AuthProvider();
        final restored = await provider1.checkAuthState();
        expect(restored, isTrue);
        expect(HiveService.getAuthToken(), 'new-access');
        expect(HiveService.isChefLoggedIn(), isTrue);

        // Case 2: Expired token + refresh returns 401 -> clears storage
        await HiveService.saveTokenExpiresAt(
          DateTime.now()
              .toUtc()
              .subtract(const Duration(minutes: 5))
              .toIso8601String(),
        );
        ApiService.setHttpClientForTesting(
          MockClient((req) async {
            return http.Response(
              jsonEncode({
                'data': null,
                'message': 'Please sign in again.',
                'isSuccess': false,
                'statusCode': 401,
              }),
              401,
            );
          }),
        );

        final provider2 = AuthProvider();
        final restored2 = await provider2.checkAuthState();
        expect(restored2, isFalse);
        expect(HiveService.getAuthToken(), isEmpty);
        expect(HiveService.getRefreshToken(), isEmpty);
        expect(provider2.errorMessage, AppStrings.auth.pleaseSignInAgain);
      },
    );
  });

  group('AuthProvider & LoginForm Workflows', () {
    testWidgets(
      'Single restaurant skips picker, single outlet enters directly, and logout wipes offline',
      (tester) async {
        final authProvider = AuthProvider();
        bool loginSucceeded = false;

        ApiService.setHttpClientForTesting(
          MockClient((req) async {
            if (req.url.path.endsWith('Auth/LookupRestaurants')) {
              return http.Response(
                jsonEncode({
                  'data': {'chooseRestaurant': false, 'restaurants': []},
                  'message': 'Data Fetched successful',
                  'isSuccess': true,
                  'statusCode': 200,
                }),
                200,
              );
            }
            if (req.url.path.endsWith('Auth/Login')) {
              final body = jsonDecode(req.body) as Map<String, dynamic>;
              expect(body['siteId'], isNull);
              return http.Response(
                jsonEncode(_buildLoginPayload(roleName: 'POS Operator')),
                200,
              );
            }
            return http.Response(
              jsonEncode({'data': null, 'isSuccess': true, 'statusCode': 200}),
              200,
            );
          }),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ChangeNotifierProvider<AuthProvider>.value(
                  value: authProvider,
                  child: LoginForm(
                    onForgotPassword: () {},
                    onLoginSuccess: () => loginSucceeded = true,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byType(TextFormField).first,
          'asha@example.com',
        );
        await tester.tap(find.text(AppStrings.auth.continueLabel));
        await _drainAsyncAndPump(tester);

        expect(authProvider.loginStep, LoginStep.password);
        expect(find.text(AppStrings.auth.signIn), findsOneWidget);

        await tester.enterText(find.byType(TextFormField).first, 'password123');
        await tester.tap(find.text(AppStrings.auth.signIn));
        await _drainAsyncAndPump(tester);

        expect(loginSucceeded, isTrue);
        expect(authProvider.isAuthenticated, isTrue);
        expect(HiveService.getAuthToken(), 'access-1');
        expect(HiveService.getRefreshToken(), 'refresh-1');
        expect(HiveService.getOutletId(), 12);
        expect(HiveService.getRestaurantName(), 'Spice Garden');
        expect(HiveService.isChefLoggedIn(), isFalse);

        // Simulate offline logout — must still wipe all stored data
        await tester.runAsync(() async {
          ApiService.setConnectivityCheckerForTesting(() async => false);
          await authProvider.logout();
        });

        expect(authProvider.isAuthenticated, isFalse);
        expect(HiveService.getAuthToken(), isEmpty);
        expect(HiveService.getRefreshToken(), isEmpty);
        expect(HiveService.getOutletId(), isNull);
        expect(HiveService.getRestaurantName(), isNull);
      },
    );

    testWidgets(
      'Multi-restaurant and multi-outlet login navigates through pickers and stores chosen outlet',
      (tester) async {
        final authProvider = AuthProvider();
        bool loginSucceeded = false;

        ApiService.setHttpClientForTesting(
          MockClient((req) async {
            if (req.url.path.endsWith('Auth/LookupRestaurants')) {
              return http.Response(
                jsonEncode({
                  'data': {
                    'chooseRestaurant': true,
                    'restaurants': [
                      {'siteId': 'site-a', 'name': 'Spice Garden'},
                      {'siteId': 'site-b', 'name': 'Spice Garden Express'},
                    ],
                  },
                  'message': 'Data Fetched successful',
                  'isSuccess': true,
                  'statusCode': 200,
                }),
                200,
              );
            }
            if (req.url.path.endsWith('Auth/Login')) {
              final body = jsonDecode(req.body) as Map<String, dynamic>;
              expect(body['siteId'], 'site-b');
              return http.Response(
                jsonEncode(
                  _buildLoginPayload(
                    siteId: 'site-b',
                    restaurantName: 'Spice Garden Express',
                    locations: [
                      {
                        'locationId': 12,
                        'locationName': 'Main Outlet',
                        'locationType': 'Outlet',
                        'locAddress': 'MG Road',
                      },
                      {
                        'locationId': 19,
                        'locationName': 'Airport Kiosk',
                        'locationType': 'Outlet',
                        'locAddress': 'Terminal 2',
                      },
                    ],
                  ),
                ),
                200,
              );
            }
            return http.Response(
              jsonEncode({'data': null, 'isSuccess': true, 'statusCode': 200}),
              200,
            );
          }),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ChangeNotifierProvider<AuthProvider>.value(
                  value: authProvider,
                  child: LoginForm(
                    onForgotPassword: () {},
                    onLoginSuccess: () => loginSucceeded = true,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();

        // Step 1: Email
        await tester.enterText(
          find.byType(TextFormField).first,
          'asha@example.com',
        );
        await tester.tap(find.text(AppStrings.auth.continueLabel));
        await _drainAsyncAndPump(tester);

        expect(authProvider.loginStep, LoginStep.chooseRestaurant);
        expect(find.text('Spice Garden Express'), findsOneWidget);

        // Pick restaurant 2 and confirm selection
        await tester.tap(find.text('Spice Garden Express'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(AppStrings.auth.continueLabel));
        await tester.pumpAndSettle();
        expect(authProvider.loginStep, LoginStep.password);

        // Step 2: Password
        await tester.enterText(find.byType(TextFormField).first, 'secret');
        await tester.tap(find.text(AppStrings.auth.signIn));
        await _drainAsyncAndPump(tester);

        // Should stop at Outlet Picker and NOT authenticate yet
        expect(authProvider.loginStep, LoginStep.chooseOutlet);
        expect(loginSucceeded, isFalse);
        expect(authProvider.isAuthenticated, isFalse);
        expect(find.text('Airport Kiosk'), findsOneWidget);

        // Step 3: Pick Airport Kiosk
        await tester.tap(find.text('Airport Kiosk'));
        await _drainAsyncAndPump(tester);

        expect(loginSucceeded, isTrue);
        expect(authProvider.isAuthenticated, isTrue);
        expect(HiveService.getOutletId(), 19);
        expect(HiveService.getSelectedLocationName(), 'Airport Kiosk');
        expect(HiveService.getSiteId(), 'site-b');
      },
    );

    testWidgets(
      'Empty location refuses login with "You have no outlet. Ask your admin."',
      (tester) async {
        final authProvider = AuthProvider();

        ApiService.setHttpClientForTesting(
          MockClient((req) async {
            if (req.url.path.endsWith('Auth/LookupRestaurants')) {
              return http.Response(
                jsonEncode({
                  'data': {'chooseRestaurant': false, 'restaurants': []},
                  'message': 'Data Fetched successful',
                  'isSuccess': true,
                  'statusCode': 200,
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode(_buildLoginPayload(locations: [])),
              200,
            );
          }),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ChangeNotifierProvider<AuthProvider>.value(
                  value: authProvider,
                  child: LoginForm(
                    onForgotPassword: () {},
                    onLoginSuccess: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byType(TextFormField).first,
          'asha@example.com',
        );
        await tester.tap(find.text(AppStrings.auth.continueLabel));
        await _drainAsyncAndPump(tester);

        await tester.enterText(find.byType(TextFormField).first, 'secret');
        await tester.tap(find.text(AppStrings.auth.signIn));
        await _drainAsyncAndPump(tester);

        expect(authProvider.isAuthenticated, isFalse);
        expect(HiveService.getAuthToken(), isEmpty);
        expect(find.text('You have no outlet. Ask your admin.'), findsOneWidget);
      },
    );

    testWidgets(
      'Non-chef/non-operator role shows AccessDeniedDialog and stays on sign-in',
      (tester) async {
        final authProvider = AuthProvider();

        ApiService.setHttpClientForTesting(
          MockClient((req) async {
            if (req.url.path.endsWith('Auth/LookupRestaurants')) {
              return http.Response(
                jsonEncode({
                  'data': {'chooseRestaurant': false, 'restaurants': []},
                  'message': 'Data Fetched successful',
                  'isSuccess': true,
                  'statusCode': 200,
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode(_buildLoginPayload(roleName: 'Accountant')),
              200,
            );
          }),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ChangeNotifierProvider<AuthProvider>.value(
                  value: authProvider,
                  child: LoginForm(
                    onForgotPassword: () {},
                    onLoginSuccess: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byType(TextFormField).first,
          'asha@example.com',
        );
        await tester.tap(find.text(AppStrings.auth.continueLabel));
        await _drainAsyncAndPump(tester);

        await tester.enterText(find.byType(TextFormField).first, 'secret');
        await tester.tap(find.text(AppStrings.auth.signIn));
        await _drainAsyncAndPump(tester);

        expect(authProvider.isAuthenticated, isFalse);
        expect(HiveService.getAuthToken(), isEmpty);
        expect(find.byType(AccessDeniedDialog), findsOneWidget);
        expect(
          find.textContaining("You don't have access to the POS app."),
          findsOneWidget,
        );
      },
    );

    test('prepareRestaurantSwitch puts AuthProvider on password step with siteId', () {
      final authProvider = AuthProvider();
      authProvider.prepareRestaurantSwitch(
        email: 'asha@example.com',
        restaurant: const RestaurantInfo(
          siteId: 'site-other',
          name: 'Spice Garden Express',
        ),
      );

      expect(authProvider.loginStep, LoginStep.password);
      expect(authProvider.pendingEmail, 'asha@example.com');
      expect(authProvider.selectedRestaurant?.siteId, 'site-other');
      expect(authProvider.selectedRestaurant?.name, 'Spice Garden Express');
    });
  });
}
