import 'package:restaurant_pos_system/data/models/bill_generation_models.dart';

/// One tender taken against a bill — "₹200 cash", "₹100 UPI".
///
/// A bill can be settled with several of these at once: the API's SavePayment
/// accepts a list and SP_SavePayment writes one Payment row per entry, each
/// with its own mode. Splitting a bill across cash and UPI is therefore a
/// single call and a single receipt, not two sequential payments.
class TenderLine {
  /// Matches the `modeId` sent to SavePayment: 1 cash, 2 card, 3 UPI (or dynamic ID).
  final int modeId;

  /// 'cash' | 'upi' | 'card' | dynamic lowercase name — key the picker and icons use.
  final String method;

  final double amount;

  /// Transaction reference for UPI / card. Always empty for cash per API spec.
  final String refId;

  /// Last 4 digits for card payments. Empty if not card.
  final String cardNo;

  /// Cash handed over, when this is a cash line and the customer overpaid.
  /// Only cash produces change, so only a cash line can carry a return.
  final double cashTendered;

  /// Round-off delta applied when settling a bill with paise in cash or UPI
  /// (`billRemaining - roundedPayable`). Zero for partial tender lines.
  final double roundOffAmount;

  /// Timestamp when this tender was created or recorded.
  final DateTime createdAt;

  TenderLine({
    required this.modeId,
    required this.method,
    required this.amount,
    this.refId = '',
    this.cardNo = '',
    this.cashTendered = 0,
    this.roundOffAmount = 0.0,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  bool get isCash => method == 'cash';
  bool get isCard => method == 'card';

  /// Effective bill balance covered by this tender (cash paid + cash round-off).
  double get settledBillAmount => amount + roundOffAmount;

  /// Change owed on this line. Never negative, and never non-zero for a
  /// non-cash tender.
  double get returnAmount {
    if (!isCash) return 0;
    final change = cashTendered - amount;
    return change > 0 ? change : 0;
  }

  String get label => switch (method) {
    'cash' => 'Cash',
    'upi' => 'UPI',
    'card' => 'Card',
    _ => method.isNotEmpty
        ? '${method[0].toUpperCase()}${method.substring(1)}'
        : 'Payment',
  };

  String get formattedTime {
    final now = createdAt;
    final months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final day = now.day;
    final month = months[now.month - 1];
    final hour = now.hour % 12 == 0 ? 12 : now.hour % 12;
    final minute = now.minute.toString().padLeft(2, '0');
    final ampm = now.hour >= 12 ? 'PM' : 'AM';
    return '$day $month, ${hour.toString().padLeft(2, '0')}:$minute $ampm';
  }

  /// The shape SavePayment / createBill expect. Per POS_App_API_Reference.pdf:
  /// `refId` is empty for cash, `cardNo` holds last digits for card, `status`
  /// defaults to `PaymentDetail.statusSettled` (1 = paid).
  PaymentDetail toPaymentDetail() => PaymentDetail(
    paymentAmount: amount,
    modeId: modeId,
    refId: isCash ? '' : refId,
    cardNo: isCard ? cardNo : '',
    returnAmt: returnAmount,
  );
}
