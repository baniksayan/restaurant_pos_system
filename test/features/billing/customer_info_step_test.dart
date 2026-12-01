import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_pos_system/features/billing/widgets/customer_info_step.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CustomerInfoStep Customer Details Popup', () {
    testWidgets(
      'shrinks and positions modal strictly above the software keyboard without overlapping or overflowing',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        const keyboardHeight = 340.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: keyboardHeight);
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              resizeToAvoidBottomInset: false,
              body: CustomerInfoStep(orderNumber: 'OD/UR/011226/0003'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final actionButton = find.text('Continue to Payment');
        expect(actionButton, findsOneWidget);
        final buttonBottom = tester.getBottomLeft(actionButton).dy;
        expect(buttonBottom, lessThanOrEqualTo(915 - keyboardHeight));
      },
    );

    testWidgets(
      'tapping backdrop unfocuses active text field so keyboard does not get stuck',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: CustomerInfoStep(orderNumber: 'OD/UR/011226/0003'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final firstNameField = find.widgetWithText(
          TextFormField,
          'Enter first name',
        );
        await tester.tap(firstNameField);
        await tester.pump();
        expect(tester.testTextInput.isVisible, isTrue);

        // Tap outside modal at top-left corner (backdrop) to dismiss keyboard
        await tester.tapAt(const Offset(10, 10));
        await tester.pump();
        expect(tester.testTextInput.isVisible, isFalse);
      },
    );

    testWidgets(
      'existing customer displays X clear button to remove the phone number and customer state',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: CustomerInfoStep(
                orderNumber: 'OD/UR/011226/0003',
                initialPhone: '9876543210',
                initialFirstName: 'Rahul',
                initialLastName: 'Sharma',
                initialCustomerId: 'cust-123',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('9876543210'), findsOneWidget);
        expect(find.text('Existing Customer • Rahul Sharma'), findsOneWidget);
        expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

        final clearBtn = find.byTooltip('Clear phone number');
        expect(clearBtn, findsOneWidget);

        await tester.tap(clearBtn);
        await tester.pump();

        expect(find.text('9876543210'), findsNothing);
        expect(find.text('Existing Customer • Rahul Sharma'), findsNothing);
        expect(find.text('Rahul'), findsNothing);
        expect(find.text('Sharma'), findsNothing);
      },
    );
  });
}
