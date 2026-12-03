import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:restaurant_pos_system/core/constants/razorpay_constants.dart';

/// Outcome of one Razorpay Checkout attempt.
class RazorpayResult {
  final bool success;
  final String? paymentId;
  final String? errorMessage;

  const RazorpayResult.success(this.paymentId)
    : success = true,
      errorMessage = null;

  const RazorpayResult.failure(this.errorMessage)
    : success = false,
      paymentId = null;
}

/// Thin wrapper around `razorpay_flutter`'s callback-based Checkout API,
/// turned into a single awaitable call so it drops into AddTenderSheet's
/// existing `_submit`-style flow without restructuring it around callbacks.
///
/// TEST-MODE INTEGRATION: this talks to Razorpay directly from the app with
/// no backend order creation and no webhook/signature verification — the
/// success callback here is taken at face value. That is fine for trying the
/// flow out, but it is not something a modified APK couldn't fake, so this
/// must move to a backend-verified flow (see the Dynamic QR Code plan)
/// before it ever handles a real payment.
class RazorpayPaymentService {
  /// Opens Razorpay Checkout for [amount] (rupees) and resolves once the
  /// sheet closes — either with a payment id on success, or an error
  /// message on failure/cancel. Never throws.
  static Future<RazorpayResult> pay({
    required double amount,
    required String orderNumber,
    String? customerName,
    String? customerPhone,
  }) {
    final completer = Completer<RazorpayResult>();
    final razorpay = Razorpay();

    void cleanup() => razorpay.clear();

    razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, (
      PaymentSuccessResponse response,
    ) {
      debugPrint('[Razorpay] SUCCESS paymentId=${response.paymentId}');
      cleanup();
      if (!completer.isCompleted) {
        completer.complete(RazorpayResult.success(response.paymentId));
      }
    });

    razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse response) {
      debugPrint(
        '[Razorpay] ERROR code=${response.code} message=${response.message}',
      );
      cleanup();
      if (!completer.isCompleted) {
        completer.complete(
          RazorpayResult.failure(response.message ?? 'Payment failed'),
        );
      }
    });

    razorpay.on(Razorpay.EVENT_EXTERNAL_WALLET, (
      ExternalWalletResponse response,
    ) {
      debugPrint('[Razorpay] EXTERNAL_WALLET ${response.walletName}');
      cleanup();
      if (!completer.isCompleted) {
        completer.complete(
          RazorpayResult.failure(
            'Opened ${response.walletName ?? 'external wallet'} — '
            'confirm the payment there, then add it manually if it went through.',
          ),
        );
      }
    });

    final options = {
      'key': RazorpayConstants.keyId,
      // Razorpay wants the smallest currency unit (paise), as an int.
      'amount': (amount * 100).round(),
      'currency': 'INR',
      'name': 'WhizEats Pro',
      'description': 'Order $orderNumber',
      // UPI on its own still offers three sub-flows — Collect (type in a
      // phone/UPI ID), Intent (pick an installed app), QR (scan) — and
      // without picking one, Checkout defaults to Collect, which is the
      // phone-number prompt this was meant to skip. Restricting the method
      // to UPI and its flow to just "qr" makes the QR the only thing shown,
      // and disabling the other payment methods keeps a card/wallet block
      // from appearing above it.
      'method': {
        'card': false,
        'netbanking': false,
        'wallet': false,
        'emi': false,
        'paylater': false,
        'upi': true,
      },
      'config': {
        'display': {
          'blocks': {
            'upi_qr': {
              'name': 'Scan & Pay',
              'instruments': [
                {
                  'method': 'upi',
                  'flows': ['qr'],
                },
              ],
            },
          },
          'sequence': ['block.upi_qr'],
          'preferences': {'show_default_blocks': false},
        },
      },
      'prefill': {
        if (customerPhone != null && customerPhone.isNotEmpty)
          'contact': customerPhone,
        if (customerName != null && customerName.isNotEmpty)
          'name': customerName,
      },
    };

    try {
      debugPrint('[Razorpay] Opening checkout: $options');
      razorpay.open(options);
    } catch (e) {
      debugPrint('[Razorpay] open() threw: $e');
      cleanup();
      if (!completer.isCompleted) {
        completer.complete(RazorpayResult.failure('Could not open Razorpay: $e'));
      }
    }

    // razorpay_flutter doesn't reliably fire EVENT_PAYMENT_ERROR for every
    // way the checkout screen can close on Android (e.g. some back-press
    // paths) — observed on-device as the checkout activity closing with no
    // callback at all. Without this, AddTenderSheet would wait forever.
    return completer.future.timeout(
      const Duration(minutes: 3),
      onTimeout: () {
        debugPrint('[Razorpay] Timed out waiting for a callback');
        cleanup();
        return const RazorpayResult.failure(
          'Razorpay did not respond. If you completed a payment, do not '
          'retry — check Razorpay dashboard before charging again.',
        );
      },
    );
  }
}
