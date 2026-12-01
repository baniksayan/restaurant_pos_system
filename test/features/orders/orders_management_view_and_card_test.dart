import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/features/orders/models/order_management_model.dart';
import 'package:restaurant_pos_system/features/orders/providers/orders_management_provider.dart';
import 'package:restaurant_pos_system/features/orders/views/orders_management_view.dart';
import 'package:restaurant_pos_system/features/orders/widgets/order_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    CurrencyConstants.setSymbol('₹');
  });

  group('OrdersManagementView & OrderCard updates', () {
    testWidgets(
      'displays Revenue instead of Volume, uses Orders/Phone/Takeaway nav labels, and avoids duplicated Table/Phone/Takeaway strings',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(480, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final provider = OrdersManagementProvider();
        provider.seedOrdersForTesting(
          tableOrders: [
            OrderItem(
              orderId: 'ord-1',
              orderNo: 'OD/UR/011226/0004',
              customerName: 'Table 1 (Anita Das)',
              orderType: 'Table Orders',
              status: OrderStatusType.pending,
              totalAmount: 600.50,
              orderTime: DateTime.now(),
              tableNumber: 'Table Table 1',
              waiterName: 'Suman Verma',
              items: const [],
            ),
            OrderItem(
              orderId: 'ord-2',
              orderNo: 'OD/UR/011226/0003',
              customerName: 'Table 5',
              orderType: 'Table Orders',
              status: OrderStatusType.completed,
              totalAmount: 329.00,
              orderTime: DateTime.now(),
              tableNumber: 'Table 5',
              waiterName: 'Riya Sen',
              items: const [],
            ),
          ],
          phoneOrders: [
            OrderItem(
              orderId: 'ord-3',
              orderNo: 'OD/UR/011226/0005',
              customerName: 'Phone Order',
              orderType: 'Phone Orders',
              status: OrderStatusType.pending,
              totalAmount: 450.00,
              orderTime: DateTime.now(),
              items: const [],
            ),
          ],
          takeawayOrders: [
            OrderItem(
              orderId: 'ord-4',
              orderNo: 'OD/UR/011226/0006',
              customerName: 'Takeaway',
              orderType: 'Takeaway',
              status: OrderStatusType.pending,
              totalAmount: 220.00,
              orderTime: DateTime.now(),
              items: const [],
            ),
          ],
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<OrdersManagementProvider>.value(
            value: provider,
            child: const MaterialApp(
              home: OrdersManagementView(enableInitialLoad: false),
            ),
          ),
        );
        await tester.pump();

        // Metrics banner shows REVENUE, never VOLUME
        expect(find.text('REVENUE'), findsOneWidget);
        expect(find.text('VOLUME'), findsNothing);

        // Header subtitle without repeated "table"
        expect(find.text('Dine-in orders & status'), findsOneWidget);
        expect(find.text('Dine-in table orders & status'), findsNothing);

        // Repeated "Table Table 1" collapsed to "TABLE 1" and customer cleaned
        expect(find.text('TABLE 1'), findsOneWidget);
        expect(find.text('TABLE TABLE 1'), findsNothing);
        expect(find.text('Anita Das'), findsOneWidget);
        expect(find.text('Walk-in Guest'), findsOneWidget);

        // Dynamic staff names displayed, never Kaushik Roy
        expect(find.text('Suman Verma'), findsOneWidget);
        expect(find.text('Riya Sen'), findsOneWidget);
        expect(find.text('Kaushik Roy'), findsNothing);

        // Bottom nav uses Orders (not Table Orders)
        expect(find.text('Orders'), findsOneWidget);
        expect(find.text('Table Orders'), findsOneWidget); // header title only
        expect(find.text('Phone Orders'), findsNothing);

        // Verify OrderCard for Phone tab avoids repeated "Phone"
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: OrderCard(
                order: provider.phoneOrders.first,
                onTap: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('PHONE'), findsOneWidget);
        expect(find.text('PHONE ORDER'), findsNothing);
        expect(find.text('Delivery'), findsOneWidget);
        expect(find.text('Phone Delivery'), findsNothing);
        expect(find.text('Walk-in Guest'), findsOneWidget);

        // Verify OrderCard for Takeaway tab avoids repeated "Takeaway"
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: OrderCard(
                order: provider.takeawayOrders.first,
                onTap: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('TAKEAWAY'), findsOneWidget);
        expect(find.text('Takeaway'), findsNothing);
        expect(find.text('Counter Pickup'), findsOneWidget);
        expect(find.text('Walk-in Guest'), findsOneWidget);
      },
    );

    test('provider maps dynamic customer and staff names cleanly', () {
      final provider = OrdersManagementProvider();
      final mapped = provider.mapOrderHeadForTesting({
        'orderId': 'ord-99',
        'orderNo': 'OD/UR/011226/0099',
        'channelName': 'Table 2',
        'customerFirstName': 'Arjun',
        'customerLastName': 'Mehta',
        'waiterName': 'Deepak Nair',
        'status': 'Order Placed',
        'amount': 540,
        'createdOn': '01/12/2026, 13:05:00',
      }, 'Table');

      expect(mapped, isNotNull);
      expect(mapped!.customerName, 'Arjun Mehta');
      expect(mapped.waiterName, 'Deepak Nair');
      expect(mapped.tableNumber, 'Table 2');
    });
  });
}
