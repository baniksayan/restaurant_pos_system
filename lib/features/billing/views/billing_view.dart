import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/utils/haptic_helper.dart';
import '../providers/billing_provider.dart';
import '../providers/tax_provider.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/navigation_provider.dart';
import '../widgets/order_summary_card.dart';
import '../widgets/items_list_card.dart';
import '../widgets/bill_details_card.dart';
import '../widgets/customer_phone_card.dart';
import '../widgets/bill_success_dialog.dart';
import '../widgets/bill_pdf_viewer_dialog.dart';
import '../utils/bill_item_merger.dart';
import 'package:restaurant_pos_system/core/constants/app_strings.dart';
import 'package:restaurant_pos_system/core/utils/snackbar_helper.dart';
import 'package:restaurant_pos_system/features/day_end/providers/day_end_provider.dart';

typedef BillingView = BillingPage;

class BillingPage extends StatefulWidget {
  final String orderNumber;
  final List cartItems;
  final VoidCallback onBillGenerated;
  final String? tableId;
  final String? orderId; // Add orderId parameter

  const BillingPage({
    super.key,
    required this.orderNumber,
    required this.cartItems,
    required this.onBillGenerated,
    this.tableId,
    this.orderId, // Add orderId parameter
  });

  @override
  State<BillingPage> createState() => _BillingPageState();
}

class _BillingPageState extends State<BillingPage> {
  final _formKey = GlobalKey<FormState>();
  final _phoneController = TextEditingController();
  final _billDiscountController = TextEditingController();
  final _specialDiscountController = TextEditingController();
  final _specialReasonController = TextEditingController();

  int get _billDiscountPercent =>
      (int.tryParse(_billDiscountController.text.trim()) ?? 0).clamp(0, 100);
  int get _specialDiscountPercent =>
      (int.tryParse(_specialDiscountController.text.trim()) ?? 0).clamp(0, 100);

  @override
  void initState() {
    super.initState();
    // Load payment modes when page opens
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<BillingProvider>().loadPaymentModes();

      // Auto-populate customer phone for phone/takeaway orders
      final navProvider = context.read<NavigationProvider>();
      if (navProvider.customerPhone?.isNotEmpty == true) {
        _phoneController.text = navProvider.customerPhone!;
        context.read<BillingProvider>().setCustomerPhone(
          navProvider.customerPhone!,
        );
      }
    });
  }

  @override
  void dispose() {
    _phoneController.dispose();
    _billDiscountController.dispose();
    _specialDiscountController.dispose();
    _specialReasonController.dispose();
    // Clear billId when leaving billing page to ensure clean state
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        context.read<BillingProvider>().clearBillId();
      } catch (e) {
        // Ignore context errors during dispose
      }
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer2<BillingProvider, TaxProvider>(
      builder: (context, billingProvider, taxProvider, child) {
        final subtotal = billingProvider.calculateSubtotal(widget.cartItems);
        final discAmt =
            subtotal *
            ((_billDiscountPercent + _specialDiscountPercent).clamp(0, 100) /
                100.0);
        final taxableSubtotal = (subtotal - discAmt).clamp(0.0, subtotal);
        final gstAmount = billingProvider.calculateGST(
          taxableSubtotal,
          taxProvider.totalGstPercentage,
        );
        final total = billingProvider.calculateTotal(
          taxableSubtotal,
          gstAmount,
        );

        return Scaffold(
          backgroundColor: Colors.grey[50],
          appBar: AppBar(
            title: Text('Generate Bill - #${widget.orderNumber}'),
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () async {
                await HapticHelper.triggerFeedback();
                if (!context.mounted) return;
                Navigator.pop(context);
              },
            ),
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    OrderSummaryCard(
                      orderNumber: widget.orderNumber,
                      cartItems: mergeDynamicCartItems(widget.cartItems),
                    ),
                    const SizedBox(height: 20),
                    ItemsListCard(cartItems: mergeDynamicCartItems(widget.cartItems)),
                    const SizedBox(height: 20),
                    BillDetailsCard(
                      subtotal: subtotal,
                      gstAmount: gstAmount,
                      total: total,
                    ),
                    const SizedBox(height: 16),
                    _buildDiscountCard(),
                    const SizedBox(height: 20),
                    _buildPaymentModeSelector(billingProvider),
                    const SizedBox(height: 20),
                    CustomerPhoneCard(
                      phoneController: _phoneController,
                      formKey: _formKey,
                    ),
                    const SizedBox(height: 30),
                    _buildGenerateBillButton(
                      billingProvider,
                      subtotal,
                      gstAmount,
                      total,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPaymentModeSelector(BillingProvider billingProvider) {
    if (billingProvider.isLoadingPaymentModes) {
      return Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 16),
              Text(AppStrings.billing.loadingPaymentModes),
            ],
          ),
        ),
      );
    }

    if (billingProvider.paymentModes.isEmpty) {
      return Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'No payment modes available',
            style: TextStyle(color: Colors.grey[600]),
          ),
        ),
      );
    }

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Payment Method',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children:
                  billingProvider.paymentModes.map((paymentMode) {
                    final isSelected =
                        billingProvider.selectedPaymentMode?.paymentModeId ==
                        paymentMode.paymentModeId;

                    return GestureDetector(
                      onTap:
                          () => billingProvider.setSelectedPaymentMode(
                            paymentMode,
                          ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color:
                              isSelected ? AppColors.primary : Colors.grey[100],
                          borderRadius: BorderRadius.circular(25),
                          border: Border.all(
                            color:
                                isSelected
                                    ? AppColors.primary
                                    : Colors.grey[300]!,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              paymentMode.getIcon(),
                              style: const TextStyle(fontSize: 18),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              paymentMode.modeName ?? 'Unknown',
                              style: TextStyle(
                                color:
                                    isSelected ? Colors.white : Colors.black87,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDiscountCard() {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Discounts (Optional)',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _billDiscountController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Bill Discount %',
                      hintText: '0',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                    validator: (value) {
                      final raw = value?.trim() ?? '';
                      if (raw.isEmpty) return null;
                      final n = int.tryParse(raw);
                      if (n == null || n < 0 || n > 100) return '0–100%';
                      return null;
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _specialDiscountController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Special Disc %',
                      hintText: '0',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                    validator: (value) {
                      final raw = value?.trim() ?? '';
                      if (raw.isEmpty) return null;
                      final n = int.tryParse(raw);
                      if (n == null || n < 0 || n > 100) return '0–100%';
                      return null;
                    },
                  ),
                ),
              ],
            ),
            if (_specialDiscountPercent > 0) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: _specialReasonController,
                decoration: const InputDecoration(
                  labelText: 'Special Discount Reason *',
                  hintText: 'Required when Special Discount > 0',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  if (_specialDiscountPercent > 0 &&
                      (value == null || value.trim().isEmpty)) {
                    return 'Reason is required';
                  }
                  return null;
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildGenerateBillButton(
    BillingProvider billingProvider,
    double subtotal,
    double gstAmount,
    double total,
  ) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed:
            billingProvider.isGenerating
                ? null
                : () => _handleGenerateAndSend(
                  billingProvider,
                  subtotal,
                  gstAmount,
                  total,
                ),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          elevation: 2,
        ),
        child: billingProvider.isGenerating
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            : Text(
                billingProvider.customerPhone?.isNotEmpty == true
                    ? 'Generate & Send Bill'
                    : 'Generate Bill',
                style: const TextStyle(fontSize: 16),
              ),
      ),
    );
  }

  Future<void> _handleGenerateAndSend(
    BillingProvider billingProvider,
    double subtotal,
    double gstAmount,
    double total,
  ) async {
    if (DayEndProvider.maybeOf(context)?.isDayClosed == true) {
      AppSnackBar.showError(context, DayEndProvider.dayClosedRefusalMessage);
      return;
    }

    if (!_formKey.currentState!.validate()) return;

    await HapticHelper.triggerFeedback();

    try {
      final billBytes = await billingProvider.generateBill(
        cartItems: mergeDynamicCartItems(widget.cartItems),
        orderNumber: widget.orderNumber,
        subtotal: subtotal,
        gstAmount: gstAmount,
        total: total,
        orderId: widget.orderId, // Pass the orderId
        discountPercBillHd: _billDiscountPercent,
        splDisPer: _specialDiscountPercent,
        splDisReason: _specialReasonController.text.trim(),
      );

      if (mounted) {
        // First show bill PDF preview (similar to KOT flow)
        await showDialog(
          context: context,
          barrierDismissible: true,
          builder:
              (context) => BillPDFViewerDialog(
                pdfBytes: billBytes,
                orderNumber: widget.orderNumber,
                fileName: 'Bill_${widget.orderNumber}.pdf',
              ),
        );

        if (!mounted) return;

        // After preview is closed, show success dialog with send/share options
        await showDialog(
          context: context,
          barrierDismissible: true,
          builder:
              (context) => BillSuccessDialog(
                orderNumber: widget.orderNumber,
                total: total,
                customerPhone: billingProvider.customerPhone,
                billBytes: billBytes,
                onBillGenerated: widget.onBillGenerated,
                tableId: widget.tableId,
                billId: billingProvider.billId,
                billNumber: billingProvider.billNumber,
              ),
        );
      }
    } catch (e) {
      if (mounted) {
        final msg = billingProvider.errorMessage ?? 'Error generating bill';
        DayEndProvider.maybeOf(context)?.markDayClosedFromRefusal(msg);
        AppSnackBar.showError(context, msg);
      }
    }
  }
}
