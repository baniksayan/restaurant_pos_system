import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/data/models/bill_details_response.dart';
import 'package:restaurant_pos_system/data/models/order_detail_api_response_model.dart';
import 'package:restaurant_pos_system/features/orders/models/order_management_model.dart';
import 'package:restaurant_pos_system/features/orders/widgets/order_detail_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    CurrencyConstants.setSymbol('₹');
  });

  group('BillHeadDetails complete bill number & PaymentDetail modes', () {
    test(
      'prefers complete generatedBillNo over bare integer billNo like 8',
      () {
        final head = BillHeadDetails.fromJson({
          'billNo': 8,
          'generatedBillNo': 'BL/UR/26-27/00008',
          'billDate': '01/12/2026',
          'billAmountInclTax': 500.0,
        });

        expect(head.billNo, 'BL/UR/26-27/00008');
      },
    );

    test('parses PaymentDetail mode from paymentMode or paymentModeId', () {
      expect(
        PaymentDetail.fromJson({
          'paymentMode': 'UPI',
          'paymentAmount': 250,
        }).paymentMode,
        'UPI',
      );
      expect(
        PaymentDetail.fromJson({
          'paymentModeId': 3,
          'paymentAmount': 250,
        }).paymentMode,
        'UPI',
      );
      expect(
        PaymentDetail.fromJson({
          'paymentModeId': 1,
          'paymentAmount': 100,
        }).paymentMode,
        'Cash',
      );
    });
  });

  group('OrderDetailView UI & Data Fixes', () {
    testWidgets(
      'shows Details heading without Order, displays Table once, shows dynamic waiter & full Bill Number, Completed status, and split Cash + UPI + Card payment modes',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(480, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final order = OrderItem(
          orderId: 'ord-detail-1',
          orderNo: 'OD/UR/011226/0008',
          customerName: 'Table 5 (Priya Nair)',
          orderType: 'Table Orders',
          status:
              OrderStatusType.pending, // backend workflow often stays pending
          totalAmount: 500.0,
          orderTime: DateTime(2026, 12, 1, 13, 45),
          tableNumber: 'Table Table 5',
          waiterName: null,
          items: const [],
        );

        final detailModel = OrderDetailApiResponseModel(
          isSuccess: true,
          statusCode: 200,
          data: [
            OrderDetailData(
              orderId: 'ord-detail-1',
              orderNo: 'OD/UR/011226/0008',
              fullOrderStatus:
                  'Order Placed', // stale workflow status even when paid
              channelType: 'Table',
              channelName: 'Table Table 5',
              waiterName: 'Amit Kumar',
              billId: 'bill-uuid-8',
              billNo: 8,
              generatedBillNo: 'BL/UR/26-27/00008',
              isBilled: true,
              isPaid: true,
              orderDetailList: [
                OrderDetailList(
                  productName: 'Paneer Tikka',
                  productQty: 2,
                  itemPrice: 250,
                  totPrice: 500,
                  kotNo: 'KOT-008',
                  createdOn: '01/12/2026 13:45:10',
                ),
              ],
            ),
          ],
        );

        final billDetails = BillDetailsData(
          companyDt: CompanyDetails(
            companyName: 'Urban Spice',
            companyAddress: 'Park Street',
            contactNo: '9999999999',
            gstNo: 'GST123',
          ),
          billHeadDt: BillHeadDetails.fromJson({
            'billNo': 8,
            'generatedBillNo': 'BL/UR/26-27/00008',
            'billDate': '01/12/2026',
            'amountAfterDisc': 500.0,
            'billAmountExclTax': 500.0,
            'billAmountInclTax': 500.0,
            'customerName': 'Priya Nair',
            'custMobNo': '',
            'billCreatedBy': 'Amit Kumar',
          }),
          orderChanelDt: [
            OrderChannelDetails(channelType: 'Table', channelName: 'Table 5'),
          ],
          taxInf: const [],
          billOrderDt: const [],
          paymentDetail: const [],
        );

        final splitPayments = [
          PaymentDetail(paymentMode: 'Cash', paymentAmount: 200.0),
          PaymentDetail(paymentMode: 'UPI', paymentAmount: 200.0),
          PaymentDetail(paymentMode: 'Card', paymentAmount: 100.0),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: OrderDetailView(
              order: order,
              enableInitialLoad: false,
              initialDetailModel: detailModel,
              initialBillDetails: billDetails,
              initialPayments: splitPayments,
            ),
          ),
        );
        await tester.pump();

        // Heading has no unnecessary "Order" text
        expect(find.text('Details'), findsOneWidget);
        expect(find.text('Order Details'), findsNothing);

        // "Table 5" appears only ONCE (in top-right pill), not repeated in subtitle or CHANNEL/TABLE
        expect(find.text('Table 5'), findsOneWidget);
        expect(find.text('Table Table 5'), findsNothing);
        expect(find.text('CHANNEL'), findsOneWidget);
        expect(find.text('CHANNEL / TABLE'), findsNothing);
        expect(find.text('Dine-In'), findsOneWidget);

        // Dynamic staff name displayed
        expect(find.text('Amit Kumar'), findsOneWidget);

        // Settled/paid order never shows "Order Placed"; shows COMPLETED
        expect(find.text('Order Placed'), findsNothing);
        expect(find.text('ORDER PLACED'), findsNothing);
        expect(find.text('COMPLETED'), findsOneWidget);

        // Full bill number displayed (not bare "8")
        expect(find.text('BL/UR/26-27/00008'), findsOneWidget);
        expect(find.text('8'), findsNothing);

        // Split payment modes: all applicable modes displayed together
        expect(find.text('Cash'), findsOneWidget);
        expect(find.text('UPI'), findsOneWidget);
        expect(find.text('Card'), findsOneWidget);
      },
    );

    testWidgets(
      'displays two split payment modes (Cash + UPI) cleanly when paid via Cash and UPI',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(480, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final order = OrderItem(
          orderId: 'ord-detail-2',
          orderNo: 'OD/UR/011226/0009',
          customerName: 'Rohan Das',
          orderType: 'Table Orders',
          status: OrderStatusType.completed,
          totalAmount: 300.0,
          orderTime: DateTime(2026, 12, 1, 14, 0),
          tableNumber: 'Table 2',
          waiterName: 'Suman Verma',
          items: const [],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: OrderDetailView(
              order: order,
              enableInitialLoad: false,
              initialDetailModel: OrderDetailApiResponseModel(
                isSuccess: true,
                statusCode: 200,
                data: [
                  OrderDetailData(
                    orderId: 'ord-detail-2',
                    orderNo: 'OD/UR/011226/0009',
                    channelName: 'Table 2',
                    waiterName: 'Suman Verma',
                    billId: 'bill-uuid-9',
                    billNo: 9,
                    generatedBillNo: 'BL/UR/26-27/00009',
                    isBilled: true,
                    isPaid: true,
                    paymentModes: const ['Cash, UPI'],
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('BL/UR/26-27/00009'), findsOneWidget);
        expect(find.text('Cash'), findsOneWidget);
        expect(find.text('UPI'), findsOneWidget);
        expect(find.text('Card'), findsNothing);
      },
    );
  });
}
