import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/core/utils/date_time_formatter.dart';
import 'package:restaurant_pos_system/data/models/pending_bill.dart';
import 'package:restaurant_pos_system/features/orders/views/reprint_view.dart';
import 'package:restaurant_pos_system/features/payment/views/pending_payments_view.dart';
import 'package:restaurant_pos_system/shared/widgets/cards/app_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    CurrencyConstants.setSymbol('₹');
  });

  group('DateTimeFormatter common DD/MM/YYYY and HH:mm:ss formatting', () {
    test('formats date as DD/MM/YYYY and time as 24-hour HH:mm:ss', () {
      final afternoon = DateTime(2026, 12, 1, 14, 5, 9);
      expect(DateTimeFormatter.formatDate(afternoon), '01/12/2026');
      expect(
        DateTimeFormatter.formatTimeWithSeconds(afternoon),
        '14:05:09',
      );
      expect(
        DateTimeFormatter.formatDateAndTimeWithSeconds(afternoon),
        '01/12/2026 at 14:05:09',
      );

      final midnight = DateTime(2026, 11, 30, 0, 0, 0);
      expect(
        DateTimeFormatter.formatDateAndTimeWithSeconds(midnight),
        '30/11/2026',
      );
    });
  });

  group('PendingBill.fromJson status and timestamp resolution', () {
    test('preserves Partially Paid status when paidAmount is omitted', () {
      final partial = PendingBill.fromJson({
        'billId': 'bill-partial-1',
        'billNo': 'BL/UR/26-27/00070',
        'orderNo': 'OD/UR/301126/0011',
        'billAmountInclTax': 165.0,
        'isPaid': 1,
        'paymentStatus': 'Partially Paid',
        'billDate': '30/11/2026',
        'createdOn': '30/11/2026 14:35:09',
      });

      expect(partial.isPaid, 1);
      expect(partial.isPartiallyPaid, isTrue);
      expect(partial.isFullyPaid, isFalse);
      expect(partial.isUnpaid, isFalse);
      expect(partial.isPaidOrPartiallyPaid, isTrue);
      expect(partial.hasTime, isTrue);
      expect(partial.billDate, DateTime(2026, 11, 30, 14, 35, 9));
    });
  });

  group('Reprint Bills list filtering and date/time formatting', () {
    testWidgets(
      'displays only Paid and Partially Paid bills and hides Unpaid bills',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(480, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime.now();
        final paidTime = DateTime(now.year, now.month, now.day, 14, 5, 9);
        final partialTime = DateTime(now.year, now.month, now.day, 16, 42, 30);
        final unpaidTime = DateTime(now.year, now.month, now.day, 11, 10, 0);

        final bills = [
          PendingBill(
            billId: 'b-paid',
            billNo: 'BL/UR/26-27/00071',
            orderNo: 'OD/UR/301126/0012',
            customerName: 'Guest',
            amount: 496.0,
            paidAmount: 496.0,
            balanceAmount: 0.0,
            itemCount: 1,
            isPaid: 2,
            paymentStatus: 'Paid',
            billDate: paidTime,
          ),
          PendingBill(
            billId: 'b-partial',
            billNo: 'BL/UR/26-27/00070',
            orderNo: 'OD/UR/301126/0011',
            customerName: 'Guest',
            amount: 165.0,
            paidAmount: 65.0,
            balanceAmount: 100.0,
            itemCount: 1,
            isPaid: 1,
            paymentStatus: 'Partially Paid',
            billDate: partialTime,
          ),
          PendingBill(
            billId: 'b-unpaid',
            billNo: 'BL/UR/26-27/00069',
            orderNo: 'OD/UR/301126/0010',
            customerName: 'Guest',
            amount: 329.0,
            paidAmount: 0.0,
            balanceAmount: 329.0,
            itemCount: 1,
            isPaid: 0,
            paymentStatus: 'Not Paid',
            billDate: unpaidTime,
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: ReprintView(
              initialBills: bills,
              enableInitialLoad: false,
            ),
          ),
        );
        await tester.pump();

        // Paid and Partially Paid appear; Unpaid does NOT appear
        expect(find.text('BL/UR/26-27/00071'), findsOneWidget);
        expect(find.text('BL/UR/26-27/00070'), findsOneWidget);
        expect(find.text('BL/UR/26-27/00069'), findsNothing);
        expect(find.text('Not Paid'), findsNothing);
        expect(find.text('UNPAID (REPRINT)'), findsNothing);
        expect(find.text('PARTIALLY PAID (REPRINT)'), findsOneWidget);

        // Date formatted as DD/MM/YYYY and Time as HH:mm:ss via DateTimeFormatter
        expect(
          find.text(DateTimeFormatter.formatDateAndTimeWithSeconds(paidTime)),
          findsOneWidget,
        );
        expect(
          find.text(
            DateTimeFormatter.formatDateAndTimeWithSeconds(partialTime),
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('Pending Payments card borders and consistent blue button color', () {
    testWidgets(
      'Payment Pending card uses red border; Partially Paid keeps amber border; both use blue button',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(480, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final billDate = DateTime(2026, 12, 1, 12, 15, 0);
        final bills = [
          PendingBill(
            billId: 'pp-1',
            billNo: 'BL/UR/26-27/00070',
            orderNo: 'OD/UR/301126/0011',
            customerName: 'Customer A',
            amount: 165.0,
            paidAmount: 65.0,
            balanceAmount: 100.0,
            itemCount: 1,
            isPaid: 1,
            paymentStatus: 'Partially Paid',
            billDate: billDate,
          ),
          PendingBill(
            billId: 'pp-2',
            billNo: 'BL/UR/26-27/00069',
            orderNo: 'OD/UR/301126/0010',
            customerName: 'Customer B',
            amount: 329.0,
            paidAmount: 0.0,
            balanceAmount: 329.0,
            itemCount: 1,
            isPaid: 0,
            paymentStatus: 'Payment Pending',
            billDate: billDate,
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: PendingPaymentsView(
              initialBills: bills,
              enableInitialLoad: false,
            ),
          ),
        );
        await tester.pump();

        final cards = tester.widgetList<AppCard>(find.byType(AppCard)).toList();
        expect(cards, hasLength(2));

        final partialBorder = cards[0].border as Border;
        final pendingBorder = cards[1].border as Border;

        // Partially Paid keeps amber border; Payment Pending gets red border
        expect(
          partialBorder.top.color,
          const Color(0xFFF59E0B).withValues(alpha: 0.35),
        );
        expect(
          pendingBorder.top.color,
          AppColors.error.withValues(alpha: 0.55),
        );

        // Both COLLECT PAYMENT buttons consistently use blue (AppColors.primary)
        final buttons =
            tester.widgetList<FilledButton>(find.byType(FilledButton)).toList();
        expect(buttons, hasLength(2));
        for (final btn in buttons) {
          final bg = btn.style?.backgroundColor?.resolve(<WidgetState>{});
          expect(bg, AppColors.primary);
        }
      },
    );
  });
}
