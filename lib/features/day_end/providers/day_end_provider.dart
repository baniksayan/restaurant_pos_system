import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';
import 'package:restaurant_pos_system/data/models/day_summary_model.dart';
import 'package:restaurant_pos_system/data/remote/api_service.dart';

class DayEndProvider with ChangeNotifier {
  static const String dayClosedRefusalMessage =
      'The day is closed for this outlet.';

  DaySummaryData? _summary;
  int? _summaryOutletId;
  String _selectedDate = _todayIso();
  bool _isLoading = false;
  bool _isClosing = false;
  String? _errorMessage;
  String? _statusMessage;

  // Cached closed state specifically for today and the active outlet so browsing
  // past closed dates in DayEndView never locks today's live operations.
  bool _isTodayClosed = false;
  int? _todayClosedOutletId;

  DaySummaryData? get summary => _summary;
  bool get isLoading => _isLoading;
  bool get isClosing => _isClosing;
  String? get errorMessage => _errorMessage;
  String? get statusMessage => _statusMessage;
  String get selectedDate => _selectedDate;
  bool get isTodaySelected => _selectedDate == _todayIso();

  bool get isDayClosed {
    final activeOutletId = HiveService.getOutletId();
    if (activeOutletId == null || activeOutletId <= 0) return false;
    return _todayClosedOutletId == activeOutletId && _isTodayClosed;
  }

  static String _todayIso() => DateFormat('yyyy-MM-dd').format(DateTime.now());

  void bindApiCallbacks() {
    ApiService.onDayClosedRefusal = markDayClosedFromRefusal;
  }

  static DayEndProvider? maybeOf(
    BuildContext context, {
    bool listen = false,
  }) {
    try {
      return Provider.of<DayEndProvider>(context, listen: listen);
    } on ProviderNotFoundException {
      return null;
    }
  }

  static bool isDayClosedMessage(String? message) {
    if (message == null) return false;
    final lower = message.trim().toLowerCase();
    return lower.contains('day is closed') ||
        lower.contains('day is already closed');
  }

  Future<void> loadDaySummary({
    String? businessDate,
    bool silent = false,
  }) async {
    final outletId = HiveService.getOutletId();
    if (outletId == null || outletId <= 0) return;

    final targetDate =
        (businessDate != null && businessDate.trim().isNotEmpty)
            ? businessDate.trim()
            : _todayIso();

    if (_summaryOutletId != outletId) {
      _summary = null;
      _summaryOutletId = outletId;
    }
    _selectedDate = targetDate;

    if (!silent) {
      _isLoading = true;
      _errorMessage = null;
      _statusMessage = null;
      notifyListeners();
    }

    try {
      final response = await ApiService.getDaySummary(
        outletId: outletId,
        businessDate: targetDate,
      );

      if (response == null) {
        if (!silent) {
          _errorMessage = 'Could not load day summary right now.';
        }
        return;
      }

      if (!response.isSuccess) {
        final msg = response.message.trim();
        if (!silent) {
          _errorMessage =
              msg.isNotEmpty ? msg : 'Failed to load day summary.';
        }
        if (isDayClosedMessage(msg) && targetDate == _todayIso()) {
          _todayClosedOutletId = outletId;
          _isTodayClosed = true;
          notifyListeners();
        }
        return;
      }

      _errorMessage = null;
      _summary = response.data;
      _summaryOutletId = outletId;

      if (targetDate == _todayIso()) {
        _todayClosedOutletId = outletId;
        _isTodayClosed = response.data?.totals.isClosed ?? false;
      }
      notifyListeners();
    } catch (e) {
      if (!silent) {
        _errorMessage = 'Error loading day summary: $e';
      }
    } finally {
      if (!silent) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<bool> closeDay({String? businessDate}) async {
    final outletId = HiveService.getOutletId();
    if (outletId == null || outletId <= 0) {
      _errorMessage = 'No outlet selected.';
      notifyListeners();
      return false;
    }

    final targetDate =
        (businessDate != null && businessDate.trim().isNotEmpty)
            ? businessDate.trim()
            : _selectedDate;

    _isClosing = true;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();

    try {
      final response = await ApiService.closeDay(
        outletId: outletId,
        businessDate: targetDate,
      );

      if (response != null && response.isSuccess && response.data != null) {
        _summary = response.data;
        _summaryOutletId = outletId;
        final msg = response.message.trim();
        _statusMessage = msg.isNotEmpty ? msg : 'Day closed';
        if (targetDate == _todayIso()) {
          _todayClosedOutletId = outletId;
          _isTodayClosed = response.data!.totals.isClosed;
        }
        return true;
      }

      final msg = (response?.message ?? '').trim();
      _errorMessage =
          msg.isNotEmpty ? msg : 'Could not close the day. Please try again.';
      if (isDayClosedMessage(msg)) {
        if (targetDate == _todayIso()) {
          _todayClosedOutletId = outletId;
          _isTodayClosed = true;
        }
        await loadDaySummary(businessDate: targetDate, silent: true);
      }
      return false;
    } catch (e) {
      _errorMessage = 'Error closing day: $e';
      return false;
    } finally {
      _isClosing = false;
      notifyListeners();
    }
  }

  void markDayClosedFromRefusal(String? message) {
    if (!isDayClosedMessage(message)) return;
    final outletId = HiveService.getOutletId();
    if (outletId == null || outletId <= 0) return;
    final changed =
        _todayClosedOutletId != outletId || !_isTodayClosed;
    _todayClosedOutletId = outletId;
    _isTodayClosed = true;
    if (changed) {
      notifyListeners();
    }
    if (!_isLoading) {
      loadDaySummary(silent: true);
    }
  }

  void reset() {
    _summary = null;
    _summaryOutletId = null;
    _selectedDate = _todayIso();
    _isLoading = false;
    _isClosing = false;
    _errorMessage = null;
    _statusMessage = null;
    _isTodayClosed = false;
    _todayClosedOutletId = null;
    notifyListeners();
  }
}
