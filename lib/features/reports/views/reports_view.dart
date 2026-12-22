import 'dart:io';
import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/core/utils/date_time_formatter.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/data/remote/api_service.dart';
import 'package:restaurant_pos_system/features/dashboard/providers/table_provider.dart';
import '../services/reports_csv_service.dart';
import '../services/reports_pdf_service.dart';
import 'package:restaurant_pos_system/core/constants/app_strings.dart';
import 'package:restaurant_pos_system/core/utils/snackbar_helper.dart';

class ReportsView extends StatefulWidget {
  const ReportsView({super.key});

  @override
  State<ReportsView> createState() => _ReportsViewState();
}

class _ReportsViewState extends State<ReportsView>
    with TickerProviderStateMixin {
  String _selectedTimeFrame = 'Last 7 Days';
  String _revenueViewType = 'Daily';
  int _selectedDayIndex = -1;

  bool _isLoadingReport = false;
  List<Map<String, dynamic>> _reportOrders = [];
  List<Map<String, dynamic>> _headOrders = [];
  int _tableCount = 0;

  final List<String> _timeFrames = [
    'Today',
    'Last 7 Days',
    'Last 30 Days',
    'This Month',
    'Last 3 Months',
  ];

  late AnimationController _animationController;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );
    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.easeInOut),
    );
    _animationController.forward();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadReportsData());
  }

  ({DateTime from, DateTime to}) _resolveDateRange() {
    final now = DateTime.now();
    final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59);
    switch (_selectedTimeFrame) {
      case 'Today':
        return (from: DateTime(now.year, now.month, now.day), to: todayEnd);
      case 'Last 7 Days':
        final d = now.subtract(const Duration(days: 6));
        return (from: DateTime(d.year, d.month, d.day), to: todayEnd);
      case 'Last 30 Days':
        final d = now.subtract(const Duration(days: 29));
        return (from: DateTime(d.year, d.month, d.day), to: todayEnd);
      case 'This Month':
        return (from: DateTime(now.year, now.month, 1), to: todayEnd);
      case 'Last 3 Months':
        return (
          from: DateTime(now.year, now.month - 3, now.day),
          to: todayEnd,
        );
      default:
        final d = now.subtract(const Duration(days: 6));
        return (from: DateTime(d.year, d.month, d.day), to: todayEnd);
    }
  }

  Future<void> _loadReportsData() async {
    final outletId = HiveService.getOutletId();
    if (outletId == null || outletId <= 0) return;

    try {
      _tableCount =
          Provider.of<TableProvider>(context, listen: false).tables.length;
    } catch (_) {}

    if (mounted) setState(() => _isLoadingReport = true);

    try {
      final range = _resolveDateRange();
      final results = await Future.wait([
        ApiService.getOrderReportByDate(
          outletId: outletId,
          fromDate: range.from,
          toDate: range.to,
        ),
        ApiService.getOrderHeadList(
          outletId: outletId,
          from: range.from,
          to: range.to,
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _reportOrders = results[0] ?? [];
        _headOrders = results[1] ?? [];
      });
    } catch (_) {
    } finally {
      if (mounted) setState(() => _isLoadingReport = false);
    }
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[50],
      body: SafeArea(
        child: FadeTransition(
          opacity: _fadeAnimation,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildHeader(),
                const SizedBox(height: 20),
                _buildKPICards(),
                const SizedBox(height: 16),
                _buildSecondRowKPICards(),
                const SizedBox(height: 20),
                _buildRevenueChart(),
                const SizedBox(height: 20),
                _buildInsightsSection(),
                const SizedBox(height: 20),
                _buildOrderCustomerStats(),
                const SizedBox(height: 20),
                _buildOrderChannels(),
                const SizedBox(height: 20),
                _buildExportSection(),
                const SizedBox(height: 100), // Extra space for navigation bar
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      AppColors.primary,
                      AppColors.primary.withValues(alpha: 0.7),
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.analytics_outlined,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(width: 16),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Analytics & Reports',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      'Business Performance Dashboard',
                      style: TextStyle(
                        fontSize: 14,
                        color: Colors.grey,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              if (_isLoadingReport)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                IconButton(
                  tooltip: 'Refresh report',
                  onPressed: _loadReportsData,
                  icon: const Icon(Icons.refresh_rounded),
                ),
            ],
          ),
          const SizedBox(height: 20),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.grey[50],
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey[200]!, width: 1),
            ),
            child: Theme(
              data: Theme.of(context).copyWith(canvasColor: Colors.white),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: _selectedTimeFrame,
                  isExpanded: true,
                  hint: Text(AppStrings.reports.selectTimePeriod),
                  icon: Icon(
                    Icons.keyboard_arrow_down,
                    color: Colors.grey[600],
                  ),
                  style: const TextStyle(
                    fontSize: 14,
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w500,
                  ),
                  dropdownColor: Colors.white,
                  elevation: 8,
                  borderRadius: BorderRadius.circular(12),
                  items:
                      _timeFrames.map((String timeFrame) {
                        return DropdownMenuItem<String>(
                          value: timeFrame,
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              timeFrame,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                  onChanged: (String? newValue) {
                    if (newValue != null) {
                      setState(() {
                        _selectedTimeFrame = newValue;
                        _selectedDayIndex = -1; // Reset day selection
                      });
                      _animateDataChange();
                      _loadReportsData();
                    }
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildKPICards() {
    final data = _getKPIData();
    return Row(
      children: [
        Expanded(
          child: _buildKPICard(
            title: AppStrings.reports.totalRevenue,
            value: data['revenue']!,
            change: data['revenueChange']!,
            changeColor:
                data['revenueChange']!.contains('+')
                    ? Colors.green
                    : Colors.red,
            icon: Icons.trending_up_outlined,
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: _buildKPICard(
            title: AppStrings.reports.totalOrders,
            value: data['orders']!,
            change: data['ordersChange']!,
            changeColor:
                data['ordersChange']!.contains('+') ? Colors.green : Colors.red,
            icon: Icons.shopping_cart_outlined,
          ),
        ),
      ],
    );
  }

  Widget _buildSecondRowKPICards() {
    final data = _getKPIData();
    return Row(
      children: [
        Expanded(
          child: _buildKPICard(
            title: AppStrings.reports.avgOrderValue,
            value: data['avgOrder']!,
            change: data['avgOrderChange']!,
            changeColor:
                data['avgOrderChange']!.contains('+')
                    ? Colors.green
                    : Colors.red,
            icon: Icons.receipt_long_outlined,
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: _buildKPICard(
            title: AppStrings.reports.tableTurnoverRate,
            value: data['turnover']!,
            change: data['turnoverChange']!,
            changeColor:
                data['turnoverChange']!.contains('+')
                    ? Colors.green
                    : Colors.red,
            icon: Icons.table_restaurant_outlined,
          ),
        ),
      ],
    );
  }

  Widget _buildKPICard({
    required String title,
    required String value,
    required String change,
    required Color changeColor,
    required IconData icon,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 13,
              color: Colors.grey[600],
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            value,
            style: const TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: changeColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              change,
              style: TextStyle(
                fontSize: 12,
                color: changeColor,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRevenueChart() {
    final chartData = _getChartData();
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Revenue Trend',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 16),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildRevenueViewButton('Daily'),
                const SizedBox(width: 8),
                _buildRevenueViewButton('Weekly'),
                const SizedBox(width: 8),
                _buildRevenueViewButton('Monthly'),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Revenues',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                chartData['totalRevenue']!,
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '$_selectedTimeFrame ${chartData['change']!}',
                style: TextStyle(
                  fontSize: 13,
                  color:
                      chartData['change']!.contains('+')
                          ? Colors.green
                          : Colors.red,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          SizedBox(height: 220, child: LineChart(_buildLineChartData())),
        ],
      ),
    );
  }

  Widget _buildRevenueViewButton(String title) {
    final isSelected = _revenueViewType == title;
    return GestureDetector(
      onTap: () {
        setState(() {
          _revenueViewType = title;
        });
        _animateDataChange();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primary : Colors.grey[100],
          borderRadius: BorderRadius.circular(25),
          boxShadow:
              isSelected
                  ? [
                    BoxShadow(
                      color: AppColors.primary.withValues(alpha: 0.3),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                  : null,
        ),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: isSelected ? Colors.white : Colors.grey[700],
          ),
        ),
      ),
    );
  }

  LineChartData _buildLineChartData() {
    final spots = _getRevenueSpots();
    return LineChartData(
      gridData: FlGridData(
        show: true,
        drawVerticalLine: false,
        horizontalInterval: _getChartInterval(),
        getDrawingHorizontalLine: (value) {
          return FlLine(color: Colors.grey[200]!, strokeWidth: 1);
        },
      ),
      titlesData: FlTitlesData(
        show: true,
        rightTitles: const AxisTitles(
          sideTitles: SideTitles(showTitles: false),
        ),
        topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        bottomTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 35,
            interval: 1,
            getTitlesWidget: (double value, TitleMeta meta) {
              final labels = _getChartLabels();
              if (value.toInt() >= 0 && value.toInt() < labels.length) {
                return Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    labels[value.toInt()],
                    style: const TextStyle(
                      color: Colors.grey,
                      fontWeight: FontWeight.w500,
                      fontSize: 11,
                    ),
                  ),
                );
              }
              return const Text('');
            },
          ),
        ),
        leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
      ),
      borderData: FlBorderData(show: false),
      minX: 0,
      maxX: (spots.length - 1).toDouble(),
      minY: 0,
      maxY: _getMaxY(),
      lineBarsData: [
        LineChartBarData(
          spots: spots,
          isCurved: true,
          color: AppColors.primary,
          barWidth: 3,
          isStrokeCapRound: true,
          dotData: FlDotData(
            show: true,
            getDotPainter: (spot, percent, barData, index) {
              return FlDotCirclePainter(
                radius: 5,
                color: AppColors.primary,
                strokeWidth: 3,
                strokeColor: Colors.white,
              );
            },
          ),
          belowBarData: BarAreaData(
            show: true,
            gradient: LinearGradient(
              colors: [
                AppColors.primary.withValues(alpha: 0.2),
                AppColors.primary.withValues(alpha: 0.05),
              ],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
        ),
      ],
      lineTouchData: LineTouchData(
        enabled: true,
        touchTooltipData: LineTouchTooltipData(
          getTooltipColor:
              (touchedSpot) => AppColors.primary.withValues(alpha: 0.9),
          getTooltipItems: (List<LineBarSpot> touchedBarSpots) {
            return touchedBarSpots.map((barSpot) {
              return LineTooltipItem(
                NumberFormat('#,##,###').format(barSpot.y.toInt()),
                const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              );
            }).toList();
          },
        ),
      ),
    );
  }

  Widget _buildInsightsSection() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Insights',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.asset(
              'assets/images/analytics/food/grilled-burger-french-fries-food-generative-ai.jpg',
              height: 200,
              width: double.infinity,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) {
                return Container(
                  height: 200,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Colors.grey[200]!, Colors.grey[100]!],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.fastfood_outlined,
                        size: 48,
                        color: Colors.grey[400],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Food Analytics',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: Colors.grey[600],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderCustomerStats() {
    final orderData = _getOrderStatsData();
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Order & Customer Stats',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 20),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Daily Orders',
                style: TextStyle(
                  fontSize: 14,
                  color: Colors.grey,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                orderData['dailyOrders']!,
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '$_selectedTimeFrame ${orderData['change']!}',
                style: TextStyle(
                  fontSize: 12,
                  color:
                      orderData['change']!.contains('+')
                          ? Colors.green
                          : Colors.red,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                height: 120,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: List.generate(7, (index) {
                    final heights = _getDayHeights();
                    final days = [
                      'Mon',
                      'Tue',
                      'Wed',
                      'Thu',
                      'Fri',
                      'Sat',
                      'Sun',
                    ];
                    final isSelected = _selectedDayIndex == index;

                    return Expanded(
                      child: GestureDetector(
                        onTap: () {
                          setState(() {
                            _selectedDayIndex = isSelected ? -1 : index;
                          });
                          _animateDataChange();
                        },
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 300),
                                height: heights[index],
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors:
                                        isSelected
                                            ? [
                                              AppColors.primary,
                                              AppColors.primary.withValues(
                                                alpha: 0.7,
                                              ),
                                            ]
                                            : [
                                              AppColors.primary.withValues(
                                                alpha: 0.3,
                                              ),
                                              AppColors.primary.withValues(
                                                alpha: 0.1,
                                              ),
                                            ],
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                  ),
                                  borderRadius: BorderRadius.circular(6),
                                  boxShadow:
                                      isSelected
                                          ? [
                                            BoxShadow(
                                              color: AppColors.primary
                                                  .withValues(alpha: 0.3),
                                              blurRadius: 8,
                                              offset: const Offset(0, 2),
                                            ),
                                          ]
                                          : null,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                days[index],
                                style: TextStyle(
                                  fontSize: 11,
                                  color:
                                      isSelected
                                          ? AppColors.primary
                                          : Colors.grey,
                                  fontWeight:
                                      isSelected
                                          ? FontWeight.bold
                                          : FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOrderChannels() {
    final channelData = _getChannelData();
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Order Channels',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 20),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                channelData['percentage']!,
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'This Month ${channelData['change']!}',
                style: TextStyle(
                  fontSize: 12,
                  color:
                      channelData['change']!.contains('+')
                          ? Colors.green
                          : Colors.red,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 24),
              _buildChannelItem(
                'Dine-in',
                channelData['dineIn']!,
                AppColors.primary,
              ),
              const SizedBox(height: 12),
              _buildChannelItem(
                'Phone Order',
                channelData['phone']!,
                Colors.orange,
              ),
              const SizedBox(height: 12),
              _buildChannelItem(
                'Takeaway',
                channelData['takeaway']!,
                Colors.green,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildChannelItem(String title, double percentage, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            Text(
              '${percentage.toStringAsFixed(0)}%',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.grey[600],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          height: 8,
          decoration: BoxDecoration(
            color: Colors.grey[100],
            borderRadius: BorderRadius.circular(4),
          ),
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: percentage / 100,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 500),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildExportSection() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ElevatedButton(
        onPressed: _showExportDialog,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 18),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          elevation: 2,
        ),
        child: const Text(
          'Export Report (PDF/CSV)',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  double _asDouble(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0.0;
  }

  DateTime? _parseReportOrderDate(Map<String, dynamic> row) {
    return DateTimeFormatter.parseDateTime(row['orderDate']) ??
        DateTimeFormatter.parseDateTime(row['orderDateString']);
  }

  List<double> _weekdayOrderCounts() {
    final counts = List<double>.filled(7, 0);
    for (final row in _reportOrders) {
      final dt = _parseReportOrderDate(row);
      if (dt != null) {
        counts[dt.weekday - 1] += 1;
      }
    }
    return counts;
  }

  List<double> _weekdayRevenues() {
    final sums = List<double>.filled(7, 0);
    for (final row in _reportOrders) {
      final dt = _parseReportOrderDate(row);
      if (dt != null) {
        sums[dt.weekday - 1] += _asDouble(row['orderTotalInclTax']);
      }
    }
    return sums;
  }

  // Live API Data Methods (Order/GetOrderReportByDate + Order/getOrderHeadList)
  Map<String, String> _getKPIData() {
    final totalOrders = _reportOrders.length;
    final totalRevenue = _reportOrders.fold<double>(
      0.0,
      (sum, row) => sum + _asDouble(row['orderTotalInclTax']),
    );
    final avgOrder = totalOrders > 0 ? totalRevenue / totalOrders : 0.0;
    final paidOrders =
        _reportOrders.where((r) => r['isPaid'] == 1 || r['isPaid'] == true).length;
    final billedOrders =
        _reportOrders.where((r) => r['isBilled'] == true).length;
    final turnover =
        _tableCount > 0
            ? '${(totalOrders / _tableCount).toStringAsFixed(1)}x'
            : 'N/A';

    return {
      'revenue': totalRevenue.round().toCurrencyInt(),
      'revenueChange': '+$paidOrders paid',
      'orders': NumberFormat('#,###').format(totalOrders),
      'ordersChange': '+$billedOrders billed',
      'avgOrder': avgOrder.toCurrencyWithoutSymbol(),
      'avgOrderChange': _reportOrders.isEmpty ? '0 orders' : '+avg',
      'turnover': turnover,
      'turnoverChange': _tableCount > 0 ? '+$_tableCount tables' : 'N/A',
    };
  }

  Map<String, String> _getChartData() {
    final totalRevenue = _reportOrders.fold<double>(
      0.0,
      (sum, row) => sum + _asDouble(row['orderTotalInclTax']),
    );
    final paidCount =
        _reportOrders.where((r) => r['isPaid'] == 1 || r['isPaid'] == true).length;
    return {
      'totalRevenue': totalRevenue.round().toCurrencyInt(),
      'change': '+$paidCount paid',
    };
  }

  List<FlSpot> _getRevenueSpots() {
    if (_revenueViewType == 'Weekly') {
      final weeks = List<double>.filled(4, 0);
      final now = DateTime.now();
      for (final row in _reportOrders) {
        final dt = _parseReportOrderDate(row);
        if (dt == null) continue;
        final weeksAgo = now.difference(dt).inDays ~/ 7;
        final bucket = (3 - weeksAgo).clamp(0, 3);
        weeks[bucket] += _asDouble(row['orderTotalInclTax']);
      }
      return List.generate(4, (i) => FlSpot(i.toDouble(), weeks[i]));
    }

    if (_revenueViewType == 'Monthly') {
      final months = List<double>.filled(6, 0);
      final now = DateTime.now();
      for (final row in _reportOrders) {
        final dt = _parseReportOrderDate(row);
        if (dt == null) continue;
        final monthDiff = (now.year - dt.year) * 12 + (now.month - dt.month);
        if (monthDiff >= 0 && monthDiff < 6) {
          months[5 - monthDiff] += _asDouble(row['orderTotalInclTax']);
        }
      }
      return List.generate(6, (i) => FlSpot(i.toDouble(), months[i]));
    }

    final sums = _weekdayRevenues();
    return List.generate(7, (i) => FlSpot(i.toDouble(), sums[i]));
  }

  List<String> _getChartLabels() {
    switch (_revenueViewType) {
      case 'Weekly':
        return ['Week 1', 'Week 2', 'Week 3', 'Week 4'];
      case 'Monthly':
        final now = DateTime.now();
        return List.generate(6, (i) {
          final m = DateTime(now.year, now.month - (5 - i), 1);
          return DateFormat('MMM').format(m);
        });
      case 'Daily':
      default:
        return ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    }
  }

  double _getMaxY() {
    final spots = _getRevenueSpots();
    double maxVal = 0;
    for (final s in spots) {
      if (s.y > maxVal) maxVal = s.y;
    }
    if (maxVal <= 0) return 1000;
    return ((maxVal * 1.25) / 100).ceil() * 100;
  }

  double _getChartInterval() {
    final maxY = _getMaxY();
    final step = maxY / 5;
    return step > 0 ? step : 200;
  }

  Map<String, String> _getOrderStatsData() {
    final counts = _weekdayOrderCounts();
    if (_selectedDayIndex >= 0 && _selectedDayIndex < counts.length) {
      final dayCount = counts[_selectedDayIndex].round();
      return {'dailyOrders': '$dayCount', 'change': '+day'};
    }

    return {
      'dailyOrders': '${_reportOrders.length}',
      'change': '+${_reportOrders.length} total',
    };
  }

  List<double> _getDayHeights() {
    final counts = _weekdayOrderCounts();
    final maxCount = counts.fold<double>(0, (m, v) => v > m ? v : m);
    if (maxCount <= 0) {
      return List<double>.filled(7, 12.0);
    }
    return counts.map((c) => 12.0 + (c / maxCount) * 78.0).toList();
  }

  Map<String, dynamic> _getChannelData() {
    if (_headOrders.isEmpty) {
      return {
        'percentage': '0%',
        'change': '+0 orders',
        'dineIn': 0.0,
        'phone': 0.0,
        'takeaway': 0.0,
      };
    }

    int dineIn = 0;
    int phone = 0;
    int takeaway = 0;
    for (final row in _headOrders) {
      final ct = (row['channelType'] ?? '').toString().trim().toLowerCase();
      if (ct.contains('phone')) {
        phone++;
      } else if (ct == 'table' || ct.contains('dine') || ct.isEmpty) {
        dineIn++;
      } else {
        takeaway++;
      }
    }
    final total = dineIn + phone + takeaway;
    if (total <= 0) {
      return {
        'percentage': '0%',
        'change': '+0 orders',
        'dineIn': 0.0,
        'phone': 0.0,
        'takeaway': 0.0,
      };
    }

    return {
      'percentage': '100%',
      'change': '+$total orders',
      'dineIn': (dineIn * 100.0) / total,
      'phone': (phone * 100.0) / total,
      'takeaway': (takeaway * 100.0) / total,
    };
  }

  void _animateDataChange() {
    _animationController.reset();
    _animationController.forward();
  }

  void _showExportDialog() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.file_download_outlined,
                    color: AppColors.primary,
                    size: 32,
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Export Report',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Choose your preferred export format:',
                  style: TextStyle(fontSize: 14, color: Colors.grey),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () {
                          Navigator.of(context).pop();
                          _exportReport('PDF');
                        },
                        icon: const Icon(Icons.picture_as_pdf),
                        label: Text(AppStrings.reports.pdfLabel),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.red,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () {
                          Navigator.of(context).pop();
                          _exportReport('CSV');
                        },
                        icon: const Icon(Icons.table_chart),
                        label: Text(AppStrings.reports.csvLabel),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.green,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    child: const Text(AppStrings.cancel),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // void _exportReport(String format) {
  //   ScaffoldMessenger.of(context).showSnackBar(
  //     SnackBar(
  //       content: Row(
  //         children: [
  //           Icon(Icons.check_circle_outline, color: Colors.white),
  //           const SizedBox(width: 12),
  //           Expanded(child: Text('Report exported as $format successfully!')),
  //         ],
  //       ),
  //       backgroundColor: Colors.green,
  //       behavior: SnackBarBehavior.floating,
  //       shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
  //     ),
  //   );
  // }
  void _exportReport(String format) async {
    // Show loading indicator
    showDialog(
      context: context,
      barrierDismissible: false,
      builder:
          (context) => Dialog(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(width: 16),
                  Text(AppStrings.reports.generatingReport),
                ],
              ),
            ),
          ),
    );

    try {
      final kpiData = _getKPIData();
      final chartData = _getChartData();
      final orderStats = _getOrderStatsData();
      final channelData = _getChannelData();

      File? file;
      if (format == 'PDF') {
        file = await ReportsPdfService.generateAnalyticsReport(
          timeFrame: _selectedTimeFrame,
          kpiData: kpiData,
          chartData: chartData,
          orderStats: orderStats,
          channelData: channelData,
        );
      } else if (format == 'CSV') {
        file = await ReportsCsvService.generateAnalyticsReport(
          timeFrame: _selectedTimeFrame,
          kpiData: kpiData,
          chartData: chartData,
          orderStats: orderStats,
          channelData: channelData,
        );
      }

      if (!mounted) return;
      Navigator.of(context).pop(); // Close loading dialog

      if (file != null) {
        // Removed green SnackBar per request: report generation success message
      } else {
        if (!mounted) return;
        AppSnackBar.showError(context, 'Failed to generate $format report');
      }
    } catch (e) {
      if (mounted) {
        Navigator.of(context).pop(); // Close loading dialog
        AppSnackBar.showError(context, 'Error: ${e.toString()}');
      }
    }
  }
}
