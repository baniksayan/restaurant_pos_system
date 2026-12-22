import 'dart:async';
import 'package:flutter/material.dart';
import 'package:restaurant_pos_system/data/models/menu_api_res_model.dart';
import '../models/category_model.dart';
import 'package:restaurant_pos_system/data/remote/api_service.dart';
import 'package:restaurant_pos_system/data/local/hive_service.dart';

class MenuProvider with ChangeNotifier {
  // Menu items from API
  List<Data> _apiMenuItems = [];

  // Menu sections from Order/getMenuSectionWithPagination
  List<MenuSection> _menuSections = [];

  // Derived categories fallback (when tests seed items without loading sections)
  List<CategoryModel> _categories = [];

  // Pagination state from Product/GetPosMenu
  int _currentPage = 1;
  int _totalPageNumber = 1;
  int _totalRecord = 0;
  bool _isLoadingMore = false;
  bool _catalogHasMultiplePages = false;
  bool _lastLoadUsedServerFilters = false;
  Timer? _searchDebounce;

  String _searchQuery = '';
  String _selectedCategory = 'All';
  String _selectedDietaryFilter = 'All'; // 'All', 'Veg', 'Non-Veg'

  // Multi-table state management (cart removed - handled by AnimatedCartProvider)
  final Map<String, String> _tableWiseSearchQuery =
      {}; // Table ID -> Search Query
  final Map<String, String> _tableWiseCategory =
      {}; // Table ID -> Selected Category
  final Map<String, String> _tableWiseDietaryFilter =
      {}; // Table ID -> Dietary Filter ('All', 'Veg', 'Non-Veg')
  String? _currentTableId;

  bool _isLoading = false;
  bool _isCategoriesLoading = false;
  String? _errorMessage;

  // Getters
  List<Data> get apiMenuItems => _apiMenuItems;
  List<MenuSection> get menuSections => _menuSections;
  List<CategoryModel> get categories => _categories;
  bool get hasMenuItems => _apiMenuItems.isNotEmpty;
  bool get hasVegItems =>
      _apiMenuItems.any((item) => item.pureVeg == true) ||
      selectedDietaryFilter == 'Veg';
  bool get isLoadingMore => _isLoadingMore;
  bool get hasMorePages => _currentPage < _totalPageNumber;
  int get currentPage => _currentPage;
  int get totalPageNumber => _totalPageNumber;
  int get totalRecord => _totalRecord;
  String get searchQuery =>
      _currentTableId != null
          ? (_tableWiseSearchQuery[_currentTableId] ?? '')
          : _searchQuery;
  String get selectedCategory =>
      _currentTableId != null
          ? (_tableWiseCategory[_currentTableId] ?? 'All')
          : _selectedCategory;
  String get selectedDietaryFilter {
    final filter =
        _currentTableId != null
            ? (_tableWiseDietaryFilter[_currentTableId] ?? 'All')
            : _selectedDietaryFilter;
    if (filter == 'Veg' && !hasVegItems) {
      return 'All';
    }
    return filter;
  }
  Map<String, int> get cart =>
      const <
        String,
        int
      >{}; // Always empty - cart handled by AnimatedCartProvider
  bool get isLoading => _isLoading;
  bool get isCategoriesLoading => _isCategoriesLoading;
  String? get errorMessage => _errorMessage;

  // Cart functionality removed from MenuProvider - handled by AnimatedCartProvider

  // Table management
  void switchToTable(String? tableId) {
    _currentTableId = tableId;
    notifyListeners();
  }

  void clearTableData(String tableId) {
    _tableWiseSearchQuery.remove(tableId);
    _tableWiseCategory.remove(tableId);
    _tableWiseDietaryFilter.remove(tableId);
    notifyListeners();
  }

  String? get currentTableId => _currentTableId;

  // Get all menu section names (falling back to item categories when sections
  // have not been loaded, e.g. in unit/widget tests).
  List<String> get categoryNames {
    final List<String> names = ['All'];
    if (_menuSections.isNotEmpty) {
      for (final section in _menuSections) {
        if (section.isActive && section.menuSectionName.isNotEmpty) {
          names.add(section.menuSectionName);
        }
      }
    } else {
      for (final category in _categories) {
        if (category.categoryName.isNotEmpty) {
          names.add(category.categoryName);
        }
      }
    }
    return names.toSet().toList();
  }

  List<int>? get _selectedSectionIds {
    if (selectedCategory == 'All' || _menuSections.isEmpty) return null;
    final matched = _menuSections
        .where(
          (s) =>
              s.menuSectionName.toLowerCase() ==
              selectedCategory.toLowerCase(),
        )
        .map((s) => s.menuSectionId)
        .where((id) => id > 0)
        .toList();
    return matched.isNotEmpty ? matched : null;
  }

  // Filtered items based on selected section/category, dietary filter, and search
  List<Data> get filteredItems {
    var filtered = List<Data>.from(_apiMenuItems);

    // Filter by menu section or category
    if (selectedCategory != 'All') {
      filtered =
          filtered.where((item) {
            final sectionName = item.menuSectionName;
            if (sectionName != null &&
                sectionName.isNotEmpty &&
                sectionName.toLowerCase() == selectedCategory.toLowerCase()) {
              return true;
            }
            final itemCategory = item.categoryName;
            if (itemCategory != null &&
                itemCategory.isNotEmpty &&
                itemCategory.toLowerCase() == selectedCategory.toLowerCase()) {
              return true;
            }
            return false;
          }).toList();
    }

    // Filter by dietary preference
    if (selectedDietaryFilter != 'All') {
      final isVegFilter = selectedDietaryFilter == 'Veg';
      filtered =
          filtered
              .where((item) => (item.pureVeg ?? false) == isVegFilter)
              .toList();
    }

    // Filter by search query (use getter to support table-wise search)
    if (searchQuery.isNotEmpty) {
      filtered =
          filtered.where((item) {
            final productName = item.productName ?? '';
            final alias = item.productAlias ?? '';
            final description = item.description ?? '';
            final searchLower = searchQuery.toLowerCase();
            return productName.toLowerCase().contains(searchLower) ||
                alias.toLowerCase().contains(searchLower) ||
                description.toLowerCase().contains(searchLower);
          }).toList();
    }

    return filtered;
  }

  // Load menu sections from Order/getMenuSectionWithPagination (with category fallback)
  Future<void> loadCategories({required int outletId}) async {
    _isCategoriesLoading = true;
    notifyListeners();

    try {
      final token = HiveService.getAuthToken();
      if (token.isNotEmpty) {
        final sections = await ApiService.getMenuSections();
        if (sections.isNotEmpty) {
          _menuSections = sections;
        }
      }

      if (_apiMenuItems.isNotEmpty) {
        final Set<String> uniqueCategories = {};
        final List<CategoryModel> tempCategories = [];

        for (final item in _apiMenuItems) {
          final sectionOrCategory =
              (item.menuSectionName != null && item.menuSectionName!.isNotEmpty)
                  ? item.menuSectionName!
                  : (item.categoryName ?? '');
          final categoryId =
              item.categoryId ?? item.meuSectionId?.toString() ?? '';

          if (sectionOrCategory.isNotEmpty &&
              !uniqueCategories.contains(sectionOrCategory)) {
            uniqueCategories.add(sectionOrCategory);
            tempCategories.add(
              CategoryModel(
                categoryId: categoryId,
                categoryName: sectionOrCategory,
              ),
            );
          }
        }

        _categories = tempCategories;

        final currentCategoryNames = categoryNames;
        if (selectedCategory != 'All' &&
            !currentCategoryNames.contains(selectedCategory)) {
          selectCategory('All');
        }
      }
    } catch (e) {
      _errorMessage = 'Error loading categories: $e';
    } finally {
      _isCategoriesLoading = false;
      notifyListeners();
    }
  }

  // Load menu items from Product/GetPosMenu with token guard and paging
  Future<void> loadMenuItems({
    required int outletId,
    int pagenumber = 1,
    bool append = false,
    bool useActiveFilters = false,
  }) async {
    final targetOutletId = outletId > 0
        ? outletId
        : (HiveService.getSelectedLocationId() ?? HiveService.getOutletId() ?? 0);

    if (targetOutletId <= 0) {
      debugPrint(
        'Invalid outlet ID ($targetOutletId) - skipping menu load in MenuProvider',
      );
      _apiMenuItems = [];
      _errorMessage = 'Invalid outlet ID. Cannot load menu items.';
      _isLoading = false;
      _isLoadingMore = false;
      notifyListeners();
      return;
    }

    HiveService.setOutletId(targetOutletId);
    HiveService.setSelectedLocationId(targetOutletId);

    final token = HiveService.getAuthToken();
    if (token.isEmpty) {
      debugPrint(
        'No auth token available - skipping menu load in MenuProvider',
      );
      _apiMenuItems = [];
      _errorMessage = null;
      _isLoading = false;
      _isLoadingMore = false;
      notifyListeners();
      return;
    }

    if (append) {
      if (_isLoadingMore || _isLoading) return;
      _isLoadingMore = true;
    } else {
      _isLoading = true;
      _errorMessage = null;
    }
    notifyListeners();

    try {
      final response = await ApiService.getPosMenu(
        outletId: targetOutletId,
        menuSectionIds: useActiveFilters ? _selectedSectionIds : null,
        searchName: useActiveFilters ? searchQuery.trim() : '',
        loadOnlyVeg: useActiveFilters && selectedDietaryFilter == 'Veg',
        pageSize: 100,
        pagenumber: pagenumber,
      );

      if (response != null) {
        final isSuccess = response['isSuccess'] == true;
        final message = response['message']?.toString() ?? '';
        if (isSuccess) {
          final dataMap = response['data'];
          final List<dynamic> rawItems =
              (dataMap is Map && dataMap['items'] is List)
                  ? (dataMap['items'] as List)
                  : const [];
          final paginationMap =
              (dataMap is Map && dataMap['pagination'] is Map)
                  ? Map<String, dynamic>.from(dataMap['pagination'] as Map)
                  : null;
          final pagination =
              paginationMap != null
                  ? PosMenuPagination.fromJson(paginationMap)
                  : const PosMenuPagination();

          final uniqueItems = <String, Data>{};
          if (append) {
            for (final existing in _apiMenuItems) {
              if (existing.productId != null) {
                uniqueItems[existing.productId!] = existing;
              }
            }
          }
          for (final raw in rawItems) {
            if (raw is Map) {
              final parsed = Data.fromPosMenuJson(
                Map<String, dynamic>.from(raw),
              );
              if (parsed.productId != null && parsed.productId!.isNotEmpty) {
                uniqueItems[parsed.productId!] = parsed;
              }
            }
          }

          _apiMenuItems = uniqueItems.values.toList();
          _lastLoadUsedServerFilters = useActiveFilters;
          _currentPage =
              pagination.pagenumber > 0 ? pagination.pagenumber : pagenumber;
          _totalPageNumber =
              pagination.totalPageNumber > 0 ? pagination.totalPageNumber : 1;
          if (!useActiveFilters && _totalPageNumber > 1) {
            _catalogHasMultiplePages = true;
          }
          _totalRecord =
              pagination.totalRecord > 0
                  ? pagination.totalRecord
                  : _apiMenuItems.length;
        } else if (message.trim().toLowerCase() == 'no data') {
          if (!append) {
            _apiMenuItems = [];
            _currentPage = 1;
            _totalPageNumber = 1;
            _totalRecord = 0;
          }
        } else {
          _errorMessage =
              message.isNotEmpty ? message : 'Failed to load menu items';
        }
      } else {
        if (!append) {
          _errorMessage = 'No response from server';
        }
      }
    } catch (e) {
      _errorMessage = 'Error loading menu items: $e';
    } finally {
      _isLoading = false;
      _isLoadingMore = false;
      notifyListeners();
    }
  }

  Future<void> loadMoreMenuItems({required int outletId}) async {
    if (!hasMorePages || _isLoadingMore || _isLoading) return;
    final hasActiveFilter =
        selectedCategory != 'All' ||
        selectedDietaryFilter != 'All' ||
        searchQuery.trim().isNotEmpty;
    await loadMenuItems(
      outletId: outletId,
      pagenumber: _currentPage + 1,
      append: true,
      useActiveFilters: _lastLoadUsedServerFilters || hasActiveFilter,
    );
  }

  int? _currentOutletId;
  int? get currentOutletId => _currentOutletId;

  // Load menu items first, then extract categories
  Future<void> loadMenuData({
    required int outletId,
    bool forceRefresh = false,
  }) async {
    final targetOutletId = outletId > 0
        ? outletId
        : (HiveService.getSelectedLocationId() ?? HiveService.getOutletId() ?? 0);

    if (targetOutletId <= 0) return;

    final isDifferentOutlet =
        _currentOutletId != null && _currentOutletId != targetOutletId;

    if (!forceRefresh &&
        !isDifferentOutlet &&
        _currentOutletId == targetOutletId &&
        _apiMenuItems.isNotEmpty) {
      debugPrint(
        '[MenuProvider] Menu already loaded for outletId: $targetOutletId, preserving menu',
      );
      return;
    }

    if (isDifferentOutlet || forceRefresh) {
      // Clear previous location's menu data immediately so stale data is never shown
      _apiMenuItems = [];
      _categories = [];
      if (isDifferentOutlet) {
        _menuSections = [];
      }
      _currentPage = 1;
      _totalPageNumber = 1;
      _totalRecord = 0;
      _catalogHasMultiplePages = false;
      _lastLoadUsedServerFilters = false;
      _selectedCategory = 'All';
      _selectedDietaryFilter = 'All';
      _searchQuery = '';
      _tableWiseCategory.clear();
      _tableWiseDietaryFilter.clear();
      _tableWiseSearchQuery.clear();
      _isLoading = true;
      _errorMessage = null;
      notifyListeners();
    }

    _currentOutletId = targetOutletId;
    await Future.wait([
      loadCategories(outletId: targetOutletId),
      loadMenuItems(outletId: targetOutletId),
    ]);
  }

  void _scheduleFilteredRefreshIfPaginated() {
    final outletId = _currentOutletId;
    if (outletId == null || outletId <= 0) return;
    if (!_catalogHasMultiplePages &&
        !_lastLoadUsedServerFilters &&
        _totalPageNumber <= 1) {
      return;
    }
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      final hasActiveFilter =
          selectedCategory != 'All' ||
          selectedDietaryFilter != 'All' ||
          searchQuery.trim().isNotEmpty;
      loadMenuItems(
        outletId: outletId,
        pagenumber: 1,
        useActiveFilters: hasActiveFilter,
      );
    });
  }

  // Update search query
  void updateSearchQuery(String query) {
    if (_currentTableId != null) {
      _tableWiseSearchQuery[_currentTableId!] = query;
    } else {
      _searchQuery = query;
    }
    notifyListeners();
    _scheduleFilteredRefreshIfPaginated();
  }

  // Select category
  void selectCategory(String category) {
    if (_currentTableId != null) {
      _tableWiseCategory[_currentTableId!] = category;
    } else {
      _selectedCategory = category;
    }
    notifyListeners();
    _scheduleFilteredRefreshIfPaginated();
  }

  // Select dietary filter
  void selectDietaryFilter(String filter) {
    if (_currentTableId != null) {
      _tableWiseDietaryFilter[_currentTableId!] = filter;
    } else {
      _selectedDietaryFilter = filter;
    }
    notifyListeners();
    _scheduleFilteredRefreshIfPaginated();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    super.dispose();
  }

  // Cart operations - REMOVED: No longer track cart quantities in MenuProvider
  // The AnimatedCartProvider handles all cart functionality
  void addToCart(String itemId) {
    // No-op: Cart functionality moved to AnimatedCartProvider
    // This method kept for compatibility but does nothing
  }

  void removeFromCart(String itemId) {
    // No-op: Cart functionality moved to AnimatedCartProvider
    // This method kept for compatibility but does nothing
  }

  int getCartQuantity(String itemId) {
    // Always return 0 to prevent auto-selection in menu
    return 0;
  }

  int get totalCartItems {
    // Always return 0 since we're not tracking cart in MenuProvider anymore
    return 0;
  }

  double calculateTotal() {
    // Always return 0 since we're not tracking cart in MenuProvider anymore
    return 0.0;
  }

  void clearCart() {
    // No-op: Cart functionality moved to AnimatedCartProvider
  }

  // Helper to look up product image URL by productId
  String? getImageUrlForProduct(String productId) {
    if (_apiMenuItems.isEmpty || productId.isEmpty) return null;
    for (final item in _apiMenuItems) {
      if (item.productId == productId) {
        final url = item.imageThumbUrl ?? item.imageUrl;
        if (url != null && url.isNotEmpty) {
          return url;
        }
      }
    }
    return null;
  }

  // Clear error message
  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  /// Wipes all in-memory menu and category data. Called on logout so a
  /// subsequent login with different company credentials starts fresh.
  void clearMenuData() {
    _searchDebounce?.cancel();
    _apiMenuItems = [];
    _menuSections = [];
    _categories = [];
    _currentPage = 1;
    _totalPageNumber = 1;
    _totalRecord = 0;
    _catalogHasMultiplePages = false;
    _lastLoadUsedServerFilters = false;
    _currentOutletId = null;
    _searchQuery = '';
    _selectedCategory = 'All';
    _selectedDietaryFilter = 'All';
    _tableWiseSearchQuery.clear();
    _tableWiseCategory.clear();
    _tableWiseDietaryFilter.clear();
    _currentTableId = null;
    _errorMessage = null;
    notifyListeners();
  }

  void reset() => clearMenuData();

  @visibleForTesting
  void setMenuItemsForTesting(List<Data> items) {
    _apiMenuItems = items;
    final Set<String> uniqueCategories = {};
    final List<CategoryModel> tempCategories = [];
    for (final item in _apiMenuItems) {
      final categoryName = item.categoryName;
      final categoryId = item.categoryId;
      if (categoryName != null &&
          categoryName.isNotEmpty &&
          categoryId != null &&
          !uniqueCategories.contains(categoryName)) {
        uniqueCategories.add(categoryName);
        tempCategories.add(
          CategoryModel(categoryId: categoryId, categoryName: categoryName),
        );
      }
    }
    _categories = tempCategories;
    notifyListeners();
  }
}
