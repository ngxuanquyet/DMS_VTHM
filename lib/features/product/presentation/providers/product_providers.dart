import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/network/api_client.dart';
import '../../../auth/presentation/viewmodels/auth_view_model.dart';
import '../../data/product_api_service.dart';
import '../../domain/entities/product_entities.dart';
import '../../domain/product_access.dart';
import '../../domain/product_filter.dart';

final productApiServiceProvider = Provider<ProductApiService>((ref) => ProductApiService(ref.read(apiClientProvider)));

/// Người đang đăng nhập được xem tab «Sản phẩm» không — theo `permissions` lưu lúc đăng nhập.
final productCatalogAccessProvider = Provider<bool>((ref) {
  final user = ref.watch(authViewModelProvider.select((s) => s.user));
  return canViewProductCatalog(user?.permissions, isSuperAdmin: user?.isSuperAdmin ?? false);
});

/// Trạng thái danh sách phân trang (cuộn vô hạn).
class PagedState<T> {
  final List<T> items;
  final int total;
  final int page;
  final bool hasMore;
  final bool loading;
  final bool loadingMore;
  final Object? error;
  final Object? loadMoreError;

  const PagedState({
    this.items = const [],
    this.total = 0,
    this.page = 0,
    this.hasMore = false,
    this.loading = true,
    this.loadingMore = false,
    this.error,
    this.loadMoreError,
  });
}

/// Tải trang 1 khi tạo, [loadMore] nối trang sau, [refresh] tải lại từ đầu. Lượt tải cũ trả về sau lượt mới bị bỏ.
/// [idOf] khử trùng khi nối trang (dữ liệu đổi giữa hai lượt làm một dòng rơi sang trang sau).
class PagedNotifier<T> extends StateNotifier<PagedState<T>> {
  final Future<ProductPage<T>> Function(int page) _fetch;
  final Object? Function(T item)? idOf;
  int _generation = 0;

  /// [autoLoad] false ⇒ đứng ở trạng thái «đang tải» chờ được dựng lại (bộ lọc chưa đọc xong bản lưu).
  PagedNotifier(this._fetch, {bool autoLoad = true, this.idOf}) : super(PagedState<T>()) {
    if (autoLoad) unawaited(refresh());
  }

  /// Tải lại từ trang 1. Trả false khi lỗi (kể cả notifier đã huỷ); lượt bị lượt mới thay ⇒ true (lượt mới tự báo).
  /// Lỗi mà ĐANG có dữ liệu (kéo tải lại khi mất mạng) ⇒ GIỮ nguyên nội dung đang xem, không thay bằng màn lỗi rỗng.
  Future<bool> refresh() async {
    final gen = ++_generation;
    final before = state;
    state = PagedState<T>(
        items: before.items,
        total: before.total,
        page: before.page,
        hasMore: before.hasMore,
        loading: true);
    try {
      final p = await _fetch(1);
      if (!mounted || gen != _generation) return true;
      state = PagedState<T>(
        items: p.items,
        total: p.total,
        page: p.currentPage,
        hasMore: p.hasMore,
        loading: false,
      );
      return true;
    } catch (e) {
      if (!mounted) return false;
      if (gen != _generation) return true;
      state = before.items.isEmpty
          ? PagedState<T>(loading: false, error: e)
          : PagedState<T>(
              items: before.items,
              total: before.total,
              page: before.page,
              hasMore: before.hasMore,
              loading: false);
      return false;
    }
  }

  Future<void> retryLoadMore() {
    final s = state;
    state = PagedState<T>(
        items: s.items, total: s.total, page: s.page, hasMore: s.hasMore, loading: false);
    return loadMore();
  }

  Future<void> loadMore() async {
    final s = state;
    // Lần tải thêm trước lỗi ⇒ dừng tự tải khi cuộn (khỏi bắn lỗi liên tục) — người dùng chạm [retryLoadMore].
    if (s.loading || s.loadingMore || !s.hasMore || s.error != null || s.loadMoreError != null) return;
    final gen = _generation;
    state = PagedState<T>(
        items: s.items,
        total: s.total,
        page: s.page,
        hasMore: s.hasMore,
        loading: false,
        loadingMore: true);
    try {
      final p = await _fetch(s.page + 1);
      if (!mounted || gen != _generation) return;
      // Máy chủ không tiến trang (trả lại trang cũ / kẹp về trang cuối) ⇒ dừng, không nối (tránh lặp vô hạn).
      if (p.currentPage <= s.page) {
        state = PagedState<T>(
            items: s.items, total: p.total, page: s.page, hasMore: false, loading: false);
        return;
      }
      final key = idOf;
      final seen = key == null ? null : s.items.map(key).toSet();
      final fresh = seen == null ? p.items : p.items.where((e) => seen.add(key!(e))).toList();
      state = PagedState<T>(
        items: [...s.items, ...fresh],
        total: p.total,
        page: p.currentPage,
        hasMore: p.hasMore && p.items.isNotEmpty,
        loading: false,
      );
    } catch (e) {
      if (!mounted || gen != _generation) return;
      state = PagedState<T>(
          items: s.items,
          total: s.total,
          page: s.page,
          hasMore: s.hasMore,
          loading: false,
          loadMoreError: e);
    }
  }
}

/// Bộ lọc đang áp dụng + cờ đã đọc xong bản lưu máy ([ready]) — danh sách chờ cờ này để không tải hai lượt khi mở app.
class ProductFilterState {
  final ProductFilter filter;
  final bool ready;

  const ProductFilterState(this.filter, {this.ready = true});
}

class ProductFilterNotifier extends StateNotifier<ProductFilterState> {
  static const String prefsKey = 'dms_product_catalog_filter_v1';

  ProductFilterNotifier() : super(const ProductFilterState(ProductFilter.empty, ready: false)) {
    _load();
  }

  Future<void> _load() async {
    var filter = ProductFilter.empty;
    try {
      final raw = (await SharedPreferences.getInstance()).getString(prefsKey);
      if (raw != null) filter = ProductFilter.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } catch (_) {}
    // Người dùng đã áp dụng bộ lọc trong lúc chờ đọc bản lưu ⇒ giữ lựa chọn mới, không đè bằng bản lưu cũ.
    if (mounted && !state.ready) state = ProductFilterState(filter.copyWith(q: state.filter.q));
  }

  void setQuery(String q) {
    if (q.trim() == state.filter.q.trim()) return;
    state = ProductFilterState(state.filter.copyWith(q: q.trim()), ready: state.ready);
  }

  /// Đổi tiêu chí lọc (giữ từ khoá) và lưu máy cho lần mở sau.
  void apply(ProductFilter criteria) {
    final next = criteria.copyWith(q: state.filter.q);
    state = ProductFilterState(next, ready: true);
    unawaited(_save(next));
  }

  Future<void> _save(ProductFilter f) async {
    try {
      await (await SharedPreferences.getInstance()).setString(prefsKey, jsonEncode(f.toJson()));
    } catch (_) {}
  }
}

final productFilterProvider =
    StateNotifierProvider<ProductFilterNotifier, ProductFilterState>((ref) => ProductFilterNotifier());

/// Danh sách sản phẩm theo bộ lọc hiện tại — đổi bộ lọc là dựng lại (tải trang 1).
final productListProvider = StateNotifierProvider<PagedNotifier<ProductRow>, PagedState<ProductRow>>((ref) {
  final fs = ref.watch(productFilterProvider);
  final api = ref.read(productApiServiceProvider);
  return PagedNotifier<ProductRow>((page) => api.list(fs.filter, page: page), autoLoad: fs.ready, idOf: (r) => r.id);
});

/// Giá trị cho tấm lọc — tải một lần, lỗi thì tấm lọc cho thử lại (`ref.invalidate`).
final productFilterOptionsProvider =
    FutureProvider<ProductFilterOptions>((ref) => ref.read(productApiServiceProvider).filterOptions());

/// Kiểu xem danh sách: lưới 2 cột (true) / dòng (false), nhớ trên máy.
class ProductGridModeNotifier extends StateNotifier<bool> {
  static const String prefsKey = 'dms_product_catalog_grid_view';

  ProductGridModeNotifier() : super(true) {
    SharedPreferences.getInstance().then((p) {
      final v = p.getBool(prefsKey);
      if (v != null && mounted) state = v;
    }).catchError((_) {});
  }

  void toggle() {
    state = !state;
    final v = state;
    SharedPreferences.getInstance().then((p) => p.setBool(prefsKey, v)).catchError((_) => false);
  }
}

final productGridModeProvider =
    StateNotifierProvider<ProductGridModeNotifier, bool>((ref) => ProductGridModeNotifier());

final productDetailProvider =
    FutureProvider.autoDispose.family<ProductDetail, int>((ref, id) => ref.read(productApiServiceProvider).detail(id));

final productDisplayPhotosProvider = StateNotifierProvider.autoDispose
    .family<PagedNotifier<ProductDisplayPhotoRow>, PagedState<ProductDisplayPhotoRow>, int>((ref, id) {
  final api = ref.read(productApiServiceProvider);
  return PagedNotifier((page) => api.displayPhotos(id, page: page), idOf: (r) => r.id);
});
