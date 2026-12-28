import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/widgets/app_loading.dart';
import '../../../../core/errors/app_exceptions.dart';
import '../../../../core/localization/app_strings.dart';
import '../../../../core/localization/language_provider.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/app_empty_state.dart';
import '../../../../core/widgets/app_fullscreen_image_viewer.dart';
import '../../../../core/widgets/app_refresh_indicator.dart';
import '../../domain/entities/product_entities.dart';
import '../product_strings.dart';
import '../providers/product_providers.dart';
import '../widgets/product_card.dart';
import '../widgets/product_common.dart';
import '../widgets/product_detail_tabs.dart';
import '../widgets/product_share_button.dart';
import 'product_panorama_screen.dart';

/// Chi tiết một mẫu (CHỈ XEM): băng ảnh to vuốt ngang + 3 tab Ảnh · Thông tin · Trưng bày.
class ProductDetailScreen extends ConsumerStatefulWidget {
  final int productId;

  const ProductDetailScreen({super.key, required this.productId});

  @override
  ConsumerState<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

/// Lỗi KẾT THÚC (thử lại vô ích): thiếu quyền xem chi tiết — 403 JSON của API (`isPermissionDenied`: không gồm trang HTML
/// WAF / proxy, thu quyền cả app, buộc đổi mật khẩu) — hoặc 404 thật của API.
bool _isForbidden(Object e) => isPermissionDenied(e);
bool _isNotFound(Object e) => e is AppException && e.statusCode == 404 && e.code != nonApiResponseCode;

class _ProductDetailScreenState extends ConsumerState<ProductDetailScreen> {
  /// Kéo để tải lại: chi tiết + ảnh trưng bày (link ký mới). Trưng bày tải lại TẠI CHỖ (refresh giữ ảnh cũ khi lỗi), không
  /// huỷ. Lỗi thì màn giữ dữ liệu cũ (skipError); AppRefreshIndicator tự báo «không tải được dữ liệu mới» (đếm lời gọi API
  /// hỏng).
  Future<void> _reload() async {
    if (!mounted) return;
    final id = widget.productId;
    final display = productDisplayPhotosProvider(id);
    await Future.wait<void>([
      ref.refresh(productDetailProvider(id).future).then<void>((_) {}, onError: (Object _) {}),
      if (ref.exists(display)) ref.read(display.notifier).refresh(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(stringsProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final detail = ref.watch(productDetailProvider(widget.productId));
    final bg = isDark ? AppColors.darkBackground : AppColors.surface;

    final loadingScreen = Scaffold(
      backgroundColor: bg,
      appBar: AppBar(title: Text(strings.productDetailTitle)),
      body: const Center(child: AppLoading(size: 220)),
    );

    Widget errorScreen(Object e) {
      final forbidden = _isForbidden(e);
      final notFound = _isNotFound(e);
      final terminal = notFound || forbidden;
      return Scaffold(
        backgroundColor: bg,
        appBar: AppBar(title: Text(strings.productDetailTitle)),
        body: AppEmptyState(
          icon: forbidden
              ? Icons.lock_outline_rounded
              : (notFound ? Icons.search_off_rounded : Icons.cloud_off_rounded),
          title: forbidden
              ? strings.productNoPermission
              : (notFound ? strings.productNotFound : strings.productLoadErrorTitle),
          description: terminal ? '' : strings.productLoadErrorDesc,
          actionText: terminal ? null : strings.retry,
          onAction: terminal ? null : () => ref.invalidate(productDetailProvider(widget.productId)),
        ),
      );
    }

    // skipError giữ dữ liệu cũ khi tải lại lỗi — TRỪ lỗi kết thúc: mất quyền / không còn sản phẩm thì không hiện dữ liệu cũ.
    if (detail is AsyncError && detail.hasValue && (_isForbidden(detail.error!) || _isNotFound(detail.error!))) {
      return errorScreen(detail.error!);
    }

    return detail.when(
      // Đang tải lại nền (dữ liệu cũ vẫn còn) thì giữ màn cũ, không chớp vòng xoay.
      skipLoadingOnRefresh: true,
      skipLoadingOnReload: true,
      // Tải lại lỗi (mất mạng) mà đã có dữ liệu ⇒ giữ màn cũ.
      skipError: true,
      loading: () => loadingScreen,
      error: (e, _) {
        // Đang thử lại từ màn lỗi ⇒ vòng xoay, không để bấm «Thử lại» chồng lượt.
        if (detail.isLoading) return loadingScreen;
        return errorScreen(e);
      },
      data: (p) => _ProductDetailView(product: p, strings: strings, background: bg, onReload: _reload),
    );
  }
}

class _ProductDetailView extends StatelessWidget {
  final ProductDetail product;
  final AppStrings strings;
  final Color background;
  final Future<void> Function() onReload;

  const _ProductDetailView({
    required this.product,
    required this.strings,
    required this.background,
    required this.onReload,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final onSurface = isDark ? AppColors.darkOnSurface : AppColors.onSurface;
    final muted = isDark ? AppColors.darkOnSurfaceVariant : AppColors.onSurfaceVariant;
    final surface = isDark ? AppColors.darkSurface : AppColors.surfaceContainerLowest;
    final merged = product.mergedInto;

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: background,
        // Thanh tiêu đề đứng yên ngoài NestedScrollView: trong SliverMainAxisGroup phần ghim chỉ ghim trong phạm vi nhóm ⇒
        // cuộn qua băng ảnh là trôi mất cả tiêu đề lẫn thanh tab (đo bằng ảnh chụp).
        appBar: AppBar(title: Text(product.identifyCode.isEmpty ? strings.productDetailTitle : product.identifyCode)),
        // Kéo để tải lại (link ảnh ký sẵn có hạn ~2 giờ — ảnh lỗi thì kéo xuống lấy link mới).
        body: AppRefreshIndicator(
          onRefresh: onReload,
          // Danh sách của tab nằm trong NestedScrollView (depth 0) → TabBarView (1) → CustomScrollView của tab (2): kéo quá
          // đầu chỉ phát ở depth 2 (đo trong widget test), depth 0 mặc định không bao giờ kích hoạt.
          notificationPredicate: (n) => n.depth == 2,
          child: NestedScrollView(
            // Thanh tab ghim bọc SliverOverlapAbsorber: nội dung tab không trượt dưới thanh tab — mỗi tab đặt
            // SliverOverlapInjector ở đầu (product_detail_tabs.dart).
            headerSliverBuilder: (ctx, _) => [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (merged != null)
                      Material(
                        color: AppColors.warningContainer,
                        child: InkWell(
                          onTap: () => context.push('/products/${merged.id}'),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                            child: Row(
                              children: [
                                const Icon(Icons.merge_type_rounded, color: AppColors.warning),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    strings.productMergedInto(merged.identifyCode ?? '#${merged.id}'),
                                    style: const TextStyle(color: Color(0xFF92400E), fontWeight: FontWeight.w600),
                                  ),
                                ),
                                const Icon(Icons.chevron_right_rounded, color: AppColors.warning),
                              ],
                            ),
                          ),
                        ),
                      ),
                    _HeroCarousel(product: product),
                    Container(
                      color: surface,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            product.sizeLine,
                            style: AppTypography.titleMedium(color: onSurface).copyWith(fontWeight: FontWeight.w700),
                          ),
                          if (product.name != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(product.name!, style: AppTypography.bodyMedium(color: muted)),
                            ),
                          const SizedBox(height: 6),
                          ProductStatusTags(
                            lifecycleLabel: product.lifecycleLabel,
                            lifecycleColor: product.lifecycleColor,
                            isNew: product.isNew,
                            strings: strings,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              SliverOverlapAbsorber(
                handle: NestedScrollView.sliverOverlapAbsorberHandleFor(ctx),
                sliver: SliverPersistentHeader(
                  pinned: true,
                  delegate: _TabBarDelegate(
                    TabBar(
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      labelColor: const Color(0xFF10B981),
                      indicatorColor: const Color(0xFF10B981),
                      unselectedLabelColor: muted,
                      tabs: [
                        Tab(text: strings.productTabPhotos),
                        Tab(text: strings.productTabInfo),
                        Tab(text: strings.productTabDisplay),
                      ],
                    ),
                    surface,
                  ),
                ),
              ),
            ],
            body: TabBarView(
              children: [
                ProductPhotosTab(product: product, strings: strings),
                ProductInfoTab(product: product, strings: strings),
                ProductDisplayPhotosTab(productId: product.id, strings: strings),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Băng ảnh to vuốt ngang + chấm chỉ trang; chạm mở trình xem toàn màn (có chia sẻ).
class _HeroCarousel extends StatefulWidget {
  final ProductDetail product;

  const _HeroCarousel({required this.product});

  @override
  State<_HeroCarousel> createState() => _HeroCarouselState();
}

class _HeroCarouselState extends State<_HeroCarousel> {
  int _page = 0;

  /// Tải lại chi tiết có thể ít ảnh hơn ⇒ kẹp chỉ trang về trong khoảng.
  @override
  void didUpdateWidget(covariant _HeroCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final count = widget.product.viewableAssets.length;
    if (_page >= count) _page = count == 0 ? 0 : count - 1;
  }

  @override
  Widget build(BuildContext context) {
    final assets = widget.product.viewableAssets;
    final flat = assets.where((a) => !a.isPanorama).toList();
    final height = MediaQuery.sizeOf(context).width.clamp(0, 420).toDouble();
    if (assets.isEmpty) {
      return SizedBox(height: height * 0.6, child: const ProductImage(url: null, iconSize: 56));
    }
    return SizedBox(
      height: height,
      child: Stack(
        children: [
          PageView.builder(
            itemCount: assets.length,
            onPageChanged: (i) => setState(() => _page = i),
            itemBuilder: (ctx, i) => GestureDetector(
              // Trang là ảnh panorama ⇒ trình xem 360°; ảnh thường ⇒ trình xem ảnh.
              onTap: () => assets[i].isPanorama
                  ? openProductPanorama(context, asset: assets[i], shareBaseName: widget.product.identifyCode)
                  : openProductImageViewer(
                      context,
                      // Chỉ ảnh phẳng — ảnh panorama mở bằng trình xem 360°.
                      items: [
                        for (final a in flat)
                          FullScreenImageItem(
                            url: a.imageUrl,
                            title: widget.product.identifyCode,
                            subtitle: a.kindName,
                          ),
                      ],
                      initialIndex: flat.indexOf(assets[i]),
                      shareBaseName: widget.product.identifyCode,
                    ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Khoá theo ảnh (id) + gapless: đổi link ký cùng ảnh không chớp; ảnh khác thì dựng mới.
                  ProductImage(
                    key: ValueKey(assets[i].id),
                    url: assets[i].imageUrl,
                    gapless: true,
                    fit: BoxFit.cover,
                    cacheWidth: 1080,
                    iconSize: 56,
                  ),
                  if (assets[i].isPanorama)
                    const Positioned(top: 12, right: 12, child: ProductPanoramaBadge(fontSize: 13)),
                ],
              ),
            ),
          ),
          if (assets.length > 1)
            Positioned(
              left: 0,
              right: 0,
              bottom: 10,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // Nhiều ảnh quá thì chấm tràn ⇒ tối đa 10 chấm, phần sau gộp vào chấm cuối.
                  for (var i = 0; i < assets.length.clamp(0, 10); i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: (i == _page || (i == 9 && _page >= 9)) ? 16 : 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: (i == _page || (i == 9 && _page >= 9)) ? const Color(0xFF10B981) : Colors.white70,
                        borderRadius: BorderRadius.circular(4),
                        boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 2)],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _TabBarDelegate extends SliverPersistentHeaderDelegate {
  final TabBar tabBar;
  final Color color;

  _TabBarDelegate(this.tabBar, this.color);

  @override
  double get minExtent => tabBar.preferredSize.height;

  @override
  double get maxExtent => tabBar.preferredSize.height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) =>
      Material(color: color, elevation: overlapsContent ? 1 : 0, child: tabBar);

  @override
  bool shouldRebuild(covariant _TabBarDelegate old) => old.tabBar != tabBar || old.color != color;
}
