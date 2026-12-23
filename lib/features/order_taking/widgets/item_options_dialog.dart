import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:restaurant_pos_system/core/constants/app_colors.dart';
import 'package:restaurant_pos_system/core/constants/currency_constants.dart';
import 'package:restaurant_pos_system/core/utils/no_emoji_formatter.dart';
import 'package:restaurant_pos_system/data/models/menu_api_res_model.dart';
import 'package:restaurant_pos_system/data/remote/api_service.dart';
import 'package:restaurant_pos_system/features/order_taking/providers/animated_cart_provider.dart';
import 'package:restaurant_pos_system/shared/widgets/badges/veg_non_veg_indicator.dart';
import 'package:restaurant_pos_system/shared/widgets/layout/skeleton_loader.dart';

class ItemOptionsResult {
  final String itemId;
  final String displayName;
  final int sizeId;
  final String? sizeName;
  final double servingPrice;
  final List<CartAddOnSelection> addOns;
  final int quantity;
  final String note;
  final String? uom;

  const ItemOptionsResult({
    required this.itemId,
    required this.displayName,
    required this.sizeId,
    this.sizeName,
    required this.servingPrice,
    required this.addOns,
    required this.quantity,
    required this.note,
    this.uom,
  });
}

/// Zomato-style customisation sheet/modal backed by `Product/GetPosItemOptions`.
/// Lets the operator choose a dish serving (`sizeId`), enforce per-group
/// `minSelect`/`maxSelect`, add quick cooking instructions, and review the live total.
class ItemOptionsDialog extends StatefulWidget {
  final Data menuItem;
  final int outletId;
  final bool showFloatingCloseButton;

  const ItemOptionsDialog({
    super.key,
    required this.menuItem,
    required this.outletId,
    this.showFloatingCloseButton = false,
  });

  static Future<ItemOptionsResult?> show(
    BuildContext context, {
    required Data menuItem,
    required int outletId,
  }) {
    final width = MediaQuery.sizeOf(context).width;
    if (width <= 640) {
      return showModalBottomSheet<ItemOptionsResult>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        builder: (sheetCtx) {
          final bottomInset = MediaQuery.viewInsetsOf(sheetCtx).bottom;
          return Padding(
            padding: EdgeInsets.only(bottom: bottomInset),
            child: ItemOptionsDialog(
              menuItem: menuItem,
              outletId: outletId,
              showFloatingCloseButton: true,
            ),
          );
        },
      );
    }

    return showDialog<ItemOptionsResult>(
      context: context,
      barrierDismissible: true,
      builder: (dialogCtx) {
        return Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: ItemOptionsDialog(
              menuItem: menuItem,
              outletId: outletId,
              showFloatingCloseButton: false,
            ),
          ),
        );
      },
    );
  }

  @override
  State<ItemOptionsDialog> createState() => _ItemOptionsDialogState();
}

class _ItemOptionsDialogState extends State<ItemOptionsDialog> {
  static const Color _sheetBg = Color(0xFFF4F5F7);
  static const Color _cardBorder = Color(0xFFE8ECF0);
  static const Color _inkPrimary = Color(0xFF1C1C1C);
  static const Color _inkSecondary = Color(0xFF696969);
  static const List<String> _quickNotes = [
    'Less spicy',
    'No onion',
    'Extra crispy',
    'Pack separately',
  ];

  bool _isLoading = true;
  String? _error;
  PosItemOptionsResponse? _optionsResponse;
  PosMenuServing? _selectedServing;
  final Map<int, List<PosItemAddOnOption>> _selectedByGroup = {};
  final Map<int, GlobalKey> _groupKeys = {};
  final TextEditingController _noteController = TextEditingController();
  int _quantity = 1;

  @override
  void initState() {
    super.initState();
    _loadOptions();
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _loadOptions() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    final itemId = widget.menuItem.productId ?? '';
    final res = await ApiService.getPosItemOptions(
      itemId: itemId,
      outletId: widget.outletId,
    );

    if (!mounted) return;
    if (res == null) {
      setState(() {
        _isLoading = false;
        _error = 'No connection';
      });
      return;
    }

    if (!res.isSuccess) {
      setState(() {
        _isLoading = false;
        _error =
            (res.message != null && res.message!.trim().isNotEmpty)
                ? res.message!.trim()
                : 'Item not found';
      });
      return;
    }

    final servings =
        res.servings.isNotEmpty ? res.servings : widget.menuItem.servings;
    final initialSelections = <int, List<PosItemAddOnOption>>{};
    for (final group in res.groups) {
      if (group.minSelect == 1 &&
          group.maxSelect == 1 &&
          group.options.isNotEmpty) {
        final defaultOption = group.options.firstWhere(
          (o) => o.price == 0,
          orElse: () => group.options.first,
        );
        initialSelections[group.groupId] = [defaultOption];
      }
    }
    setState(() {
      _optionsResponse = res;
      _selectedServing = servings.isNotEmpty ? servings.first : null;
      _selectedByGroup
        ..clear()
        ..addAll(initialSelections);
      _isLoading = false;
    });
  }

  Data get _resolvedItem => _optionsResponse?.item ?? widget.menuItem;

  List<PosMenuServing> get _servings {
    final apiServings = _optionsResponse?.servings ?? const [];
    if (apiServings.isNotEmpty) return apiServings;
    return widget.menuItem.servings;
  }

  List<PosItemAddOnGroup> get _groups => _optionsResponse?.groups ?? const [];

  bool get _isItemAvailable => _resolvedItem.isAvailable;

  bool get _showServingSection =>
      _servings.length > 1 ||
      (_servings.length == 1 &&
          (_servings.first.sizeName ?? '').trim().isNotEmpty);

  bool _isOptionSelected(int groupId, int optionId) {
    final picked = _selectedByGroup[groupId] ?? const [];
    return picked.any((o) => o.optionId == optionId);
  }

  void _toggleOption(PosItemAddOnGroup group, PosItemAddOnOption option) {
    HapticFeedback.selectionClick();
    final current = List<PosItemAddOnOption>.from(
      _selectedByGroup[group.groupId] ?? const [],
    );
    final existingIdx = current.indexWhere(
      (o) => o.optionId == option.optionId,
    );

    if (existingIdx != -1) {
      current.removeAt(existingIdx);
      setState(() {
        _selectedByGroup[group.groupId] = current;
      });
      return;
    }

    if (group.maxSelect == 1) {
      setState(() {
        _selectedByGroup[group.groupId] = [option];
      });
      return;
    }

    if (group.maxSelect != null && current.length >= group.maxSelect!) {
      return;
    }

    current.add(option);
    setState(() {
      _selectedByGroup[group.groupId] = current;
    });
  }

  List<PosItemAddOnGroup> get _incompleteRequiredGroups {
    final missing = <PosItemAddOnGroup>[];
    for (final group in _groups) {
      final count = (_selectedByGroup[group.groupId] ?? const []).length;
      if (count < group.minSelect) {
        missing.add(group);
      }
    }
    return missing;
  }

  bool get _areGroupsValid {
    for (final group in _groups) {
      final count = (_selectedByGroup[group.groupId] ?? const []).length;
      if (count < group.minSelect) return false;
      if (group.maxSelect != null && count > group.maxSelect!) return false;
    }
    return true;
  }

  bool get _canConfirm =>
      !_isLoading &&
      _error == null &&
      _isItemAvailable &&
      (_servings.isEmpty || _selectedServing != null) &&
      _areGroupsValid;

  double get _unitBasePrice =>
      _selectedServing?.effectivePrice ?? _resolvedItem.effectiveDisplayPrice;

  double get _addOnsUnitTotal {
    double sum = 0.0;
    for (final list in _selectedByGroup.values) {
      for (final opt in list) {
        sum += opt.price;
      }
    }
    return sum;
  }

  double get _estimatedTotal => (_unitBasePrice + _addOnsUnitTotal) * _quantity;

  List<String> get _selectionSummaryTokens {
    final tokens = <String>[];
    if (_showServingSection && _selectedServing != null) {
      tokens.add(_selectedServing!.displayLabel);
    }
    for (final group in _groups) {
      final picked = _selectedByGroup[group.groupId] ?? const [];
      for (final opt in picked) {
        tokens.add(opt.optionName.trim());
      }
    }
    return tokens;
  }

  void _scrollToGroup(int groupId) {
    final key = _groupKeys[groupId];
    final targetCtx = key?.currentContext;
    if (targetCtx == null) return;
    Scrollable.ensureVisible(
      targetCtx,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      alignment: 0.08,
    );
  }

  void _toggleQuickNote(String tag) {
    HapticFeedback.selectionClick();
    final current = _noteController.text.trim();
    final parts =
        current.isEmpty
            ? <String>[]
            : current
                .split(',')
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty)
                .toList();

    final existingIdx = parts.indexWhere(
      (p) => p.toLowerCase() == tag.toLowerCase(),
    );
    if (existingIdx != -1) {
      parts.removeAt(existingIdx);
    } else {
      final next = [...parts, tag].join(', ');
      if (next.length > 200) return;
      parts.add(tag);
    }

    final updated = parts.join(', ');
    setState(() {
      _noteController.value = TextEditingValue(
        text: updated,
        selection: TextSelection.collapsed(offset: updated.length),
      );
    });
  }

  void _submit() {
    if (!_canConfirm) return;
    HapticFeedback.lightImpact();
    final item = _resolvedItem;
    final serving = _selectedServing;
    final servingsCount = _servings.length;
    final resolvedSizeId =
        (servingsCount <= 1 && (serving?.sizeName ?? '').trim().isEmpty)
            ? 0
            : (serving?.sizeId ?? 0);
    final sizeLabel = serving?.sizeName?.trim();
    final baseName =
        (item.productName ?? widget.menuItem.productName ?? '').trim();
    final displayName =
        (sizeLabel != null &&
                sizeLabel.isNotEmpty &&
                !baseName.toLowerCase().contains(sizeLabel.toLowerCase()))
            ? '$baseName — $sizeLabel'
            : baseName;

    final selectedAddOns = <CartAddOnSelection>[];
    for (final group in _groups) {
      final picked = _selectedByGroup[group.groupId] ?? const [];
      for (final opt in picked) {
        selectedAddOns.add(
          CartAddOnSelection(
            groupId: group.groupId,
            optionId: opt.optionId,
            optionName: opt.optionName,
            price: opt.price,
            optionType: opt.optionType,
          ),
        );
      }
    }

    Navigator.of(context).pop(
      ItemOptionsResult(
        itemId: item.productId ?? widget.menuItem.productId ?? '',
        displayName: displayName,
        sizeId: resolvedSizeId,
        sizeName: sizeLabel,
        servingPrice: _unitBasePrice,
        addOns: selectedAddOns,
        quantity: _quantity,
        note: _noteController.text.trim(),
        uom: item.uom ?? widget.menuItem.uom,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight =
        MediaQuery.sizeOf(context).height *
        (widget.showFloatingCloseButton ? 0.88 : 0.84);

    final sheetSurface = ClipRRect(
      borderRadius:
          widget.showFloatingCloseButton
              ? const BorderRadius.vertical(top: Radius.circular(24))
              : BorderRadius.circular(24),
      child: Material(
        color: _sheetBg,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildDishHeader(),
              Flexible(child: _buildBodyContent()),
              if (!_isLoading && _error == null) _buildBottomBar(),
            ],
          ),
        ),
      ),
    );

    if (!widget.showFloatingCloseButton) {
      return sheetSurface;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: () => Navigator.of(context).pop(),
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFF1C1C1C).withValues(alpha: 0.86),
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.2),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: const Icon(
              Icons.close_rounded,
              color: Colors.white,
              size: 20,
            ),
          ),
        ),
        const SizedBox(height: 10),
        sheetSurface,
      ],
    );
  }

  Widget _buildDishHeader() {
    final item = _resolvedItem;
    final rawName =
        (item.productName ?? widget.menuItem.productName ?? 'Customize Item')
            .trim();
    final imageUrl =
        widget.menuItem.imageThumbUrl ?? widget.menuItem.imageUrl ?? '';
    final description = (widget.menuItem.description ?? '').trim();

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(
          bottom: BorderSide(color: Colors.black.withValues(alpha: 0.06)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildDishThumbnail(imageUrl),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    VegNonVegIndicator(isVeg: item.pureVeg ?? false, size: 16),
                    const SizedBox(width: 6),
                    if (_groups.isNotEmpty || _servings.length > 1)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'Customise',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  rawName,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: _inkPrimary,
                    letterSpacing: -0.2,
                  ),
                ),
                if (!_isItemAvailable) ...[
                  const SizedBox(height: 3),
                  const Text(
                    'Currently unavailable at this outlet',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.error,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: _inkSecondary,
                      height: 1.3,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (!widget.showFloatingCloseButton)
            IconButton(
              onPressed: () => Navigator.of(context).pop(),
              style: IconButton.styleFrom(
                backgroundColor: const Color(0xFFF3F4F6),
                padding: const EdgeInsets.all(6),
                minimumSize: const Size(32, 32),
              ),
              icon: const Icon(
                Icons.close_rounded,
                size: 18,
                color: _inkPrimary,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDishThumbnail(String imageUrl) {
    final trimmed = imageUrl.trim();
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 54,
        height: 54,
        decoration: BoxDecoration(
          color: const Color(0xFFF3F4F6),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _cardBorder),
        ),
        child:
            trimmed.isNotEmpty
                ? Image.network(
                  trimmed,
                  fit: BoxFit.cover,
                  errorBuilder:
                      (_, __, ___) => const Icon(
                        Icons.restaurant_rounded,
                        size: 24,
                        color: AppColors.primary,
                      ),
                )
                : const Icon(
                  Icons.restaurant_rounded,
                  size: 24,
                  color: AppColors.primary,
                ),
      ),
    );
  }

  Widget _buildBodyContent() {
    if (_isLoading) {
      return _buildLoadingSkeleton();
    }

    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              size: 40,
              color: AppColors.error,
            ),
            const SizedBox(height: 10),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: _inkPrimary,
              ),
            ),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: _loadOptions,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_showServingSection) ...[
            _buildServingsCard(),
            const SizedBox(height: 12),
          ],
          for (final group in _groups) ...[
            _buildAddOnGroupCard(group),
            const SizedBox(height: 12),
          ],
          _buildCookingRequestCard(),
        ],
      ),
    );
  }

  Widget _buildLoadingSkeleton() {
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildSkeletonGroupCard(rowCount: 3, isRadio: true),
          const SizedBox(height: 12),
          _buildSkeletonGroupCard(rowCount: 3, isRadio: false),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _cardBorder),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonLoader.rectangular(width: 190, height: 14),
                SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    SkeletonLoader.rectangular(
                      width: 82,
                      height: 28,
                      borderRadius: BorderRadius.all(Radius.circular(16)),
                    ),
                    SkeletonLoader.rectangular(
                      width: 72,
                      height: 28,
                      borderRadius: BorderRadius.all(Radius.circular(16)),
                    ),
                    SkeletonLoader.rectangular(
                      width: 90,
                      height: 28,
                      borderRadius: BorderRadius.all(Radius.circular(16)),
                    ),
                  ],
                ),
                SizedBox(height: 12),
                SkeletonLoader.rectangular(
                  width: double.infinity,
                  height: 44,
                  borderRadius: BorderRadius.all(Radius.circular(12)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSkeletonGroupCard({
    required int rowCount,
    required bool isRadio,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(14, 14, 14, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonLoader.rectangular(width: 140, height: 15),
                      SizedBox(height: 6),
                      SkeletonLoader.rectangular(width: 110, height: 11),
                    ],
                  ),
                ),
                SkeletonLoader.rectangular(
                  width: 62,
                  height: 22,
                  borderRadius: BorderRadius.all(Radius.circular(8)),
                ),
              ],
            ),
          ),
          const Divider(height: 1, thickness: 1, color: Color(0xFFF1F3F5)),
          for (int i = 0; i < rowCount; i++) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SkeletonLoader.rectangular(
                        width: i == 1 ? 130 : (i == 2 ? 110 : 155),
                        height: 13.5,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const SkeletonLoader.rectangular(width: 48, height: 13.5),
                  const SizedBox(width: 10),
                  isRadio
                      ? const SkeletonLoader.circular(size: 20)
                      : const SkeletonLoader.rectangular(
                        width: 20,
                        height: 20,
                        borderRadius: BorderRadius.all(Radius.circular(5)),
                      ),
                ],
              ),
            ),
            if (i < rowCount - 1)
              const Divider(
                height: 1,
                indent: 14,
                endIndent: 14,
                color: Color(0xFFF1F3F5),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildSectionCard({
    Key? key,
    required String title,
    required String subtitle,
    Widget? badge,
    bool highlightRequired = false,
    required Widget child,
  }) {
    return Container(
      key: key,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color:
              highlightRequired
                  ? AppColors.warning.withValues(alpha: 0.55)
                  : _cardBorder,
          width: highlightRequired ? 1.2 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: _inkPrimary,
                          letterSpacing: -0.1,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: _inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (badge != null) ...[const SizedBox(width: 8), badge],
              ],
            ),
          ),
          const Divider(height: 1, thickness: 1, color: Color(0xFFF1F3F5)),
          child,
        ],
      ),
    );
  }

  Widget _buildStatusPill({
    required String label,
    required Color bgColor,
    required Color fgColor,
    IconData? icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: fgColor),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: fgColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildServingsCard() {
    return _buildSectionCard(
      title: 'Choice of Portion',
      subtitle: 'Required • Select any 1',
      badge:
          _selectedServing != null
              ? null
              : _buildStatusPill(
                label: 'Required',
                bgColor: AppColors.warning.withValues(alpha: 0.14),
                fgColor: const Color(0xFFB45309),
              ),
      child: Column(
        children: [
          for (int i = 0; i < _servings.length; i++) ...[
            _buildServingTile(_servings[i]),
            if (i < _servings.length - 1)
              const Divider(
                height: 1,
                indent: 14,
                endIndent: 14,
                color: Color(0xFFF1F3F5),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildServingTile(PosMenuServing serving) {
    final isSelected = _selectedServing?.sizeId == serving.sizeId;
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _selectedServing = serving);
      },
      child: Container(
        color:
            isSelected
                ? AppColors.primary.withValues(alpha: 0.04)
                : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      serving.displayLabel,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight:
                            isSelected ? FontWeight.w700 : FontWeight.w500,
                        color: _inkPrimary,
                      ),
                    ),
                  ),
                  if (serving.hasOffer && serving.discountPercentage > 0) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.success.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        '${serving.discountPercentage.toStringAsFixed(0)}% OFF',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF047857),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (serving.hasOffer) ...[
              Text(
                serving.price.toCurrency(),
                style: TextStyle(
                  fontSize: 11.5,
                  decoration: TextDecoration.lineThrough,
                  color: Colors.grey[500],
                ),
              ),
              const SizedBox(width: 5),
            ],
            Text(
              serving.effectivePrice.toCurrency(),
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                color: isSelected ? AppColors.primary : _inkPrimary,
              ),
            ),
            const SizedBox(width: 10),
            Icon(
              isSelected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_off_rounded,
              size: 20,
              color: isSelected ? AppColors.primary : Colors.grey[400],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAddOnGroupCard(PosItemAddOnGroup group) {
    final groupKey = _groupKeys.putIfAbsent(group.groupId, GlobalKey.new);
    final picked = _selectedByGroup[group.groupId] ?? const [];
    final pickedCount = picked.length;
    final bool needsMore = pickedCount < group.minSelect;

    final String subtitle;
    if (group.minSelect > 0 && group.maxSelect != null) {
      subtitle =
          group.minSelect == group.maxSelect
              ? 'Required • Select ${group.minSelect}'
              : 'Required • Select ${group.minSelect} to ${group.maxSelect}';
    } else if (group.minSelect > 0) {
      subtitle = 'Required • Select at least ${group.minSelect}';
    } else if (group.maxSelect != null) {
      subtitle = 'Optional • Select up to ${group.maxSelect}';
    } else {
      subtitle = 'Optional';
    }

    final Widget? badge;
    if (needsMore) {
      badge = _buildStatusPill(
        label: 'Required',
        bgColor: AppColors.warning.withValues(alpha: 0.14),
        fgColor: const Color(0xFFB45309),
      );
    } else if (group.minSelect > 0) {
      badge = null;
    } else if (pickedCount > 0) {
      badge = _buildStatusPill(
        label:
            group.maxSelect != null
                ? '$pickedCount/${group.maxSelect}'
                : '$pickedCount added',
        bgColor: AppColors.primary.withValues(alpha: 0.1),
        fgColor: AppColors.primary,
      );
    } else {
      badge = _buildStatusPill(
        label: 'Optional',
        bgColor: const Color(0xFFF3F4F6),
        fgColor: _inkSecondary,
      );
    }

    return _buildSectionCard(
      key: groupKey,
      title: group.groupName,
      subtitle: subtitle,
      badge: badge,
      highlightRequired: needsMore,
      child: Column(
        children: [
          for (int i = 0; i < group.options.length; i++) ...[
            _buildOptionTile(group, group.options[i], pickedCount),
            if (i < group.options.length - 1)
              const Divider(
                height: 1,
                indent: 14,
                endIndent: 14,
                color: Color(0xFFF1F3F5),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildOptionTile(
    PosItemAddOnGroup group,
    PosItemAddOnOption opt,
    int pickedCount,
  ) {
    final isSelected = _isOptionSelected(group.groupId, opt.optionId);
    final bool limitReached =
        !isSelected &&
        group.maxSelect != null &&
        group.maxSelect! > 1 &&
        pickedCount >= group.maxSelect!;

    final cleanName = opt.optionName.trim().replaceFirst(RegExp(r'^\+\s*'), '');
    final priceText = opt.price > 0 ? opt.price.toCurrency() : '';

    return InkWell(
      onTap: limitReached ? null : () => _toggleOption(group, opt),
      child: Opacity(
        opacity: limitReached ? 0.45 : 1.0,
        child: Container(
          color:
              isSelected
                  ? AppColors.primary.withValues(alpha: 0.04)
                  : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  cleanName,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: _inkPrimary,
                  ),
                ),
              ),
              if (priceText.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  priceText,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                    color: isSelected ? AppColors.primary : _inkSecondary,
                  ),
                ),
              ],
              const SizedBox(width: 10),
              Icon(
                group.maxSelect == 1
                    ? (isSelected
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off_rounded)
                    : (isSelected
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded),
                size: 20,
                color: isSelected ? AppColors.primary : Colors.grey[400],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCookingRequestCard() {
    final currentText = _noteController.text.toLowerCase();
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.edit_note_rounded,
                size: 18,
                color: AppColors.primary,
              ),
              SizedBox(width: 6),
              Text(
                'Add a cooking request (optional)',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: _inkPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children:
                _quickNotes.map((tag) {
                  final active = currentText.contains(tag.toLowerCase());
                  return FilterChip(
                    selected: active,
                    label: Text(
                      tag,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        color: active ? AppColors.primary : _inkSecondary,
                      ),
                    ),
                    backgroundColor: const Color(0xFFF8F9FA),
                    selectedColor: AppColors.primary.withValues(alpha: 0.1),
                    checkmarkColor: AppColors.primary,
                    side: BorderSide(
                      color: active ? AppColors.primary : _cardBorder,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => _toggleQuickNote(tag),
                  );
                }).toList(),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _noteController,
            maxLength: 200,
            inputFormatters: [
              LengthLimitingTextInputFormatter(200),
              noEmojiFormatter,
            ],
            maxLines: 2,
            minLines: 1,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'e.g. less spicy, no onion, sauce on side',
              hintStyle: TextStyle(fontSize: 12.5, color: Colors.grey[500]),
              counterText: '',
              filled: true,
              fillColor: const Color(0xFFF8F9FA),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _cardBorder),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _cardBorder),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: AppColors.primary),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar() {
    final missingGroups = _incompleteRequiredGroups;
    final summaryTokens = _selectionSummaryTokens;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(
          top: BorderSide(color: Colors.black.withValues(alpha: 0.06)),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          if (missingGroups.isNotEmpty) ...[
            InkWell(
              onTap: () => _scrollToGroup(missingGroups.first.groupId),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: AppColors.warning.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.info_outline_rounded,
                      size: 14,
                      color: Color(0xFFB45309),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Select required: ${missingGroups.map((g) => g.groupName).join(', ')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFB45309),
                        ),
                      ),
                    ),
                    const Icon(
                      Icons.arrow_upward_rounded,
                      size: 13,
                      color: Color(0xFFB45309),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
          ] else if (summaryTokens.isNotEmpty) ...[
            Text(
              summaryTokens.join(' • '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: _inkSecondary,
              ),
            ),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              _buildQuantityStepper(),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 46,
                  child: ElevatedButton(
                    onPressed: _canConfirm ? _submit : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFFE2E8F0),
                      disabledForegroundColor: const Color(0xFF64748B),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      !_isItemAvailable
                          ? 'Unavailable'
                          : (!_areGroupsValid
                              ? 'Select required options'
                              : 'Add item · ${_estimatedTotal.toCurrency()}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuantityStepper() {
    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Icons.remove_rounded,
              size: 18,
              color: _quantity > 1 ? AppColors.primary : Colors.grey[400],
            ),
            onPressed:
                _quantity > 1
                    ? () {
                      HapticFeedback.selectionClick();
                      setState(() => _quantity--);
                    }
                    : null,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text(
              '$_quantity',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: AppColors.primary,
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Icons.add_rounded,
              size: 18,
              color: _quantity < 999 ? AppColors.primary : Colors.grey[400],
            ),
            onPressed:
                _quantity < 999
                    ? () {
                      HapticFeedback.selectionClick();
                      setState(() => _quantity++);
                    }
                    : null,
          ),
        ],
      ),
    );
  }
}
