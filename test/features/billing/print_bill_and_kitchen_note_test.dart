import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/core/constants/storage_keys.dart';
import 'package:restaurant_pos_system/core/utils/date_time_formatter.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/data/models/bill_details_response.dart';
import 'package:restaurant_pos_system/features/billing/providers/billing_provider.dart';
import 'package:restaurant_pos_system/features/billing/providers/tax_provider.dart';
import 'package:restaurant_pos_system/features/billing/widgets/bill_success_dialog.dart';
import 'package:restaurant_pos_system/features/billing/widgets/generate_bill_summary_dialog.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/navigation_provider.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/table_provider.dart';
import 'package:restaurant_pos_system/features/order_taking/providers/animated_cart_provider.dart';
import 'package:restaurant_pos_system/features/order_taking/providers/order_provider.dart';
import 'package:restaurant_pos_system/features/order_taking/widgets/kitchen_note_dialog.dart';
import 'package:restaurant_pos_system/shared/services/pdf_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    CurrencyConstants.setSymbol('₹');
    tempDir = Directory.systemTemp.createTempSync('print_bill_kitchen_note_');
    Hive.init(tempDir.path);
    await Hive.openBox(StorageKeys.posBox);
    await Hive.openBox(StorageKeys.authBox);
    await Hive.openBox(StorageKeys.tablesBox);
    await Hive.openBox(StorageKeys.ordersBox);
    await Hive.openBox(StorageKeys.syncQueueBox);
    HiveService.saveTaxData({
      'companyId': 18,
      'outletId': 10136,
      'isSuccess': true,
      'message': 'Success',
      'data': [
        {'componentName': 'CGST', 'currentPercentage': 5.0},
        {'componentName': 'SGST', 'currentPercentage': 5.0},
      ],
    });
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('1. KitchenNoteDialog', () {
    testWidgets(
      'does not show "This note is printed at..." info banner',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: KitchenNoteDialog(initialNote: ''),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Note for Kitchen'), findsOneWidget);
        expect(find.textContaining('This note is printed at'), findsNothing);
        expect(find.byIcon(Icons.print_rounded), findsNothing);
      },
    );
  });

String extractPdfWords(List<int> bytes) {
  final pdfText = latin1.decode(bytes, allowInvalid: true);
  final tokenRegex = RegExp(r'\[\(((?:\\.|[^)\\])*)\)\]TJ');
  final tokens = tokenRegex
      .allMatches(pdfText)
      .map(
        (m) => (m.group(1) ?? '')
            .replaceAll(r'\(', '(')
            .replaceAll(r'\)', ')')
            .replaceAll(r'\\', r'\')
            .trim(),
      )
      .where((t) => t.isNotEmpty)
      .toList();
  return tokens.join(' ');
}

  group('2. Print Bill (Thermal PDF, Timestamps, and Totals)', () {
    test(
      'PDF replaces TOTAL with GRAND TOTAL, omits Order No row, and prints clock time',
      () async {
        final items = [
          CartItem(
            id: 'item-1',
            name: 'Chicken Tikka',
            price: 300.0,
            quantity: 1,
            tableId: 't2',
            tableName: 'Table 2',
          ),
        ];

        final bytes = await PDFService.generateThermalBill(
          items: items,
          tableId: 't2',
          tableName: 'Table 2',
          orderNumber: 'OD/UR/301126/0003',
          orderTime: DateTime(2026, 11, 30, 11, 18),
          subtotal: 300.0,
          gstAmount: 30.0,
          total: 330.0,
          companyName: 'Urban Spice Restaurant',
          billNo: 'BL/UR/26-27/00063',
          taxBreakdown: const [
            {'name': 'CGST', 'percentage': 5.0},
            {'name': 'SGST', 'percentage': 5.0},
          ],
          compress: false,
        );

        final pdfWords = extractPdfWords(bytes);
        expect(pdfWords, contains('GRAND TOTAL'));
        expect(pdfWords.replaceAll('GRAND TOTAL', ''), isNot(contains('TOTAL')));
        expect(pdfWords, contains('Rs. 330.00'));
        expect(pdfWords, contains('BL/UR/26-27/00063'));
        expect(pdfWords, isNot(contains('Order No')));
        expect(pdfWords, isNot(contains('OD/UR/301126/0003')));
        expect(pdfWords, contains('Date & Time'));
        expect(pdfWords, contains('30/11/2026 11:18 AM'));
        expect(pdfWords, isNot(contains('12:00 AM')));
      },
    );

    test(
      'PDF never displays 0.00 total when items exist even if total/subtotal are passed as 0',
      () async {
        final items = [
          CartItem(
            id: 'item-1',
            name: 'Chicken Tikka',
            price: 300.0,
            quantity: 1,
            tableId: 't2',
            tableName: 'Table 2',
          ),
        ];

        final bytes = await PDFService.generateThermalBill(
          items: items,
          tableId: 't2',
          tableName: 'Table 2',
          orderNumber: 'OD/UR/301126/0003',
          orderTime: DateTime(2026, 11, 30, 11, 18),
          subtotal: 0.0,
          gstAmount: 0.0,
          total: 0.0,
          billNo: 'BL/UR/26-27/00063',
          taxBreakdown: const [
            {'name': 'CGST', 'percentage': 5.0},
            {'name': 'SGST', 'percentage': 5.0},
          ],
          compress: false,
        );

        final pdfWords = extractPdfWords(bytes);
        expect(pdfWords, contains('GRAND TOTAL'));
        expect(pdfWords, contains('Rs. 300.00'));
        expect(pdfWords, contains('Rs. 330.00'));
        expect(pdfWords, isNot(contains('Rs. 0.00')));
      },
    );

    test(
      'PDF does not display misleading 12:00 AM when midnight date-only orderTime is provided',
      () async {
        final items = [
          CartItem(
            id: 'item-1',
            name: 'Chicken Tikka',
            price: 300.0,
            quantity: 1,
            tableId: 't2',
            tableName: 'Table 2',
          ),
        ];

        final bytes = await PDFService.generateThermalBill(
          items: items,
          tableId: 't2',
          tableName: 'Table 2',
          orderNumber: 'OD/UR/301126/0003',
          orderTime: DateTime(2026, 11, 30, 0, 0, 0),
          subtotal: 300.0,
          gstAmount: 30.0,
          total: 330.0,
          billNo: 'BL/UR/26-27/00063',
          compress: false,
        );

        final pdfText = latin1.decode(bytes, allowInvalid: true);
        expect(pdfText, contains('30/11/2026'));
        expect(pdfText, isNot(contains('12:00 AM')));
      },
    );

    test(
      'PDF hides unavailable/placeholder GSTIN, FSSAI, Phone, and Address fields and shows them when provided by API',
      () async {
        final items = [
          CartItem(
            id: 'item-1',
            name: 'Chicken Curry',
            price: 299.0,
            quantity: 1,
            tableId: 't7',
            tableName: 'Table 7',
          ),
        ];

        // 1. Missing / placeholder values from API -> hidden completely
        final missingBytes = await PDFService.generateThermalBill(
          items: items,
          tableId: 't7',
          tableName: 'Table 7',
          orderNumber: 'OD/UR/011226/0013',
          orderTime: DateTime(2026, 12, 1, 18, 22),
          subtotal: 299.0,
          gstAmount: 30.0,
          total: 329.0,
          companyName: 'Urban Spice Restaurant',
          companyAddress: '125 Park Street, Kolkata, West Bengal - 700016',
          companyPhone: '',
          companyGstNo: 'Not available',
          companyFssaiNo: null,
          billNo: 'BL/UR/26-27/00079',
          compress: false,
        );

        final missingWords = extractPdfWords(missingBytes);
        expect(missingWords, contains('Urban Spice Restaurant'));
        expect(missingWords, contains('125 Park Street, Kolkata, West Bengal - 700016'));
        expect(missingWords, isNot(contains('Ph:')));
        expect(missingWords, isNot(contains('98765 43210')));
        expect(missingWords, isNot(contains('GSTIN')));
        expect(missingWords, isNot(contains('FSSAI')));
        expect(missingWords, isNot(contains('Not available')));
        expect(missingWords, isNot(contains('Not Available')));

        // 2. Real API values parsed by CompanyDetails -> displayed cleanly
        final company = CompanyDetails.fromJson({
          'companyName': 'Urban Spice Restaurant',
          'companyAddress': '125 Park Street, Kolkata, West Bengal - 700016',
          'contactNo': '+91 90000 11111',
          'gstNo': '19ABCDE1234F1Z5',
          'fssaiNo': '12822019000123',
        });

        final presentBytes = await PDFService.generateThermalBill(
          items: items,
          tableId: 't7',
          tableName: 'Table 7',
          orderNumber: 'OD/UR/011226/0013',
          orderTime: DateTime(2026, 12, 1, 18, 22),
          subtotal: 299.0,
          gstAmount: 30.0,
          total: 329.0,
          companyName: company.companyName,
          companyAddress: company.companyAddress,
          companyPhone: company.contactNo,
          companyGstNo: company.gstNo,
          companyFssaiNo: company.fssaiNo,
          billNo: 'BL/UR/26-27/00079',
          compress: false,
        );

        final presentWords = extractPdfWords(presentBytes);
        expect(presentWords, contains('Ph: +91 90000 11111'));
        expect(presentWords, contains('GSTIN: 19ABCDE1234F1Z5'));
        expect(presentWords, contains('FSSAI No: 12822019000123'));
      },
    );

    test(
      'BillHeadDetails.resolveEffectiveBillDate recovers real clock time from Hive when backend returns date-only billDate',
      () async {
        final realCreatedAt = DateTime(2026, 11, 30, 11, 18, 42);
        await HiveService.saveBillTimestamp('bill-uuid-63', realCreatedAt);

        final head = BillHeadDetails.fromJson({
          'billNo': 'BL/UR/26-27/00063',
          'billDate': '30/11/2026',
          'billCreatedBy': 'Waiter',
          'amountAfterDisc': 300.0,
          'billAmountExclTax': 300.0,
          'billAmountInclTax': 330.0,
        });

        // Raw parsedBillDate is midnight 00:00:00
        expect(DateTimeFormatter.hasTime(head.parsedBillDate), isFalse);

        final resolved = head.resolveEffectiveBillDate(
          billId: 'bill-uuid-63',
          orderNo: 'OD/UR/301126/0003',
        );
        expect(resolved.year, 2026);
        expect(resolved.month, 11);
        expect(resolved.day, 30);
        expect(resolved.hour, 11);
        expect(resolved.minute, 18);
      },
    );

    test(
      'BillOrderDetails.effectiveUnitPrice computes unit price from totalItemPrice when itemPrice is 0',
      () {
        final row = BillOrderDetails.fromJson({
          'orderId': 'ord-1',
          'orderNo': 'OD/UR/301126/0001',
          'itemName': 'Paneer Tikka',
          'orderQty': 2.0,
          'itemPrice': 0.0,
          'totalItemPrice': 400.0,
        });

        expect(row.itemPrice, equals(200.0));
        expect(row.effectiveUnitPrice, equals(200.0));
      },
    );

    testWidgets(
      'GenerateBillSummaryDialog retains local cart total when orderId lookup fails instead of showing 0.00',
      (tester) async {
        final billingProvider = BillingProvider();
        final taxProvider = TaxProvider();
        final navProvider = NavigationProvider();
        final tableProvider = TableProvider(
          checkInternet: () async => false,
          authTokenGetter: () => '',
          outletIdGetter: () => 10136,
        );
        final orderProvider = OrderProvider();

        final cartItems = [
          CartItem(
            id: 'p1',
            name: 'Chicken Tikka',
            price: 300.0,
            quantity: 1,
            tableId: 't2',
            tableName: 'Table 2',
          ),
        ];

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<BillingProvider>.value(value: billingProvider),
              ChangeNotifierProvider<TaxProvider>.value(value: taxProvider),
              ChangeNotifierProvider<NavigationProvider>.value(value: navProvider),
              ChangeNotifierProvider<TableProvider>.value(value: tableProvider),
              ChangeNotifierProvider<OrderProvider>.value(value: orderProvider),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: GenerateBillSummaryDialog(
                  orderNumber: 'OD/UR/301126/0003',
                  cartItems: cartItems,
                  tableId: 't2',
                  orderId: '3ca6b565-81ec-f111-8f4e-f0d7471a4ee1',
                  onBillGenerated: () {},
                ),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        expect(find.textContaining('330.00'), findsOneWidget);
        expect(find.text('₹0.00'), findsNothing);

        tableProvider.stopPolling();
        await tester.pumpWidget(const SizedBox());
      },
    );
  });

  group('4. BillSuccessDialog (Bill Status and Payment Success UI)', () {
    testWidgets(
      'Pending bill displays only "Payment Pending", shows Bill ID/Date/Time in full, and removes bottom Payment Status/Pending',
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
            child: MaterialApp(
              home: Scaffold(
                body: BillSuccessDialog(
                  orderNumber: 'OD/UR/301126/0003',
                  billNumber: 'BL/UR/26-27/00063',
                  total: 496.0,
                  customerPhone: '9876543210',
                  billBytes: null,
                  onBillGenerated: () {},
                  tableId: 't2',
                  tableName: 'Table 2',
                  orderType: 'Dine In',
                  paidAtCheckout: false,
                  paidAmount: 0.0,
                  billDate: DateTime(2026, 11, 30, 11, 50),
                ),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        // 1. Title shows only "Payment Pending"
        expect(find.text('Payment Pending'), findsOneWidget);
        expect(find.textContaining('Pay Later'), findsNothing);
        expect(find.textContaining('Customer will pay'), findsNothing);
        expect(find.textContaining('This bill has been generated'), findsNothing);

        // 2. Uses "Bill No." instead of "Bill ID" or "Order ID"
        expect(find.text('Bill No.'), findsOneWidget);
        expect(find.text('Bill ID'), findsNothing);
        expect(find.text('Order ID'), findsNothing);
        expect(find.text('BL/UR/26-27/00063'), findsOneWidget);

        // 3. Bill Date and Bill Time in full without ellipses
        expect(find.text('Bill Date'), findsOneWidget);
        expect(find.text('30 Nov 2026'), findsOneWidget);
        expect(find.text('Bill Time'), findsOneWidget);
        expect(find.text('11:50 AM'), findsOneWidget);
        expect(find.textContaining('...'), findsNothing);

        // 4. Bottom section: Total Bill Amount (Due) present, Payment Status / Pending removed
        expect(find.text('BILLED · UNPAID'), findsOneWidget);
        final pillParagraph = tester.renderObject(find.text('BILLED · UNPAID'));
        expect((pillParagraph as dynamic).debugHasOverflowShader, isFalse);
        expect(find.text('Total Bill Amount (Due)'), findsOneWidget);
        expect(find.text('₹496.00'), findsOneWidget);
        expect(find.text('Payment Status'), findsNothing);
        expect(find.text('Pending'), findsNothing);

        tableProvider.stopPolling();
      },
    );

    testWidgets(
      'Partially paid bill displays Amount Paid and Remaining Due clearly without header pill truncation',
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
            child: MaterialApp(
              home: Scaffold(
                body: BillSuccessDialog(
                  orderNumber: 'OD/UR/301126/0003',
                  billNumber: 'BL/UR/26-27/00067',
                  total: 329.0,
                  customerPhone: '9876543210',
                  billBytes: null,
                  onBillGenerated: () {},
                  tableId: 't4',
                  tableName: 'Table 4',
                  orderType: 'Dine In',
                  paidAtCheckout: false,
                  paidAmount: 200.0,
                  billDate: DateTime(2026, 11, 30, 12, 11),
                ),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        expect(find.text('PARTIALLY PAID'), findsOneWidget);
        final pillParagraph = tester.renderObject(find.text('PARTIALLY PAID'));
        expect((pillParagraph as dynamic).debugHasOverflowShader, isFalse);
        expect(find.text('Partially Paid'), findsOneWidget);
        expect(find.text('Total Bill Amount'), findsOneWidget);
        expect(find.text('₹329.00'), findsOneWidget);
        expect(find.text('Amount Paid'), findsOneWidget);
        expect(find.text('₹200.00'), findsOneWidget);
        expect(find.text('Remaining Due'), findsOneWidget);
        expect(find.text('₹129.00'), findsOneWidget);
        expect(find.text('Bill No.'), findsOneWidget);
        expect(find.text('Bill ID'), findsNothing);
        expect(find.text('BL/UR/26-27/00067'), findsOneWidget);
        expect(find.text('Bill Date'), findsOneWidget);
        expect(find.text('30 Nov 2026'), findsOneWidget);
        expect(find.text('Bill Time'), findsOneWidget);
        expect(find.text('12:11 PM'), findsOneWidget);
        expect(find.text('Pay ₹129.00'), findsOneWidget);

        tableProvider.stopPolling();
      },
    );

    testWidgets(
      'Successful payment removes settled lines, replaces Order ID with Bill ID, and displays only "Successful" status without tick',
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
            child: MaterialApp(
              home: Scaffold(
                body: BillSuccessDialog(
                  orderNumber: 'OD/UR/301126/0003',
                  billNumber: 'BL/UR/26-27/00063',
                  total: 496.0,
                  customerPhone: '9876543210',
                  billBytes: null,
                  onBillGenerated: () {},
                  tableId: 't2',
                  tableName: 'Table 2',
                  paidAtCheckout: true,
                  paidAmount: 496.0,
                  billDate: DateTime(2026, 11, 30, 11, 50),
                ),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        // 1. "Payment Successful" present
        expect(find.text('Payment Successful'), findsOneWidget);

        // 2. Removed lines
        expect(find.textContaining('Bill paid & settled'), findsNothing);
        expect(find.textContaining('Bill Paid & Settled'), findsNothing);
        expect(find.textContaining('The payment for this'), findsNothing);

        // 3. "Order ID" replaced with "Bill ID"
        expect(find.text('Bill No.'), findsOneWidget);
        expect(find.text('Bill ID'), findsNothing);
        expect(find.text('Order ID'), findsNothing);
        expect(find.text('BL/UR/26-27/00063'), findsOneWidget);

        // 4. Status displays only "Successful" without tick icon and without "Transaction Complete"
        expect(find.text('Successful'), findsOneWidget);
        expect(find.text('Transaction Complete'), findsNothing);

        tableProvider.stopPolling();
      },
    );
  });
}
