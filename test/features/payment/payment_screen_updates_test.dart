import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/core/constants/storage_keys.dart';
import 'package:restaurant_pos_system/data/models/restaurant_table.dart';
import 'package:restaurant_pos_system/features/billing/providers/billing_provider.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/navigation_provider.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/table_provider.dart';
import 'package:restaurant_pos_system/features/dashboard/widgets/multi_order_management_dialog.dart';
import 'package:restaurant_pos_system/features/order_taking/providers/animated_cart_provider.dart';
import 'package:restaurant_pos_system/features/payment/models/tender_line.dart';
import 'package:restaurant_pos_system/features/payment/views/payment_view.dart';
import 'package:restaurant_pos_system/features/payment/widgets/add_tender_sheet.dart';
import 'package:restaurant_pos_system/features/payment/widgets/cash_tender_card.dart';
import 'package:restaurant_pos_system/features/payment/widgets/qr_section.dart';
import 'package:restaurant_pos_system/features/payment/widgets/tender_list_card.dart';
import 'package:restaurant_pos_system/shared/widgets/cards/app_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    CurrencyConstants.setSymbol('₹');
    tempDir = Directory.systemTemp.createTempSync('payment_screen_updates_');
    Hive.init(tempDir.path);
    await Hive.openBox(StorageKeys.posBox);
    await Hive.openBox(StorageKeys.authBox);
    await Hive.openBox(StorageKeys.tablesBox);
    await Hive.openBox(StorageKeys.ordersBox);
    await Hive.openBox(StorageKeys.syncQueueBox);
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('1. Payments (0) card full width', () {
    testWidgets(
      'No payments added yet card stretches across available horizontal width',
      (tester) async {
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: TenderListCard(
                  tenders: const [],
                  billTotal: 165.0,
                  previouslyPaid: 0.0,
                  onAddAnotherPayment: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('Payments (0)'), findsOneWidget);
        expect(find.text('No payments added yet'), findsOneWidget);

        final cardSize = tester.getSize(find.byType(AppCard));
        // Available width is 400 - (18 * 2) = 364.0
        expect(cardSize.width, closeTo(364.0, 0.5));
      },
    );
  });

  group('2. Cash vs UPI round-off logic', () {
    test('roundCashAmount rounds < 50 paise down and >= 50 paise up', () {
      expect(CurrencyConstants.roundCashAmount(0.0), 0.0);
      expect(CurrencyConstants.roundCashAmount(0.49), 0.0);
      expect(CurrencyConstants.roundCashAmount(0.50), 1.0);
      expect(CurrencyConstants.roundCashAmount(165.00), 165.0);
      expect(CurrencyConstants.roundCashAmount(165.01), 165.0);
      expect(CurrencyConstants.roundCashAmount(165.49), 165.0);
      expect(CurrencyConstants.roundCashAmount(165.50), 166.0);
      expect(CurrencyConstants.roundCashAmount(165.99), 166.0);
    });

    testWidgets(
      'AddTenderSheet applies <50 down / >=50 up round-off logic in both UPI and Cash modes',
      (tester) async {
        TenderLine? resultUpiDown;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () async {
                    resultUpiDown = await AddTenderSheet.show(
                      ctx,
                      165.40,
                      orderNumber: 'OD/UR/301126/0007',
                      billId: 'BL/UR/26-27/00063',
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        // Starts in UPI mode -> 165.40 rounds down to 165.00
        expect(find.text('₹165.00'), findsOneWidget);
        expect(find.widgetWithText(TextField, '165.00'), findsOneWidget);

        // Card option completely removed
        expect(find.text('Card'), findsNothing);
        expect(find.byIcon(Icons.credit_card_rounded), findsNothing);
        expect(find.text('Cash'), findsOneWidget);
        expect(find.text('UPI'), findsOneWidget);

        // QR code description uses Bill No. and rounded UPI amount (165.00)
        final qrWidget = tester.widget<QrImageView>(find.byType(QrImageView));
        final uriStr = (qrWidget.key! as ValueKey<String>).value;
        final uri = Uri.parse(uriStr);
        expect(uri.queryParameters['am'], '165.00');
        expect(uri.queryParameters['tn'], 'Bill No. BL/UR/26-27/00063');
        expect(uri.queryParameters['tn'], isNot(contains('Order')));

        // Switch to Cash -> 165.40 also rounds down to 165.00
        await tester.tap(find.text('Cash'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('₹165.00'), findsOneWidget);
        expect(find.widgetWithText(TextField, '165.00'), findsOneWidget);

        // Switch back to UPI and submit rounded UPI payment
        await tester.tap(find.text('UPI'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('₹165.00'), findsOneWidget);
        expect(find.widgetWithText(TextField, '165.00'), findsOneWidget);

        final addBtn = find.widgetWithText(ElevatedButton, 'Add Payment');
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(resultUpiDown, isNotNull);
        expect(resultUpiDown!.isCash, isFalse);
        expect(resultUpiDown!.method, 'upi');
        expect(resultUpiDown!.amount, 165.0);
        expect(resultUpiDown!.roundOffAmount, closeTo(0.40, 0.001));
        expect(resultUpiDown!.settledBillAmount, closeTo(165.40, 0.001));
        expect(resultUpiDown!.returnAmount, 0.0);
      },
    );

    testWidgets(
      'AddTenderSheet rounds >= 50 paise up in UPI and Cash modes and computes rounded change for Cash',
      (tester) async {
        TenderLine? resultUp;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () async {
                    resultUp = await AddTenderSheet.show(
                      ctx,
                      165.50,
                      billId: 'BL/UR/26-27/00064',
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        // UPI rounds >=50p up to 166.00 (banner, input, and QR URI)
        expect(find.text('₹166.00'), findsOneWidget);
        expect(find.widgetWithText(TextField, '166.00'), findsOneWidget);
        final qrWidget = tester.widget<QrImageView>(find.byType(QrImageView));
        final uri = Uri.parse((qrWidget.key! as ValueKey<String>).value);
        expect(uri.queryParameters['am'], '166.00');

        // Cash also rounds >=50p up to 166.00
        await tester.tap(find.text('Cash'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('₹166.00'), findsOneWidget);
        expect(find.widgetWithText(TextField, '166.00'), findsOneWidget);

        // Enter 200 tendered cash -> Return to Customer is ₹34.00
        await tester.enterText(find.byType(TextField).first, '200');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('Return to Customer: ₹34.00'), findsOneWidget);

        final addBtn = find.widgetWithText(ElevatedButton, 'Add Payment');
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(resultUp, isNotNull);
        expect(resultUp!.amount, 166.0);
        expect(resultUp!.cashTendered, 200.0);
        expect(resultUp!.returnAmount, 34.0);
        expect(resultUp!.settledBillAmount, closeTo(165.50, 0.001));
      },
    );

    testWidgets('CashTenderCard rounds paise due values consistently', (tester) async {
      final controller = TextEditingController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CashTenderCard(
              dueAmount: 165.50,
              controller: controller,
              onChanged: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Exact chip populates rounded 166.00
      await tester.tap(find.text('Exact'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(controller.text, '166.00');
      expect(find.text('₹0.00'), findsOneWidget);
      controller.dispose();
    });
  });

  group('3. Samsung SafeArea & QRSection Bill ID', () {
    testWidgets(
      'AddTenderSheet respects top status bar & bottom Samsung nav bar without overlapping or overflowing',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(360, 740),
                viewPadding: EdgeInsets.only(top: 40, bottom: 48),
                padding: EdgeInsets.only(top: 40, bottom: 48),
              ),
              child: Scaffold(
                body: Builder(
                  builder: (ctx) => ElevatedButton(
                    onPressed: () {
                      AddTenderSheet.show(
                        ctx,
                        165.00,
                        billId: 'BL/UR/26-27/00063',
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        final sheetRect = tester.getRect(find.byType(AddTenderSheet));
        expect(sheetRect.top, greaterThanOrEqualTo(40.0));
        expect(sheetRect.bottom, lessThanOrEqualTo(740.0 - 48.0 + 0.5));
      },
    );

    testWidgets('QRSection uses Bill No. in UPI description note', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: QRSection(
                amount: 165.40,
                orderNumber: 'OD/UR/301126/0007',
                billId: 'BL/UR/26-27/00063',
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final qrWidget = tester.widget<QrImageView>(find.byType(QrImageView));
      final uri = Uri.parse((qrWidget.key! as ValueKey<String>).value);
      expect(uri.queryParameters['tn'], 'Bill No. BL/UR/26-27/00063');
      expect(uri.queryParameters['am'], '165.40');
    });
  });

  group('4. Bill No. displayed instead of Order No. on Payment & Bill Generated screens', () {
    testWidgets(
      'PaymentPage displays Bill No. instead of Order No. when bill is opened',
      (tester) async {
        final billingProvider = BillingProvider();
        final navProvider = NavigationProvider();
        final tableProvider = TableProvider(
          checkInternet: () async => false,
          authTokenGetter: () => '',
          outletIdGetter: () => 10136,
        );
        final cartProvider = AnimatedCartProvider();

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<BillingProvider>.value(value: billingProvider),
              ChangeNotifierProvider<NavigationProvider>.value(value: navProvider),
              ChangeNotifierProvider<TableProvider>.value(value: tableProvider),
              ChangeNotifierProvider<AnimatedCartProvider>.value(value: cartProvider),
            ],
            child: const MaterialApp(
              home: PaymentPage(
                orderNumber: 'OD/UR/301126/0007',
                billId: '3ca6b565-81ec-f111-8f4e-f0d7471a4ee1',
                billNumber: 'BL/UR/26-27/00063',
                totalAmount: 165.40,
              ),
            ),
          ),
        );
        for (int i = 0; i < 10; i++) {
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          });
          await tester.pump();
          if (find.text('Bill No.: BL/UR/26-27/00063').evaluate().isNotEmpty) {
            break;
          }
        }

        expect(find.text('Bill No.: BL/UR/26-27/00063'), findsOneWidget);
        expect(find.textContaining('Bill ID'), findsNothing);
        expect(find.textContaining('Order #OD/UR/301126/0007'), findsNothing);

        tableProvider.stopPolling();
      },
    );

    testWidgets(
      'Active Orders dialog displays Bill ID instead of Order ID when order reaches Bill Generated status',
      (tester) async {
        final tableProvider = TableProvider(
          checkInternet: () async => false,
          authTokenGetter: () => '',
          outletIdGetter: () => 10136,
        );
        const table = RestaurantTable(
          id: 't1',
          name: 'Table 1',
          capacity: 4,
          location: 'Urban Spice - Salt Lake',
          status: TableStatus.billGenerated,
          kotGenerated: true,
          billGenerated: true,
          activeOrders: [
            ActiveOrder(
              orderId: 'ord-1',
              generatedOrderNo: 'OD/UR/301126/0007',
              orderStatus: 'Bill Generated',
              isBilled: true,
              billId: 'bill-uuid-1',
            ),
          ],
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<TableProvider>.value(
            value: tableProvider,
            child: const MaterialApp(
              home: Scaffold(
                body: MultiOrderManagementDialog(
                  table: table,
                  enableDynamicFetch: false,
                  enableShimmerAnimation: false,
                  initialDynamicData: {
                    'ord-1': OrderDynamicInfo(
                      orderId: 'ord-1',
                      orderNumber: 'OD/UR/301126/0007',
                      customerName: 'Guest',
                      totalGuests: 2,
                      itemCount: 2,
                      totalAmount: 165.0,
                      paidAmount: 0.0,
                      balanceAmount: 165.0,
                      billId: 'bill-uuid-1',
                      billNumber: 'BL/UR/26-27/00063',
                      isBilled: true,
                      paymentStatus: OrderPaymentStatus.pending,
                      kitchenStatus: OrderKitchenStatus.inKitchen,
                      kitchenStatusText: 'In Kitchen',
                      isLoaded: true,
                    ),
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('Bill Generated'), findsOneWidget);
        expect(find.text('BL/UR/26-27/00063'), findsOneWidget);
        expect(find.text('OD/UR/301126/0007'), findsNothing);

        tableProvider.stopPolling();
      },
    );
  });
}
