import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/widgets/app_loading.dart';
import '../../../../core/localization/app_strings.dart';
import '../../../../core/localization/language_provider.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/app_empty_state.dart';
import '../../../../core/widgets/app_refresh_indicator.dart';
import '../../domain/entities/product_entities.dart';
import '../../domain/product_filter.dart';
import '../product_strings.dart';
import '../providers/product_providers.dart';
import '../widgets/product_card.dart';
import '../widgets/product_common.dart';
import '../widgets/product_filter_sheet.dart';

/// Tab «Sản phẩm» — tra cứu Thư viện mẫu, CHỈ XEM (#26951). Cần mạng.
class ProductsScreen extends ConsumerStatefulWidget {
  const ProductsScreen({super.key});

  @override
  ConsumerState<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends ConsumerState<ProductsScreen> {
  final _searchController = TextEditingController();
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _searchController.text = ref.read(productFilterProvider).filter.q;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String v) {
    setState(() {}); // nút xoá chữ
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () => ref.read(productFilterProvider.notifier).setQuery(v));
  }

  Future<void> _openFilter() async {
    final current = ref.read(productFilterProvider).filter;
    final next = await showProductFilterSheet(context, current);
    if (next != null) ref.read(productFilterProvider.notifier).apply(next);
  }

  void _openDetail(ProductRow row) => context.push('/products/${row.id}');

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(stringsProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final filter = ref.watch(productFilterProvider).filter;
    final list = ref.watch(productListProvider);
    final grid = ref.watch(productGridModeProvider);

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.surface,
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          children: [
            _header(strings, isDark, filter, list, grid),
            Expanded(
              child: AppRefreshIndicator(
                onRefresh: () => ref.read(productListProvider.notifier).refresh(),
                child: _body(strings, list, grid),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(AppStrings strings, bool isDark, ProductFilter filter, PagedState<ProductRow> list, bool grid) {
    final muted = isDark ? AppColors.darkOnSurfaceVariant : AppColors.outline;
    final count = filter.activeCount;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.surfaceContainerLowest,
        border: Border(
          bottom: BorderSide(color: isDark ? AppColors.darkOutlineVariant : AppColors.outlineVariant),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            strings.productScreenTitle,
            style: AppTypography.titleLarge(color: isDark ? AppColors.darkOnSurface : AppColors.onSurface)
                .copyWith(fontWeight: FontWeight.w700),
          ),
          Text(strings.productScreenSubtitle, style: AppTypography.bodySmall(color: muted)),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                // Không đặt chiều cao cứng: ô cao theo cỡ chữ máy (1.3 không cắt chữ).
                child: Container(
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.darkSurfaceContainerLowest
                        : AppColors.surfaceContainerHigh.withValues(alpha: 0.5),
                    borderRadius: AppRadius.roundedMd,
                    border: Border.all(color: isDark ? AppColors.darkOutlineVariant : AppColors.outlineVariant),
                  ),
                  child: TextField(
                    controller: _searchController,
                    onChanged: _onSearchChanged,
                    textInputAction: TextInputAction.search,
                    textAlignVertical: TextAlignVertical.center,
                    style: AppTypography.bodyMedium(color: isDark ? AppColors.darkOnSurface : AppColors.onSurface),
                    decoration: InputDecoration(
                      hintText: strings.productSearchHint,
                      hintStyle: AppTypography.bodySmall(color: muted),
                      // Ô biểu tượng mặc định 48×48 + đệm theme đẩy chữ lệch ⇒ thu về 40, isDense.
                      isDense: true,
                      prefixIcon: Icon(Icons.search_rounded, size: 20, color: muted),
                      prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                      // maxHeight 40: nút xoá hiện khi gõ ký tự đầu không được làm ô cao lên (nhảy bố cục).
                      suffixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 40, maxHeight: 40),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
                              style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                              icon: const Icon(Icons.clear_rounded, size: 16),
                              onPressed: () {
                                _searchController.clear();
                                _onSearchChanged('');
                              },
                            )
                          : null,
                      // Khung do Container ngoài vẽ — tắt viền / nền của theme ô nhập (không thì thành hai lớp viền).
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: grid ? strings.productListView : strings.productGridView,
                onPressed: () => ref.read(productGridModeProvider.notifier).toggle(),
                icon: Icon(grid ? Icons.view_list_rounded : Icons.grid_view_rounded, color: muted),
              ),
              _filterButton(strings, count),
            ],
          ),
          if (count > 0) _activeChips(strings, filter),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              list.loading && list.items.isEmpty ? ' ' : strings.productCount(list.total),
              style: AppTypography.labelSmall(color: muted).copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterButton(AppStrings strings, int count) {
    return Badge(
      isLabelVisible: count > 0,
      label: Text('$count'),
      backgroundColor: const Color(0xFF10B981),
      child: OutlinedButton.icon(
        onPressed: _openFilter,
        icon: const Icon(Icons.tune_rounded, size: 18),
        label: Text(strings.productFilter),
        style: OutlinedButton.styleFrom(
          foregroundColor: const Color(0xFF10B981),
          side: BorderSide(color: count > 0 ? const Color(0xFF10B981) : Colors.grey.withValues(alpha: 0.5)),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          minimumSize: const Size(0, 42),
          shape: RoundedRectangleBorder(borderRadius: AppRadius.roundedMd),
        ),
      ),
    );
  }

  /// Chip tiêu chí đang bật (✕ để bỏ) — nhãn giá trị lấy từ filter-options khi đã tải, chưa có thì hiện mã.
  Widget _activeChips(AppStrings strings, ProductFilter filter) {
    final opts = ref.watch(productFilterOptionsProvider).valueOrNull;
    final notifier = ref.read(productFilterProvider.notifier);
    final chips = <Widget>[
      for (final t in filter.toggles)
        InputChip(
          visualDensity: VisualDensity.compact,
          label: Text(strings.toggleLabel(t)),
          onDeleted: () => notifier.apply(filter.withToggle(t, false)),
        ),
      if (filter.setMode != null)
        InputChip(
          visualDensity: VisualDensity.compact,
          label: Text(strings.setModeLabel(filter.setMode!)),
          onDeleted: () => notifier.apply(filter.withSetMode(null)),
        ),
      if (filter.setOf.isNotEmpty)
        InputChip(
          visualDensity: VisualDensity.compact,
          label: Text(strings.productSetOfChip(filter.setOf)),
          onDeleted: () => notifier.apply(filter.withSetOf('')),
        ),
      for (final f in ProductFacet.values)
        for (final v in filter.valuesOf(f))
          InputChip(
            visualDensity: VisualDensity.compact,
            label: Text('${strings.facetLabel(f)}: ${opts?.labelOf(f.optionKey, v) ?? v}'),
            onDeleted: () => notifier.apply(filter.withoutValue(f, v)),
          ),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SizedBox(
        height: 36,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: chips.length,
          separatorBuilder: (_, __) => const SizedBox(width: 6),
          itemBuilder: (_, i) => chips[i],
        ),
      ),
    );
  }

  /// Khoảng trống dưới cùng cho thanh tab cong đè lên: khung chung `extendBody` cộng chiều cao thanh tab (+ vùng an toàn
  /// đáy) vào `MediaQuery.padding.bottom` của thân ⇒ đệm bằng chừng đó + 24, mục cuối cuộn lên hết khỏi thanh tab.
  double _bottomInset(BuildContext context) => MediaQuery.paddingOf(context).bottom + 24;

  Widget _body(AppStrings strings, PagedState<ProductRow> list, bool grid) {
    if (list.loading && list.items.isEmpty) {
      return const Center(child: AppLoading(size: 220));
    }
    if (list.error != null && list.items.isEmpty) {
      return _scrollableCenter(AppEmptyState(
        icon: Icons.cloud_off_rounded,
        title: strings.productLoadErrorTitle,
        description: strings.productLoadErrorDesc,
        actionText: strings.retry,
        onAction: () => ref.read(productListProvider.notifier).refresh(),
      ));
    }
    if (list.items.isEmpty) {
      return _scrollableCenter(AppEmptyState(
        icon: Icons.grid_view_rounded,
        title: strings.productEmptyTitle,
        description: strings.productEmptyDesc,
      ));
    }

    final notifier = ref.read(productListProvider.notifier);
    final footer = ProductLoadMoreFooter(
      loading: list.loadingMore,
      errorText: list.loadMoreError != null ? strings.productLoadMoreError : null,
      onRetry: notifier.retryLoadMore,
    );

    final Widget items = grid
        ? SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            // Chiều cao ô = ảnh vuông + phần chữ theo cỡ chữ máy (chữ to 1.3 không tràn).
            sliver: SliverLayoutBuilder(
              builder: (ctx, constraints) => SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  mainAxisExtent:
                      (constraints.crossAxisExtent - 10) / 2 + gridTextExtent(MediaQuery.textScalerOf(ctx)),
                ),
                delegate: SliverChildBuilderDelegate(
                  (_, i) => ProductGridCard(
                      row: list.items[i], strings: strings, onTap: () => _openDetail(list.items[i])),
                  childCount: list.items.length,
                ),
              ),
            ),
          )
        : SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            sliver: SliverList.separated(
              itemCount: list.items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, i) =>
                  ProductListTile(row: list.items[i], strings: strings, onTap: () => _openDetail(list.items[i])),
            ),
          );

    return NotificationListener<ScrollNotification>(
      onNotification: (n) => productNearEndHandler(n, notifier.loadMore),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          items,
          SliverToBoxAdapter(child: footer),
          SliverToBoxAdapter(child: SizedBox(height: _bottomInset(context))),
        ],
      ),
    );
  }

  /// Trạng thái rỗng / lỗi vẫn kéo xuống làm mới được.
  Widget _scrollableCenter(Widget child) => LayoutBuilder(
        builder: (ctx, c) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: c.maxHeight),
            child: Padding(padding: EdgeInsets.only(bottom: _bottomInset(ctx)), child: Center(child: child)),
          ),
        ),
      );
}
