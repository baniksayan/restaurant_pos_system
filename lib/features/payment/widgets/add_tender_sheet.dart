import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/core/utils/haptic_helper.dart';
import 'package:restaurant_pos_system/core/utils/snackbar_helper.dart';
import 'package:restaurant_pos_system/data/models/payment_mode_api_res_model.dart';
import 'package:restaurant_pos_system/data/remote/api_service.dart';
import '../models/tender_line.dart';
import '../services/upi_storage_service.dart';

/// Captures one tender — mode, amount, and reference details.
/// Matches Scenario 3 ("Add Payment" modal sheet).
class AddTenderSheet extends StatefulWidget {
  final double remaining;
  final String orderNumber;
  final String billId;

  const AddTenderSheet({
    super.key,
    required this.remaining,
    this.orderNumber = '',
    this.billId = '',
  });

  static Future<TenderLine?> show(
    BuildContext context,
    double remaining, {
    String orderNumber = '',
    String billId = '',
  }) {
    return showModalBottomSheet<TenderLine>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AddTenderSheet(
        remaining: remaining,
        orderNumber: orderNumber,
        billId: billId,
      ),
    );
  }

  @override
  State<AddTenderSheet> createState() => _AddTenderSheetState();
}

class _AddTenderSheetState extends State<AddTenderSheet> {
  String _method = 'upi'; // Defaults to UPI (matches existing checkout flow)
  int _selectedModeId = 3;
  List<PaymentModeData> _modes = [
    PaymentModeData(paymentModeId: 1, modeName: 'Cash'),
    PaymentModeData(paymentModeId: 3, modeName: 'UPI'),
  ];
  late final TextEditingController _amountController;
  final TextEditingController _refController = TextEditingController();
  final TextEditingController _cardNoController = TextEditingController();
  String? _error;
  bool _userEditedAmount = false;
  String _upiId = UpiStorageService.defaultUpiId;
  String _merchantName = UpiStorageService.defaultMerchantName;

  double get _roundedRemaining =>
      CurrencyConstants.roundCashAmount(widget.remaining);

  double get _effectiveRemaining => _roundedRemaining;

  @override
  void initState() {
    super.initState();
    _amountController = TextEditingController(
      text: _effectiveRemaining > 0
          ? _effectiveRemaining.toStringAsFixed(2)
          : '',
    );
    _loadStoredUpi();
    _loadPaymentModes();
  }

  Future<void> _loadPaymentModes() async {
    try {
      final resp = await ApiService.getAllPaymentModes();
      final fetched = (resp?.data ?? const <PaymentModeData>[])
          .where((m) => (m.paymentModeId ?? 0) > 0 && (m.modeName ?? '').trim().isNotEmpty)
          .toList();
      if (!mounted || fetched.isEmpty) return;
      setState(() {
        _modes = fetched;
        final matchesCurrent = fetched.any(
          (m) => m.paymentModeId == _selectedModeId,
        );
        if (!matchesCurrent) {
          final preferred = fetched.first;
          _selectedModeId = preferred.paymentModeId ?? 1;
          _method = _methodKeyFor(preferred);
        }
      });
    } catch (_) {
      // Keep fallback Cash / UPI modes when API fails or returns empty.
    }
  }

  String _methodKeyFor(PaymentModeData m) {
    final lower = (m.modeName ?? '').trim().toLowerCase();
    if (lower.contains('cash')) return 'cash';
    if (lower.contains('upi') || lower.contains('qr')) return 'upi';
    if (lower.contains('card') || lower.contains('credit') || lower.contains('debit')) {
      return 'card';
    }
    return lower.isNotEmpty ? lower : 'other';
  }

  IconData _iconForMethod(String key) {
    return switch (key) {
      'cash' => Icons.account_balance_wallet_outlined,
      'upi' => Icons.qr_code_2_rounded,
      'card' => Icons.credit_card_rounded,
      _ => Icons.payments_outlined,
    };
  }

  Future<void> _loadStoredUpi() async {
    final upi = await UpiStorageService.getUpiId();
    final merchant = await UpiStorageService.getMerchantName();
    if (mounted) {
      setState(() {
        _upiId = upi;
        _merchantName = merchant;
      });
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _refController.dispose();
    _cardNoController.dispose();
    super.dispose();
  }

  double get _amount => double.tryParse(_amountController.text.trim()) ?? 0;

  double get _effectiveInputAmount => CurrencyConstants.roundCashAmount(_amount);

  int get _modeId => _selectedModeId;

  double get _appliedAmount {
    final roundedIn = _effectiveInputAmount;
    return roundedIn > _roundedRemaining ? _roundedRemaining : roundedIn;
  }

  double get _roundOffAmount {
    if (_roundedRemaining > 0 && _effectiveInputAmount >= _roundedRemaining) {
      return widget.remaining - _roundedRemaining;
    }
    return 0.0;
  }

  double get _change {
    if (_method != 'cash') return 0.0;
    final diff = _effectiveInputAmount - _roundedRemaining;
    return diff > 0 ? CurrencyConstants.roundCashAmount(diff) : 0.0;
  }

  String _generateUpiUri() {
    // Apply the same round-off logic to UPI QR amount, capped at rounded due.
    final roundedIn = _effectiveInputAmount;
    final maxAllowed = _roundedRemaining;
    final effectiveAmount = (roundedIn > 0 && roundedIn <= maxAllowed + 0.004)
        ? roundedIn
        : maxAllowed;
    return UpiStorageService.buildUpiPaymentUri(
      upiId: _upiId,
      merchantName: _merchantName,
      amount: effectiveAmount,
      billId: widget.billId,
      orderNumber: widget.orderNumber,
    );
  }

  void _onAmountChanged(String val) {
    _userEditedAmount = true;
    final rawAmt = double.tryParse(val.trim()) ?? 0;
    final roundedAmt = CurrencyConstants.roundCashAmount(rawAmt);
    setState(() {
      if (_method != 'cash' && roundedAmt > _roundedRemaining + 0.004) {
        _error =
            'Cannot exceed ${_roundedRemaining.toCurrency()} on ${_method.toUpperCase()}';
      } else {
        _error = null;
      }
    });
  }

  void _submit() {
    final amount = _effectiveInputAmount;
    if (amount <= 0) {
      setState(() => _error = 'Enter a valid amount');
      return;
    }
    if (_method != 'cash' && amount > _roundedRemaining + 0.004) {
      setState(
        () => _error =
            'Cannot exceed ${_roundedRemaining.toCurrency()} on ${_method.toUpperCase()}',
      );
      return;
    }

    HapticHelper.triggerFeedback();

    Navigator.of(context).pop(
      TenderLine(
        modeId: _modeId,
        method: _method,
        amount: _appliedAmount,
        refId: _method == 'cash' ? '' : _refController.text.trim(),
        cardNo: _method == 'card' ? _cardNoController.text.trim() : '',
        cashTendered: _method == 'cash' ? amount : 0,
        roundOffAmount: _roundOffAmount,
        createdAt: DateTime.now(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final keyboardBottom = mq.viewInsets.bottom;
    final navBarBottom = mq.viewPadding.bottom;
    final bottomPadding = keyboardBottom > 0 ? keyboardBottom : navBarBottom;
    final availableHeight =
        mq.size.height - mq.viewPadding.top - keyboardBottom - 16;
    final maxSheetHeight = availableHeight < 280
        ? mq.size.height * 0.92
        : availableHeight.clamp(280.0, mq.size.height * 0.90);

    return SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomPadding),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxSheetHeight),
          child: Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top Drag Handle
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // Title Row
              Row(
                children: [
                  const Text(
                    'Add Payment',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                      letterSpacing: -0.2,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFFF1F5F9),
                      foregroundColor: const Color(0xFF64748B),
                      padding: const EdgeInsets.all(6),
                      minimumSize: const Size(32, 32),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Remaining Due Banner
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF1F2),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFFECDD3), width: 1),
                ),
                child: Row(
                  children: [
                    const Text(
                      'Remaining Due',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF475569),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      _effectiveRemaining.toCurrency(),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFFE11D48),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Dynamic Payment Method Selectors (loaded from GetPaymentMode with Cash/UPI fallback)
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: _modes.map((m) {
                  final key = _methodKeyFor(m);
                  final label = (m.modeName ?? key).trim();
                  final modeId = m.paymentModeId ?? 1;
                  final tileWidth = _modes.length == 2
                      ? (MediaQuery.sizeOf(context).width - 50) / 2
                      : ((MediaQuery.sizeOf(context).width - 60) / 3).clamp(90.0, 180.0);
                  return SizedBox(
                    width: tileWidth,
                    child: _methodTile(
                      modeId,
                      key,
                      label,
                      _iconForMethod(key),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),

              // UPI Section
              if (_method == 'upi') ...[
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE2E8F0), width: 1),
                  ),
                  child: Column(
                    children: [
                      const Text(
                        '✦ Scan & Pay using UPI ✦',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF4338CA),
                          letterSpacing: 0.3,
                        ),
                      ),
                      const SizedBox(height: 12),

                      // QR Code Container
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: const Color(0xFFE2E8F0),
                            width: 1,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.04),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: QrImageView(
                          key: ValueKey<String>(_generateUpiUri()),
                          data: _generateUpiUri(),
                          version: QrVersions.auto,
                          size: 160,
                          eyeStyle: const QrEyeStyle(
                            eyeShape: QrEyeShape.square,
                            color: Color(0xFF4338CA),
                          ),
                          dataModuleStyle: const QrDataModuleStyle(
                            dataModuleShape: QrDataModuleShape.square,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),

                      // UPI ID pill with copy
                      InkWell(
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: _upiId));
                          HapticHelper.triggerFeedback();
                          AppSnackBar.showSuccess(context, 'UPI ID copied: $_upiId');
                        },
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: const Color(0xFFCBD5E1),
                              width: 1,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'UPI ID: $_upiId',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF334155),
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Icon(
                                Icons.copy_rounded,
                                size: 14,
                                color: Color(0xFF64748B),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              // Amount Field
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Amount',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF475569),
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _amountController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
                    ],
                    onChanged: _onAmountChanged,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                    decoration: InputDecoration(
                      prefixText: '${CurrencyConstants.symbol} ',
                      prefixStyle: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                      errorText: _error,
                      filled: true,
                      fillColor: const Color(0xFFF8FAFC),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(
                          color: Color(0xFFE2E8F0),
                          width: 1.2,
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(
                          color: Color(0xFF4F46E5),
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Reference / txn no. field (hidden for Cash per API spec)
              if (_method != 'cash') ...[
                TextField(
                  controller: _refController,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(
                      Icons.receipt_long_outlined,
                      size: 18,
                      color: Color(0xFF64748B),
                    ),
                    hintText: _method == 'card'
                        ? 'Approval / txn ref no. (optional)'
                        : 'UPI reference / txn no. (optional)',
                    hintStyle: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF94A3B8),
                    ),
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: Color(0xFFE2E8F0),
                        width: 1.2,
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: Color(0xFF4F46E5),
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ],
              if (_method == 'card') ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _cardNoController,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    counterText: '',
                    prefixIcon: const Icon(
                      Icons.credit_card_rounded,
                      size: 18,
                      color: Color(0xFF64748B),
                    ),
                    hintText: 'Last 4 digits of card (optional)',
                    hintStyle: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF94A3B8),
                    ),
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: Color(0xFFE2E8F0),
                        width: 1.2,
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: Color(0xFF4F46E5),
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ],

              // Return to Customer (for Cash)
              if (_change > 0) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDF4),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFBBF7D0), width: 1.2),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.currency_exchange_rounded,
                        size: 18,
                        color: Color(0xFF16A34A),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Return to Customer: ${_change.toCurrency()}',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF15803D),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 20),

              // Full Width Add Payment Button
              SizedBox(
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: (_effectiveInputAmount > 0 &&
                          (_method == 'cash' ||
                              _effectiveInputAmount <= _roundedRemaining + 0.004))
                      ? _submit
                      : null,
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: const Text(
                    'Add Payment',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.2,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF4F46E5),
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: const Color(0xFFE2E8F0),
                    disabledForegroundColor: const Color(0xFF94A3B8),
                    elevation: 2,
                    shadowColor: const Color(0xFF4F46E5).withValues(alpha: 0.35),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
        ),
      ),
    );
  }

  Widget _methodTile(int modeId, String value, String label, IconData icon) {
    final selected = _selectedModeId == modeId;
    return InkWell(
        onTap: () {
          setState(() {
            final currentAmt = _amount;
            final matchesAutoValue = !_userEditedAmount ||
                (currentAmt - widget.remaining).abs() <= 0.004 ||
                (currentAmt - _roundedRemaining).abs() <= 0.004;
            _selectedModeId = modeId;
            _method = value;
            if (matchesAutoValue) {
              _userEditedAmount = false;
              _amountController.text = _effectiveRemaining > 0
                  ? _effectiveRemaining.toStringAsFixed(2)
                  : '';
            }
            if (value != 'cash' &&
                _effectiveInputAmount > _roundedRemaining + 0.004) {
              _error =
                  'Cannot exceed ${_roundedRemaining.toCurrency()} on ${label.toUpperCase()}';
            } else {
              _error = null;
            }
          });
          HapticHelper.triggerFeedback();
        },
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: 68,
          decoration: BoxDecoration(
            color: selected ? const Color(0xFFEEF2FF) : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? const Color(0xFF4F46E5) : const Color(0xFFE2E8F0),
              width: selected ? 1.6 : 1.2,
            ),
          ),
          child: Stack(
            children: [
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      icon,
                      size: 22,
                      color: selected
                          ? const Color(0xFF4F46E5)
                          : const Color(0xFF64748B),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight:
                            selected ? FontWeight.w800 : FontWeight.w600,
                        color: selected
                            ? const Color(0xFF4F46E5)
                            : const Color(0xFF334155),
                      ),
                    ),
                  ],
                ),
              ),

              // Selected Checkmark Badge (top-right)
              if (selected)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: const BoxDecoration(
                      color: Color(0xFF4F46E5),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.check_rounded,
                      size: 11,
                      color: Colors.white,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
  }
}
