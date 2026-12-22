import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/utils/haptic_helper.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/data/remote/api_service.dart';
import 'package:restaurant_pos_system/features/day_end/providers/day_end_provider.dart';
import 'package:restaurant_pos_system/features/order_taking/providers/order_provider.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/table_provider.dart';
import 'package:restaurant_pos_system/core/constants/app_strings.dart';
import 'package:restaurant_pos_system/core/utils/snackbar_helper.dart';
import 'package:restaurant_pos_system/shared/widgets/dialogs/app_glass_dialog.dart';
import 'package:restaurant_pos_system/shared/widgets/forms/custom_text_field.dart';

class CustomerInfoDialog extends StatefulWidget {
  final String orderChannelType; // 'Phone', 'Takeaway', etc.
  final String? orderChannelId;
  final VoidCallback? onSuccess;
  final VoidCallback? onBack;

  const CustomerInfoDialog({
    super.key,
    required this.orderChannelType,
    this.orderChannelId,
    this.onSuccess,
    this.onBack,
  });

  @override
  State<CustomerInfoDialog> createState() => _CustomerInfoDialogState();
}

class _CustomerInfoDialogState extends State<CustomerInfoDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _orderLabelController = TextEditingController();
  bool _isLoading = false;
  bool _looking = false;
  bool _searchingByName = false;
  String? _customerId;
  List<Map<String, dynamic>> _nameMatches = [];
  List<Map<String, dynamic>> _waiters = [];
  String? _selectedWaiterId;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _loadWaiters();
  }

  Future<void> _loadWaiters() async {
    try {
      final outletId = HiveService.getOutletId();
      if (outletId == null || outletId <= 0) return;
      final list = await ApiService.getWaiterList(outletId: outletId);
      if (mounted && list.isNotEmpty) {
        setState(() => _waiters = list);
      }
    } catch (_) {}
  }

  Future<void> _lookupCustomerByName() async {
    final name = _nameController.text.trim();
    if (name.length < 2) {
      AppSnackBar.showWarning(context, 'Enter at least 2 characters to search.');
      return;
    }
    setState(() => _searchingByName = true);
    try {
      final matches = await ApiService.getCustomerByName(customerName: name);
      if (!mounted) return;
      setState(() => _nameMatches = matches);
      if (matches.isEmpty) {
        AppSnackBar.showWarning(context, 'No matching customers found.');
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(context, 'Customer lookup failed: $e');
      }
    } finally {
      if (mounted) setState(() => _searchingByName = false);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _nameController.dispose();
    _phoneController.dispose();
    _orderLabelController.dispose();
    super.dispose();
  }

  /// Called on every keystroke. Clears any prior match immediately, then
  /// schedules an auto-lookup once the number reaches 10 digits and the
  /// user pauses for 600 ms — fast enough to feel instant, slow enough to
  /// avoid a request on every digit.
  void _onPhoneChanged(String value) {
    if (_customerId != null) setState(() => _customerId = null);
    _debounce?.cancel();
    if (value.trim().length >= 10) {
      _debounce = Timer(const Duration(milliseconds: 600), _lookupCustomer);
    }
  }

  Future<void> _lookupCustomer() async {
    final phone = _phoneController.text.trim();
    if (phone.length < 7) {
      AppSnackBar.showWarning(context, 'Enter a valid phone number to look up.');
      return;
    }
    await HapticHelper.triggerFeedback();
    setState(() => _looking = true);
    try {
      final response = await ApiService.getCustomerByMobileNo(contactNo: phone);
      final data = response?.data;
      if (!mounted) return;
      if (response?.isSuccess == true &&
          data != null &&
          data.customerId.isNotEmpty) {
        setState(() {
          _nameController.text =
              '${data.customerFirstName} ${data.customerLastName}'.trim();
          _customerId = data.customerId;
        });
        AppSnackBar.showSuccess(
          context,
          data.customerFirstName.isNotEmpty
              ? 'Welcome back, ${data.customerFirstName}!'
              : 'Existing customer found.',
        );
      } else {
        setState(() => _customerId = null);
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(context, 'Could not look up that number: $e');
      }
    } finally {
      if (mounted) setState(() => _looking = false);
    }
  }

  Future<void> _handleConfirm() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    if (DayEndProvider.maybeOf(context)?.isDayClosed == true) {
      AppSnackBar.showError(context, DayEndProvider.dayClosedRefusalMessage);
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      final orderProvider = Provider.of<OrderProvider>(context, listen: false);
      final navigationProvider = Provider.of<NavigationProvider>(
        context,
        listen: false,
      );

      // A dine-in table opened earlier this session left its orderId
      // sitting in TableProvider with nothing to clear it. CartView falls
      // back to that field for Phone/Takeaway orders too, so a stale value
      // here would attach this new order's KOT/bill to the old table's
      // order instead.
      Provider.of<TableProvider>(context, listen: false).clearCurrentOrder();

      final rawLabel = _orderLabelController.text.trim();
      final isTakeaway = widget.orderChannelType.toLowerCase().contains(
        'takeaway',
      );
      final tokenNo = isTakeaway ? rawLabel : '';
      final orderIdentifier =
          rawLabel.isNotEmpty ? rawLabel : _nameController.text.trim();

      // Create order for Phone/Takeaway/Channel
      final success = await orderProvider.createPhoneTakeawayOrder(
        orderChannelType: widget.orderChannelType,
        customerName: _nameController.text.trim(),
        customerPhone: _phoneController.text.trim(),
        customerIdUI: _customerId,
        orderChannelId: widget.orderChannelId,
        waiterId: _selectedWaiterId,
        tokenNo: tokenNo,
        orderIdentifier: orderIdentifier,
      );

      if (success && mounted) {
        Navigator.of(context).pop();

        // Navigate to menu for phone/takeaway order
        navigationProvider.selectOrderTypeAndNavigate(
          widget.orderChannelType,
          _nameController.text.trim(),
          _phoneController.text.trim(),
        );

        // Show success message
        AppSnackBar.showSuccess(
          context,
          '${widget.orderChannelType} order created successfully!',
        );

        widget.onSuccess?.call();
      } else if (mounted) {
        final msg = (orderProvider.error ?? '').trim();
        DayEndProvider.maybeOf(context)?.markDayClosedFromRefusal(msg);
        AppSnackBar.showError(
          context,
          msg.isNotEmpty ? msg : 'Failed to create order',
        );
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(context, 'Error creating order: $e');
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final displayType =
        (widget.orderChannelType == 'Phone' ||
                widget.orderChannelType == 'PhoneOrder')
            ? 'Phone'
            : (widget.orderChannelType.trim().isNotEmpty
                ? widget.orderChannelType.trim()
                : 'Takeaway');

    return AppGlassDialog(
      maxWidth: 400,
      padding: const EdgeInsets.all(20),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header with Close button
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    displayType == 'Phone'
                        ? Icons.phone_in_talk_rounded
                        : Icons.shopping_bag_rounded,
                    color: AppColors.primary,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '$displayType Order',
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, size: 18),
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black.withValues(alpha: 0.05),
                    foregroundColor: AppColors.textSecondary,
                    padding: const EdgeInsets.all(8),
                    minimumSize: const Size(32, 32),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            // Customer Phone Field — looked up first so an existing
            // customer's name auto-fills instead of being retyped.
            CustomTextField(
              controller: _phoneController,
              labelText: AppStrings.dashboard.phoneNumberLabel,
              hintText: AppStrings.dashboard.enterPhoneNumber,
              prefixIcon: Icons.phone_outlined,
              fillColor: Colors.white.withValues(alpha: 0.48),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
              keyboardType: TextInputType.phone,
              onChanged: _onPhoneChanged,
              suffixIcon: Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Center(
                  widthFactor: 1,
                  child:
                      _looking
                          ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                          : TextButton(
                            onPressed: _lookupCustomer,
                            child: const Text('Look Up'),
                          ),
                ),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Phone number is required';
                }
                if (value.trim().length < 10) {
                  return 'Enter valid phone number';
                }
                return null;
              },
            ),
            if (_customerId != null) ...[
              const SizedBox(height: 8),
              const Row(
                children: [
                  Icon(
                    Icons.check_circle_rounded,
                    size: 16,
                    color: AppColors.success,
                  ),
                  SizedBox(width: 6),
                  Text(
                    'Existing customer',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.success,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 14),

            // Customer Name Field (with Search by Name lookup)
            CustomTextField(
              controller: _nameController,
              labelText: AppStrings.dashboard.customerNameLabel,
              hintText: AppStrings.dashboard.enterCustomerName,
              prefixIcon: Icons.person_outline_rounded,
              fillColor: Colors.white.withValues(alpha: 0.48),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
              suffixIcon: Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Center(
                  widthFactor: 1,
                  child:
                      _searchingByName
                          ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                          : TextButton(
                            onPressed: _lookupCustomerByName,
                            child: const Text('Find'),
                          ),
                ),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Customer name is required';
                }
                if (value.trim().length < 2) {
                  return 'Name must be at least 2 characters';
                }
                return null;
              },
              textCapitalization: TextCapitalization.words,
            ),
            if (_nameMatches.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _nameMatches.take(5).map((m) {
                  final cname = (m['customerName'] ?? '').toString().trim();
                  final phone = (m['contactNo'] ?? '').toString().trim();
                  final cid = (m['customerId'] ?? '').toString().trim();
                  return ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      phone.isNotEmpty ? '$cname · $phone' : cname,
                      style: const TextStyle(fontSize: 12),
                    ),
                    onPressed: () {
                      setState(() {
                        _nameController.text = cname;
                        if (phone.isNotEmpty) _phoneController.text = phone;
                        _customerId = cid.isNotEmpty ? cid : null;
                        _nameMatches = [];
                      });
                    },
                  );
                }).toList(),
              ),
            ],
            if (_waiters.isNotEmpty) ...[
              const SizedBox(height: 14),
              DropdownButtonFormField<String?>(
                initialValue: _selectedWaiterId,
                decoration: InputDecoration(
                  labelText: 'Server / Waiter (Optional)',
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.48),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Default (Signed-in staff)'),
                  ),
                  ..._waiters.map((w) {
                    final wid = (w['waiterId'] ?? '').toString().trim();
                    final wname = (w['waiterName'] ?? '').toString().trim();
                    return DropdownMenuItem<String?>(
                      value: wid.isNotEmpty ? wid : null,
                      child: Text(wname.isNotEmpty ? wname : 'Waiter'),
                    );
                  }),
                ],
                onChanged: (val) => setState(() => _selectedWaiterId = val),
              ),
            ],
            const SizedBox(height: 14),
            CustomTextField(
              controller: _orderLabelController,
              labelText: 'Token No. / Order Label (Optional)',
              hintText: 'e.g. Token 12 or Guest Name',
              prefixIcon: Icons.tag_rounded,
              fillColor: Colors.white.withValues(alpha: 0.48),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
            ),
            const SizedBox(height: 20),

            // Action Buttons
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed:
                        _isLoading
                            ? null
                            : (widget.onBack ??
                                () => Navigator.of(context).pop()),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.4),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.75),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'Back',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _isLoading ? null : _handleConfirm,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child:
                        _isLoading
                            ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  Colors.white,
                                ),
                              ),
                            )
                            : const Text(
                              'Confirm',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                  ),
                ),
              ],
            ),
          ],
        ),
        ),
      ),
    );
  }
}
