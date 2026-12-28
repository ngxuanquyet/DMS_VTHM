import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../../core/widgets/app_loading.dart';
import '../../../../core/localization/app_strings.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/app_empty_state.dart';
import '../../../../core/widgets/app_fullscreen_image_viewer.dart';
import '../../domain/entities/product_entities.dart';
import '../product_strings.dart';
import '../providers/product_providers.dart';
import 'product_common.dart';
import '../screens/product_panorama_screen.dart';
import 'product_share_button.dart';

/// Bọc nội dung một tab trong NestedScrollView: giữ cuộn đồng bộ với phần đầu (băng ảnh) và có khoảng đệm đáy.
Widget _tabScroll({required String storageKey, required List<Widget> slivers}) => Builder(
      builder: (context) => CustomScrollView(
        key: PageStorageKey(storageKey),
        slivers: [
          // Chừa chỗ phần đầu ghim (thanh tab) — cặp với SliverOverlapAbsorber ở product_detail_screen.dart.
          SliverOverlapInjector(handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context)),
          ...slivers,
          SliverToBoxAdapter(child: SizedBox(height: 24 + MediaQuery.paddingOf(context).bottom)),
        ],
      ),
    );

Widget _centerMessage(IconData icon, String title, {String description = '', VoidCallback? onRetry, String? retry}) =>
    _tabScroll(storageKey: 'msg_$title', slivers: [
      SliverFillRemaining(
        hasScrollBody: false,
        child: AppEmptyState(
          icon: icon,
          title: title,
          description: description,
          actionText: onRetry == null ? null : retry,
          onAction: onRetry,
          iconSize: 40,
        ),
      ),
    ]);

// ───────────────────────────── Tab Ảnh ─────────────────────────────

class ProductPhotosTab extends StatelessWidget {
  final ProductDetail product;
  final AppStrings strings;

  const ProductPhotosTab({super.key, required this.product, required this.strings});

  @override
  Widget build(BuildContext context) {
    final assets = product.viewableAssets;
    if (assets.isEmpty) return _centerMessage(Icons.image_not_supported_outlined, strings.productNoPhotos);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final onSurface = isDark ? AppColors.darkOnSurface : AppColors.onSurface;

    // Nhóm theo kind_name, giữ thứ tự máy chủ (đã sắp theo loại, ảnh chính trước).
    final groups = <String, List<int>>{};
    for (var i = 0; i < assets.length; i++) {
      groups.putIfAbsent(assets[i].kindName ?? strings.productOtherKind, () => []).add(i);
    }
    // Trình xem ảnh thường chỉ vuốt qua ảnh phẳng — ảnh panorama mở bằng trình xem 360°.
    final flat = assets.where((a) => !a.isPanorama).toList();
    final viewerItems = [
      for (final a in flat) FullScreenImageItem(url: a.imageUrl, title: product.identifyCode, subtitle: a.kindName),
    ];

    return _tabScroll(storageKey: 'photos', slivers: [
      for (final g in groups.entries) ...[
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          sliver: SliverToBoxAdapter(
            child: Text('${g.key} (${g.value.length})',
                style: AppTypography.labelLarge(color: onSurface).copyWith(fontWeight: FontWeight.w700)),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3, mainAxisSpacing: 6, crossAxisSpacing: 6),
            delegate: SliverChildBuilderDelegate(
              (ctx, j) {
                final idx = g.value[j];
                final a = assets[idx];
                return GestureDetector(
                  onTap: () => a.isPanorama
                      ? openProductPanorama(context, asset: a, shareBaseName: product.identifyCode)
                      : openProductImageViewer(context,
                          items: viewerItems, initialIndex: flat.indexOf(a), shareBaseName: product.identifyCode),
                  child: ClipRRect(
                    borderRadius: AppRadius.roundedMd,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // Khoá theo ảnh (id), gapless: kéo-tải-lại đổi link ký cùng ảnh thì không chớp xám.
                        ProductImage(
                            key: ValueKey(a.id),
                            url: a.thumbUrl ?? a.largeUrl,
                            gapless: true,
                            cacheWidth: 300,
                            iconSize: 22),
                        if (a.isPrimary)
                          const Positioned(
                            top: 4,
                            left: 4,
                            child: Icon(Icons.star_rounded, size: 18, color: Color(0xFFFACC15),
                                shadows: [Shadow(color: Colors.black45, blurRadius: 3)]),
                          ),
                        if (a.isPanorama) const Positioned(right: 4, bottom: 4, child: ProductPanoramaBadge()),
                      ],
                    ),
                  ),
                );
              },
              childCount: g.value.length,
            ),
          ),
        ),
      ],
    ]);
  }
}

// ───────────────────────────── Tab Thông tin ─────────────────────────────

class ProductInfoTab extends StatelessWidget {
  final ProductDetail product;
  final AppStrings strings;

  const ProductInfoTab({super.key, required this.product, required this.strings});

  static String? _num(double? v) {
    if (v == null) return null;
    return v == v.roundToDouble() ? v.toInt().toString() : v.toString().replaceAll('.', ',');
  }

  static String? _join(List<String?> parts) {
    final s = parts.whereType<String>().where((e) => e.isNotEmpty).join(' — ');
    return s.isEmpty ? null : s;
  }

  @override
  Widget build(BuildContext context) {
    final p = product;
    final s = strings;
    final processing = [if (p.isCut) s.pCut, if (p.isPlating) s.pPlating].join(' · ');

    final specs = <(String, String?)>[
      (s.pBrand, p.brandName),
      (s.pTrademark, p.trademarkName),
      (s.pSize, p.sizeCode),
      (s.pBones, _join([p.bonesCode, p.bonesName])),
      (s.pEnamel, p.enamelName),
      (s.pEnamelEffect, p.enamelEffect),
      (s.pPrintEffect, p.printEffect),
      (s.pSampleChannel, p.sampleChannelName),
      (s.pPatternModel, p.patternModelName),
      (s.pDesignDescription, p.designDescription),
      (s.pTexture, p.texture),
      (s.pColor, p.color),
      (s.pAntiSlip, p.antiSlip),
      (s.pFaces, p.facesNumb),
      (s.pCollection, p.collectionName),
      (s.pFirstSold, p.firstSoldAt == null ? null : productFormatDate(p.firstSoldAt, withTime: false)),
      (s.pProcessing, processing.isEmpty ? null : processing),
    ];
    final packing = <(String, String?)>[
      (s.pM2PerBox, _num(p.m2PerBox)),
      (s.pPiecesPerBox, _num(p.piecesPerBox)),
      (s.pKgPerM2, _num(p.kgPerM2)),
      (s.pUnit, p.unitSales),
    ];

    return _tabScroll(storageKey: 'info', slivers: [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        sliver: SliverList.list(children: [
          _Section(title: s.productSpecs, rows: specs),
          _Section(title: s.productPacking, rows: packing),
          ProductStockSection(product: p, strings: s),
          if (p.sets.isNotEmpty) _SetsSection(product: p, strings: s),
        ]),
      ),
    ]);
  }
}

class _Section extends StatelessWidget {
  final String title;
  final List<(String, String?)> rows;

  const _Section({required this.title, required this.rows});

  @override
  Widget build(BuildContext context) {
    final visible = rows.where((r) => r.$2 != null && r.$2!.trim().isNotEmpty).toList();
    if (visible.isEmpty) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final onSurface = isDark ? AppColors.darkOnSurface : AppColors.onSurface;
    final muted = isDark ? AppColors.darkOnSurfaceVariant : AppColors.onSurfaceVariant;
    return _Card(
      title: title,
      child: Column(
        children: [
          for (var i = 0; i < visible.length; i++) ...[
            if (i > 0) Divider(height: 1, color: muted.withValues(alpha: 0.15)),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 2, child: Text(visible[i].$1, style: AppTypography.bodySmall(color: muted))),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 3,
                    child: Text(visible[i].$2!,
                        textAlign: TextAlign.right,
                        style: AppTypography.bodyMedium(color: onSurface).copyWith(fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Nhóm «Tồn kho» (khớp Connect cùng mã): mỗi mã hàng một khối (mã đậm + tên), mỗi lô màu MỘT dòng liệt kê phẩm cấp →
/// khoảng tồn; chữ nhỏ cuối nhóm: lúc cập nhật / số liệu cũ. Một mã + một lô (hay gặp nhất) gọn 2 dòng.
class ProductStockSection extends StatelessWidget {
  final ProductDetail product;
  final AppStrings strings;

  const ProductStockSection({super.key, required this.product, required this.strings});

  @override
  Widget build(BuildContext context) {
    final p = product;
    final s = strings;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final onSurface = isDark ? AppColors.darkOnSurface : AppColors.onSurface;
    final muted = isDark ? AppColors.darkOnSurfaceVariant : AppColors.onSurfaceVariant;
    // Có múi giờ (Dart trả UTC) ⇒ đổi về giờ máy; không múi giờ ⇒ giữ nguyên (giờ VN của máy chủ); không đọc được ⇒ chuỗi gốc.
    final raw = p.stockRefreshedAt;
    final parsed = raw == null ? null : DateTime.tryParse(raw);
    final time = raw == null
        ? null
        : parsed == null
            ? raw
            : DateFormat('HH:mm dd/MM').format(parsed.isUtc ? parsed.toLocal() : parsed);
    final footer = time != null
        ? [s.productStockUpdatedAt(time), if (p.stockStale) s.productStockStale].join(' ')
        : (p.stockStale ? s.productStockStaleNoTime : '');

    final List<Widget> body;
    if (p.stockUnavailable) {
      body = [Text(s.productStockUnavailable, style: AppTypography.bodyMedium(color: muted))];
    } else if (p.stock.isEmpty) {
      body = [Text(s.productOutOfStock, style: AppTypography.bodyMedium(color: muted))];
    } else {
      body = [
        for (var i = 0; i < p.stock.length; i++) ...[
          if (i > 0) Divider(height: 16, color: muted.withValues(alpha: 0.15)),
          Text.rich(
            TextSpan(children: [
              TextSpan(
                  text: p.stock[i].itemCode ?? '—',
                  style: AppTypography.bodyMedium(color: onSurface).copyWith(fontWeight: FontWeight.w700)),
              if (p.stock[i].itemName != null)
                TextSpan(text: '  ${p.stock[i].itemName}', style: AppTypography.bodySmall(color: muted)),
            ]),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          // Cột nhãn lô màu rộng theo chữ dài nhất của mã (không cứng px — chữ to 2× vẫn không vỡ dòng xấu).
          Table(
            columnWidths: const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth()},
            children: [
              for (final sh in p.stock[i].shades)
                TableRow(children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 4, right: 12),
                    child: Text(s.productStockShade(sh.shade), style: AppTypography.bodySmall(color: muted)),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      sh.grades
                          .map((g) => '${g.name ?? g.code ?? '—'}: ${s.stockBandLabel(g.band, p.stockBands)}')
                          .join(' · '),
                      style: AppTypography.bodySmall(color: onSurface).copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ]),
            ],
          ),
        ],
      ];
    }

    return _Card(
      title: s.productStock,
      child: Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ...body,
            if (footer.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(footer, style: AppTypography.labelSmall(color: p.stockStale ? AppColors.warning : muted)),
              ),
          ],
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  final String title;
  final Widget child;

  const _Card({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final onSurface = isDark ? AppColors.darkOnSurface : AppColors.onSurface;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.surfaceContainerLowest,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: isDark ? AppColors.darkOutlineVariant : AppColors.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: AppTypography.labelLarge(color: onSurface).copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          child,
        ],
      ),
    );
  }
}

/// Phối cùng bộ: mỗi bộ một hàng ảnh nhỏ cuộn ngang. Mẫu có `product` (khác mẫu này) chạm mở chi tiết.
class _SetsSection extends StatelessWidget {
  final ProductDetail product;
  final AppStrings strings;

  const _SetsSection({required this.product, required this.strings});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final muted = isDark ? AppColors.darkOnSurfaceVariant : AppColors.onSurfaceVariant;
    return _Card(
      title: strings.productSets,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < product.sets.length; i++) ...[
            if (product.sets.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 4),
                child: Text(strings.productSetN(i + 1), style: AppTypography.bodySmall(color: muted)),
              ),
            SizedBox(
              height: 112,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(vertical: 6),
                itemCount: product.sets[i].length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (ctx, j) => _SetTile(member: product.sets[i][j], strings: strings),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SetTile extends StatelessWidget {
  final ProductSetMember member;
  final AppStrings strings;

  const _SetTile({required this.member, required this.strings});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final muted = isDark ? AppColors.darkOnSurfaceVariant : AppColors.onSurfaceVariant;
    final prod = member.product;
    // Mã thiết kế ngắn (93905) — mã định danh đầy đủ quá dài cho ô 76px (ảnh chụp: «VINLUX.400…»).
    final code = member.designCode ?? prod?.identifyCode ?? '—';
    final canOpen = prod != null && !member.isSelf;
    const brand = Color(0xFF10B981);

    return GestureDetector(
      onTap: canOpen ? () => context.push('/products/${prod.id}') : null,
      child: SizedBox(
        width: 76,
        child: Column(
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                borderRadius: AppRadius.roundedMd,
                border: Border.all(color: member.isSelf ? brand : Colors.transparent, width: 2),
              ),
              child: ClipRRect(
                borderRadius: AppRadius.roundedMd,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ProductImage(
                      url: prod?.thumbUrl,
                      cacheWidth: 228,
                      // Mã chưa có trong thư viện ⇒ ô xám ghi mã.
                      placeholderChild: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Text(code,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.labelSmall(color: muted)),
                      ),
                    ),
                    if (member.isSelf)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          color: brand,
                          padding: const EdgeInsets.symmetric(vertical: 1),
                          child: Text(strings.productThisItem,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(code,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.labelSmall(color: canOpen ? const Color(0xFF0D6EFD) : muted)),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────── Tab Trưng bày ─────────────────────────────

class ProductDisplayPhotosTab extends ConsumerStatefulWidget {
  final int productId;
  final AppStrings strings;

  const ProductDisplayPhotosTab({super.key, required this.productId, required this.strings});

  @override
  ConsumerState<ProductDisplayPhotosTab> createState() => _ProductDisplayPhotosTabState();
}

/// Giữ sống khi chuyển tab (TabBarView gỡ tab khuất ⇒ provider autoDispose huỷ ⇒ quay lại là tải lại từ đầu, mất vị trí
/// cuộn) — sống theo màn chi tiết.
class _ProductDisplayPhotosTabState extends ConsumerState<ProductDisplayPhotosTab> with AutomaticKeepAliveClientMixin {
  int get productId => widget.productId;
  AppStrings get strings => widget.strings;

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final state = ref.watch(productDisplayPhotosProvider(productId));
    final notifier = ref.read(productDisplayPhotosProvider(productId).notifier);
    if (state.loading && state.items.isEmpty) {
      // Trong _tabScroll (chừa chỗ thanh tab ghim), không đặt giữa cả vùng thân.
      return _tabScroll(storageKey: 'display_loading', slivers: const [
        SliverFillRemaining(hasScrollBody: false, child: Center(child: AppLoading(size: 140))),
      ]);
    }
    if (state.error != null && state.items.isEmpty) {
      return _centerMessage(Icons.cloud_off_rounded, strings.productLoadErrorTitle,
          description: strings.productLoadErrorDesc, onRetry: notifier.refresh, retry: strings.retry);
    }
    if (state.items.isEmpty) return _centerMessage(Icons.storefront_outlined, strings.productNoDisplay);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final muted = isDark ? AppColors.darkOnSurfaceVariant : AppColors.onSurfaceVariant;

    return NotificationListener<ScrollNotification>(
      onNotification: (n) => productNearEndHandler(n, notifier.loadMore),
      child: _tabScroll(storageKey: 'display', slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          sliver: SliverList.separated(
            itemCount: state.items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (ctx, i) {
              final r = state.items[i];
              final outlet = [r.outletName, if (r.outletCode != null) '(${r.outletCode})'].whereType<String>().join(' ');
              final meta = [r.displayType, productFormatDate(r.measuredAt), r.userName]
                  .whereType<String>()
                  .where((e) => e.isNotEmpty)
                  .join(' · ');
              return _Card(
                title: outlet.isEmpty ? '—' : outlet,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (meta.isNotEmpty) Text(meta, style: AppTypography.bodySmall(color: muted)),
                      if (r.photos.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 84,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: r.photos.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 6),
                            itemBuilder: (_, j) => GestureDetector(
                              onTap: () => openProductImageViewer(
                                context,
                                items: [
                                  for (final ph in r.photos)
                                    FullScreenImageItem(url: ph.viewUrl, title: outlet, subtitle: r.displayType),
                                ],
                                initialIndex: j,
                                shareBaseName: r.outletCode ?? 'trung_bay',
                              ),
                              child: ClipRRect(
                                borderRadius: AppRadius.roundedMd,
                                child: SizedBox(
                                  width: 84,
                                  // Khoá theo URL (mặc định, không gapless): ô của danh sách bị tái dùng cho lần đo khác sau
                                  // kéo-tải-lại — không được hiện ảnh điểm bán cũ. Link ảnh trưng bày là link công khai cố định
                                  // (không ký theo giờ) nên tải lại không đổi URL, không chớp.
                                  child: ProductImage(
                                      url: r.photos[j].thumbUrl ?? r.photos[j].url, cacheWidth: 252, iconSize: 20),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        SliverToBoxAdapter(
          child: ProductLoadMoreFooter(
            loading: state.loadingMore,
            errorText: state.loadMoreError != null ? strings.productLoadMoreError : null,
            onRetry: notifier.retryLoadMore,
          ),
        ),
      ]),
    );
  }
}
