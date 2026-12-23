import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/core/utils/date_time_formatter.dart';
import 'package:restaurant_pos_system/core/utils/haptic_helper.dart';
import 'package:restaurant_pos_system/core/utils/snackbar_helper.dart';
import 'package:restaurant_pos_system/data/models/day_summary_model.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/table_provider.dart';
import 'package:restaurant_pos_system/features/day_end/providers/day_end_provider.dart';
import 'package:restaurant_pos_system/shared/widgets/dialogs/app_glass_dialog.dart';

class DayEndView extends StatefulWidget {
  const DayEndView({super.key});

  @override
  State<DayEndView> createState() => _DayEndViewState();
}

class _DayEndViewState extends State<DayEndView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<DayEndProvider>().loadDaySummary();
    });
  }

  Future<void> _pickBusinessDate(DayEndProvider provider) async {
    await HapticHelper.triggerFeedback();
    if (!mounted) return;
    final initial =
        DateTime.tryParse(provider.selectedDate) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (picked == null || !mounted) return;
    final formatted = DateFormat('yyyy-MM-dd').format(picked);
    await provider.loadDaySummary(businessDate: formatted);
  }

  Future<void> _confirmAndCloseDay(DayEndProvider provider) async {
    final summary = provider.summary;
    if (summary == null) return;
    await HapticHelper.triggerFeedback();
    if (!mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (dialogCtx) => AppGlassDialog(
            maxWidth: 400,
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.error.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.lock_clock_rounded,
                        color: AppColors.error,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Close Business Day?',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'Closing ${provider.selectedDate} cannot be undone.\n\nOnce closed, new orders, new kitchen lines, and new bills are blocked for this outlet until the next business day (open bills can still be paid).',
                  style: const TextStyle(
                    fontSize: 13.5,
                    height: 1.45,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(dialogCtx).pop(false),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () => Navigator.of(dialogCtx).pop(true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.error,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text(
                          'Close Day',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
    );

    if (confirmed != true || !mounted) return;
    final ok = await provider.closeDay(businessDate: provider.selectedDate);
    if (!mounted) return;
    if (ok) {
      AppSnackBar.showSuccess(
        context,
        provider.statusMessage ?? 'Day closed',
      );
    } else {
      AppSnackBar.showError(
        context,
        provider.errorMessage ?? 'Could not close the day.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: AppBar(
        titleSpacing: 0,
        title: const Text(
          'Day-End',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0.5,
        iconTheme: const IconThemeData(color: AppColors.textPrimary),
        actions: [
          Consumer<DayEndProvider>(
            builder:
                (context, provider, _) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed:
                          provider.isLoading || provider.isClosing
                              ? null
                              : () => _pickBusinessDate(provider),
                      icon: const Icon(Icons.calendar_today_rounded, size: 15),
                      label: Text(
                        provider.selectedDate,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh summary',
                      onPressed:
                          provider.isLoading || provider.isClosing
                              ? null
                              : () => provider.loadDaySummary(
                                businessDate: provider.selectedDate,
                              ),
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
          ),
        ],
      ),
      body: Consumer<DayEndProvider>(
        builder: (context, provider, _) {
          if (provider.isLoading && provider.summary == null) {
            return const Center(child: CircularProgressIndicator());
          }

          if (provider.errorMessage != null && provider.summary == null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      size: 48,
                      color: AppColors.error,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      provider.errorMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 15,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton.icon(
                      onPressed:
                          () => provider.loadDaySummary(
                            businessDate: provider.selectedDate,
                          ),
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            );
          }

          final summary = provider.summary;
          if (summary == null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.event_note_rounded,
                      size: 52,
                      color: Colors.grey[400],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'No activity recorded for this day yet.',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Date: ${provider.selectedDate}',
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          final totals = summary.totals;
          final bool canClose =
              !totals.isClosed && totals.openOrders == 0 && !provider.isClosing;

          return Column(
            children: [
              Expanded(
                child: RefreshIndicator(
                  onRefresh:
                      () => provider.loadDaySummary(
                        businessDate: provider.selectedDate,
                      ),
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      _buildStatusBanner(totals),
                      if (totals.paidAmount > totals.netAmount + 0.5) ...[
                        const SizedBox(height: 10),
                        _buildWarningBanner(
                          title: 'Payment Reconciliation Alert',
                          message:
                              'Collected (${CurrencyConstants.format(totals.paidAmount)}) exceeds Net Sales (${CurrencyConstants.format(totals.netAmount)}) by ${CurrencyConstants.format(totals.paidAmount - totals.netAmount)}. Review duplicate or excess payments.',
                        ),
                      ],
                      if (totals.openOrders == 0 && !totals.isClosed) ...[
                        () {
                          int localOpenBilled = 0;
                          try {
                            final tp = context.read<TableProvider>();
                            for (final t in tp.tables) {
                              localOpenBilled += t.activeOrders.length;
                            }
                          } catch (_) {}
                          if (localOpenBilled <= 0) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: _buildWarningBanner(
                              title:
                                  '$localOpenBilled Active Table Order${localOpenBilled == 1 ? '' : 's'} Still Open',
                              message:
                                  'Server reports 0 open orders, but active/partially paid table order(s) remain on the dashboard. Settle them before closing the day.',
                            ),
                          );
                        }(),
                      ],
                      const SizedBox(height: 14),
                      _buildTotalsSection(totals),
                      const SizedBox(height: 14),
                      _buildPaymentsSection(summary.payments),
                      const SizedBox(height: 14),
                      _buildSalesSection(summary.sales),
                      const SizedBox(height: 14),
                      _buildStockSection(summary.stock),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),
              _buildCloseBar(
                context: context,
                provider: provider,
                totals: totals,
                canClose: canClose,
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildStatusBanner(DaySummaryTotals totals) {
    final bool isClosed = totals.isClosed;
    final bool hasOpen = totals.openOrders > 0;
    final Color accent =
        isClosed
            ? const Color(0xFFB45309)
            : (hasOpen ? const Color(0xFFD97706) : AppColors.success);
    final Color bg =
        isClosed
            ? const Color(0xFFFFFBEB)
            : (hasOpen
                ? const Color(0xFFFFFBEB)
                : AppColors.success.withValues(alpha: 0.08));

    final String title =
        isClosed
            ? 'Day Closed'
            : (hasOpen
                ? '${totals.openOrders} Open Order${totals.openOrders == 1 ? '' : 's'} Pending'
                : 'Ready for Day-End Close');

    String formatIsoDisplay(String raw) {
      final parsed = DateTimeFormatter.parseDateTime(raw);
      if (parsed == null) return raw;
      return DateTimeFormatter.formatDate(parsed);
    }

    String formatIsoDateTimeDisplay(String raw) {
      final parsed = DateTimeFormatter.parseDateTime(raw);
      if (parsed == null) return raw;
      return DateTimeFormatter.formatDateTime(parsed);
    }

    final String subtitle;
    if (isClosed) {
      final by =
          (totals.closedByName != null && totals.closedByName!.isNotEmpty)
              ? ' by ${totals.closedByName}'
              : '';
      final at =
          (totals.closedAt != null && totals.closedAt!.isNotEmpty)
              ? ' on ${formatIsoDateTimeDisplay(totals.closedAt!)}'
              : '';
      subtitle =
          '${totals.outletName.isNotEmpty ? totals.outletName : 'Outlet'} closed$by$at';
    } else if (hasOpen) {
      subtitle =
          'Bill or cancel all ${totals.openOrders} open order(s) before closing the day.';
    } else {
      subtitle =
          'All orders for ${totals.businessDate.isNotEmpty ? formatIsoDisplay(totals.businessDate) : 'today'} are closed.';
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isClosed
                ? Icons.lock_rounded
                : (hasOpen
                    ? Icons.warning_amber_rounded
                    : Icons.check_circle_rounded),
            color: accent,
            size: 22,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWarningBanner({
    required String title,
    required String message,
  }) {
    const accent = Color(0xFFB45309);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.warning_amber_rounded, color: accent, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionCard({
    required String title,
    required IconData icon,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: AppColors.primary),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _buildTotalsSection(DaySummaryTotals totals) {
    final rows = <(String, String, bool)>[
      ('Outlet', totals.outletName.isNotEmpty ? totals.outletName : '-', false),
      ('Bills', '${totals.billCount}', false),
      ('Open Orders', '${totals.openOrders}', totals.openOrders > 0),
      ('Gross Amount', CurrencyConstants.format(totals.grossAmount), false),
      ('Discount', CurrencyConstants.format(totals.discountAmount), false),
      ('Tax', CurrencyConstants.format(totals.taxAmount), false),
      ('Net Amount', CurrencyConstants.format(totals.netAmount), true),
      ('Paid Amount', CurrencyConstants.format(totals.paidAmount), true),
      (
        'Food Cost',
        '${CurrencyConstants.format(totals.foodCost)} (${totals.foodCostPerc.toStringAsFixed(1)}%)',
        false,
      ),
    ];

    return _buildSectionCard(
      title: 'Totals',
      icon: Icons.summarize_rounded,
      child: Column(
        children:
            rows
                .map(
                  (r) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          r.$1,
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        Text(
                          r.$2,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: r.$3 ? FontWeight.w800 : FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
      ),
    );
  }

  Widget _buildPaymentsSection(List<DaySummaryPayment> payments) {
    return _buildSectionCard(
      title: 'Payments Breakdown (${payments.length})',
      icon: Icons.payments_outlined,
      child:
          payments.isEmpty
              ? const Text(
                'No payments recorded.',
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
              )
              : Column(
                children:
                    payments
                        .map(
                          (p) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        p.modeName,
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        '${p.paymentCount} transaction${p.paymentCount == 1 ? '' : 's'}',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Text(
                                  CurrencyConstants.format(p.amount),
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                        .toList(),
              ),
    );
  }

  Widget _buildSalesSection(List<DaySummarySale> sales) {
    return _buildSectionCard(
      title: 'Item Sales (${sales.length})',
      icon: Icons.receipt_long_outlined,
      child:
          sales.isEmpty
              ? const Text(
                'No items sold.',
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
              )
              : Column(
                children:
                    sales.map((s) {
                      final isAddOn = s.isAddOnLine;
                      final displayName =
                          isAddOn && !s.itemName.trim().startsWith('+')
                              ? '+ ${s.itemName}'
                              : s.itemName;
                      final qtyText =
                          s.quantity % 1 == 0
                              ? s.quantity.toInt().toString()
                              : s.quantity.toStringAsFixed(2);
                      return Padding(
                        padding: EdgeInsets.fromLTRB(
                          isAddOn ? 14 : 0,
                          4,
                          0,
                          4,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    displayName,
                                    style: TextStyle(
                                      fontSize: isAddOn ? 12.5 : 13.5,
                                      fontWeight:
                                          isAddOn
                                              ? FontWeight.w500
                                              : FontWeight.w600,
                                      color:
                                          isAddOn
                                              ? AppColors.textSecondary
                                              : AppColors.textPrimary,
                                    ),
                                  ),
                                  if (s.sizeName != null &&
                                      s.sizeName!.isNotEmpty)
                                    Text(
                                      s.sizeName!,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Text(
                              'x$qtyText',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            const SizedBox(width: 14),
                            SizedBox(
                              width: 82,
                              child: Text(
                                CurrencyConstants.format(s.amount),
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: isAddOn ? 12.5 : 13.5,
                                  fontWeight:
                                      isAddOn
                                          ? FontWeight.w500
                                          : FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
              ),
    );
  }

  Widget _buildStockSection(List<DaySummaryStock> stock) {
    return _buildSectionCard(
      title: 'Stock Usage (${stock.length})',
      icon: Icons.inventory_2_outlined,
      child:
          stock.isEmpty
              ? const Text(
                'No stock consumption recorded.',
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
              )
              : Column(
                children:
                    stock
                        .map(
                          (st) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        st.itemName,
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        'Used: ${st.qtyUsed} ${st.uom} · Left: ${st.qtyLeft} ${st.uom}',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Text(
                                  CurrencyConstants.format(st.cost),
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                        .toList(),
              ),
    );
  }

  Widget _buildCloseBar({
    required BuildContext context,
    required DayEndProvider provider,
    required DaySummaryTotals totals,
    required bool canClose,
  }) {
    String? helper;
    if (totals.isClosed) {
      helper = 'This business day is closed.';
    } else if (totals.openOrders > 0) {
      helper =
          'Bill or cancel the open orders first (${totals.openOrders} open)';
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (helper != null) ...[
              Text(
                helper,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color:
                      totals.isClosed
                          ? const Color(0xFFB45309)
                          : AppColors.error,
                ),
              ),
              const SizedBox(height: 8),
            ],
            SizedBox(
              height: 48,
              child: ElevatedButton.icon(
                onPressed:
                    canClose ? () => _confirmAndCloseDay(provider) : null,
                icon:
                    provider.isClosing
                        ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                        : Icon(
                          totals.isClosed
                              ? Icons.lock_rounded
                              : Icons.lock_outline_rounded,
                        ),
                label: Text(
                  totals.isClosed
                      ? 'Day Closed'
                      : (provider.isClosing ? 'Closing Day...' : 'Close Day'),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.error,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: Colors.grey[300],
                  disabledForegroundColor: Colors.grey[600],
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
