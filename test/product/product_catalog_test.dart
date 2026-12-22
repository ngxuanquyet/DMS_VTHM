import 'dart:async';

import 'package:curved_navigation_bar/curved_navigation_bar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:panorama_viewer/panorama_viewer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/localization/app_language.dart';
import 'package:vthm_dms/core/localization/app_strings.dart';
import 'package:vthm_dms/core/widgets/bottom_nav_bar.dart';
import 'package:vthm_dms/features/product/domain/entities/product_entities.dart';
import 'package:vthm_dms/features/product/domain/product_access.dart';
import 'package:vthm_dms/features/product/domain/product_filter.dart';
import 'package:vthm_dms/features/product/presentation/product_strings.dart';
import 'package:vthm_dms/features/product/presentation/providers/product_providers.dart';
import 'package:vthm_dms/core/widgets/app_fullscreen_image_viewer.dart';
import 'package:vthm_dms/features/product/presentation/screens/product_detail_screen.dart';
import 'package:vthm_dms/features/product/presentation/screens/product_panorama_screen.dart';
import 'package:vthm_dms/features/product/presentation/screens/products_screen.dart';
import 'package:vthm_dms/features/product/presentation/widgets/product_card.dart';
import 'package:vthm_dms/features/product/presentation/widgets/product_common.dart';
import 'package:vthm_dms/features/product/presentation/widgets/product_detail_tabs.dart';
import 'package:vthm_dms/features/product/presentation/widgets/product_filter_sheet.dart';
import 'package:vthm_dms/features/product/presentation/widgets/product_share_button.dart';

import '../helpers/fake_inter_fonts.dart';

/// Tab «Sản phẩm» (#26951).
void main() {
  group('Thanh tab: vị trí nút ↔ chỉ số nhánh', () {
    test('có quyền: 6 nút, Sản phẩm đứng thứ 4', () {
      expect(visibleNavBranches(showProducts: true), [0, 1, 2, 3, 4, 5]);
      expect(NavBranch.paths[NavBranch.products], '/products');
    });

    test('không quyền: 5 nút, Biểu mẫu / Cá nhân GIỮ chỉ số nhánh 4 / 5', () {
      final b = visibleNavBranches(showProducts: false);
      expect(b, [0, 1, 2, 4, 5]);
      expect(NavBranch.paths[b[3]], '/forms');
      expect(NavBranch.paths[b[4]], '/profile');
    });

    Future<int> tapIcon(WidgetTester tester, {required bool access, required IconData icon, int current = 0}) async {
      var tapped = -1;
      await tester.pumpWidget(ProviderScope(
        overrides: [productCatalogAccessProvider.overrideWithValue(access)],
        child: MaterialApp(
          home: Scaffold(
            bottomNavigationBar: VthmBottomNavBar(currentIndex: current, onTap: (i) => tapped = i),
          ),
        ),
      ));
      // Thanh cong bỏ qua cú bấm khi đang chạy hiệu ứng (lần dựng trước để lại vị trí khác) ⇒ chờ ổn định.
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(icon));
      await tester.pump(const Duration(milliseconds: 400));
      return tapped;
    }

    testWidgets('có quyền: bấm nút Sản phẩm ⇒ nhánh 3, bấm Biểu mẫu ⇒ nhánh 4', (tester) async {
      expect(await tapIcon(tester, access: true, icon: Icons.grid_view_rounded), NavBranch.products);
      expect(find.byType(CurvedNavigationBar), findsOneWidget);
      expect(await tapIcon(tester, access: true, icon: Icons.assignment_rounded), NavBranch.forms);
    });

    testWidgets('không quyền: không có nút Sản phẩm; Biểu mẫu ⇒ nhánh 4, Cá nhân ⇒ nhánh 5', (tester) async {
      expect(await tapIcon(tester, access: false, icon: Icons.assignment_rounded), NavBranch.forms);
      expect(find.byIcon(Icons.grid_view_rounded), findsNothing);
      expect(await tapIcon(tester, access: false, icon: Icons.person_rounded, current: NavBranch.forms),
          NavBranch.profile);
    });

    testWidgets('không quyền + đang ở nhánh Cá nhân (5) ⇒ thanh cong đứng ở nút thứ 5 (vị trí 4)', (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [productCatalogAccessProvider.overrideWithValue(false)],
        child: const MaterialApp(
          home: Scaffold(bottomNavigationBar: VthmBottomNavBar(currentIndex: NavBranch.profile)),
        ),
      ));
      expect(tester.widget<CurvedNavigationBar>(find.byType(CurvedNavigationBar)).index, 4);
    });
  });

  group('Quyền xem', () {
    test('route gác, * và super admin', () {
      expect(canViewProductCatalog(['/dms/product-catalog/index']), isTrue);
      expect(canViewProductCatalog(['*']), isTrue);
      expect(canViewProductCatalog(const [], isSuperAdmin: true), isTrue);
      expect(canViewProductCatalog(['/dms/product-catalog/view']), isFalse);
      expect(canViewProductCatalog(null), isFalse);
    });
  });

  group('Nhãn khoảng tồn (như Connect)', () {
    const bands = ProductStockBands(high: 1000, mid: 500, low: 100);
    const vi = AppStrings(AppLanguage.vi);

    test('bốn khoảng', () {
      expect(vi.stockBandLabel('gt1000', bands), '≥ 1000 m²');
      expect(vi.stockBandLabel('500_1000', bands), '500–1000 m²');
      expect(vi.stockBandLabel('lt500', bands), '100–500 m²');
      expect(vi.stockBandLabel('low', bands), 'Sắp hết');
    });

    test('thiếu band ⇒ Hết hàng; tiếng Anh', () {
      expect(vi.stockBandLabel(null, bands), 'Hết hàng');
      expect(const AppStrings(AppLanguage.en).stockBandLabel('low', bands), 'Running low');
    });

    test('đọc tồn kho theo mã hàng → lô màu → phẩm cấp (khớp Connect) + cờ cập nhật', () {
      final d = ProductDetail.fromJson({
        'id': 1,
        'identify_code': 'X',
        'stock': _stockJson,
        'stock_bands': {'high': 1000, 'mid': 500, 'low': 100},
        'stock_refreshed_at': '2026-12-14 13:07:34',
        'stock_stale': true,
        'stock_unavailable': false,
      });
      expect(d.stock.map((i) => i.itemCode), ['19101820677', '19139820670']);
      expect(d.stock.first.itemName, 'Gạch 300X600, mã 82067');
      expect(d.stock.first.shades.map((sh) => sh.shade), ['05', '']);
      expect(d.stock.first.shades.first.grades.map((g) => g.code), ['L1', 'LB']);
      expect(vi.stockBandLabel(d.stock.first.shades.first.grades.first.band, d.stockBands), '100–500 m²');
      expect(vi.stockBandLabel(d.stock.last.shades.single.grades.single.band, d.stockBands), '≥ 1000 m²');
      expect(d.stockRefreshedAt, '2026-12-14 13:07:34');
      expect(d.stockStale, isTrue);
      expect(d.stockUnavailable, isFalse);
    });
  });

  group('Nhóm Tồn kho (tab Thông tin)', () {
    Future<void> pumpStock(WidgetTester tester, Map<String, dynamic> extra, {double scale = 1}) async {
      fakeInterFonts();
      final d = ProductDetail.fromJson({
        'id': 1,
        'identify_code': 'X',
        'stock_bands': {'high': 1000, 'mid': 500, 'low': 100},
        ...extra,
      });
      await tester.pumpWidget(MaterialApp(
        builder: (ctx, child) =>
            MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
        home: Scaffold(
          body: SingleChildScrollView(child: ProductStockSection(product: d, strings: const AppStrings(AppLanguage.vi))),
        ),
      ));
    }

    testWidgets('mã hàng + lô màu + phẩm cấp → khoảng; lô rỗng ⇒ «Không lô màu»; giờ cập nhật + số liệu cũ', (tester) async {
      await pumpStock(tester, {'stock': _stockJson, 'stock_refreshed_at': '2026-12-14 13:07:34', 'stock_stale': true});
      expect(find.textContaining('19101820677', findRichText: true), findsOneWidget);
      expect(find.text('Lô màu 05'), findsOneWidget);
      expect(find.text('Không lô màu'), findsOneWidget);
      expect(find.text('Loại 1: 100–500 m² · Loại B: Sắp hết'), findsOneWidget);
      expect(find.text('Loại 1: ≥ 1000 m²'), findsOneWidget);
      expect(find.text('Cập nhật lúc 13:07 14/12 (số liệu cũ — kho đang làm mới)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('lô màu không còn phẩm cấp / mã không còn lô / mã thiếu item_code bị bỏ ⇒ «Hết hàng»', (tester) async {
      await pumpStock(tester, {
        'stock': [
          {
            'item_code': 'A',
            'shades': [
              {'shade': '05', 'grades': []}
            ],
          },
          {'item_code': 'B', 'shades': []},
          {
            'item_name': 'thiếu mã',
            'shades': [
              {
                'shade': '01',
                'grades': [
                  {'code': 'L1', 'band': 'low'}
                ],
              }
            ],
          },
        ],
      });
      expect(find.text('Hết hàng'), findsOneWidget);
      expect(find.textContaining('Lô màu', findRichText: true), findsNothing);
    });

    testWidgets('giờ cập nhật có múi giờ ⇒ đổi về giờ máy; không đọc được ⇒ chuỗi gốc; stale không giờ ⇒ câu riêng',
        (tester) async {
      await pumpStock(tester, {'stock': _stockJson, 'stock_refreshed_at': '2026-12-14 06:07:34+00'});
      final local = DateTime.utc(2026, 12, 14, 6, 7, 34).toLocal();
      String two(int v) => v.toString().padLeft(2, '0');
      expect(find.text('Cập nhật lúc ${two(local.hour)}:${two(local.minute)} ${two(local.day)}/${two(local.month)}'),
          findsOneWidget);
      await pumpStock(tester, {'stock': _stockJson, 'stock_refreshed_at': 'hôm qua'});
      expect(find.text('Cập nhật lúc hôm qua'), findsOneWidget);
      await pumpStock(tester, {'stock': _stockJson, 'stock_stale': true});
      expect(find.text('Số liệu tồn kho có thể đã cũ — kho đang làm mới'), findsOneWidget);
      expect(find.textContaining('(số liệu cũ', findRichText: true), findsNothing);
    });

    testWidgets('chữ to 2× trên màn 390px ⇒ không tràn', (tester) async {
      tester.view.physicalSize = const Size(390, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpStock(tester, {'stock': _stockJson, 'stock_refreshed_at': '2026-12-14 13:07:34', 'stock_stale': true},
          scale: 2);
      expect(tester.takeException(), isNull);
      expect(find.text('Không lô màu'), findsOneWidget);
    });

    testWidgets('stock rỗng ⇒ «Hết hàng»; unavailable ⇒ «Chưa đọc được tồn kho»', (tester) async {
      await pumpStock(tester, {'stock': []});
      expect(find.text('Hết hàng'), findsOneWidget);
      await pumpStock(tester, {'stock': [], 'stock_unavailable': true});
      expect(find.text('Chưa đọc được tồn kho, thử lại sau'), findsOneWidget);
      expect(find.text('Hết hàng'), findsNothing);
    });
  });

  group('Query bộ lọc', () {
    test('mảng key[], công tắc =1, bỏ ô trống, phân trang', () {
      final f = const ProductFilter(q: ' 6801 ')
          .withFacet(ProductFacet.brand, ['VGC', 'TKC'])
          .withFacet(ProductFacet.collection, ['3'])
          .withFacet(ProductFacet.size, [])
          .withToggle(ProductToggle.selling, true)
          .withToggle(ProductToggle.isPlating, true);
      final q = f.toQuery(page: 2);
      expect(q, {
        'q': '6801',
        'brand_code[]': ['VGC', 'TKC'],
        'collection_id[]': ['3'],
        'selling': 1,
        'is_plating': 1,
        'page': 2,
        'per-page': 20,
      });
      // Dio mặc định ListFormat.multi ⇒ lặp khoá cho từng giá trị.
      final encoded = Uri.decodeQueryComponent(Transformer.urlEncodeQueryMap(q));
      expect(encoded, contains('brand_code[]=VGC&brand_code[]=TKC'));
      expect(encoded, contains('collection_id[]=3'));
      expect(encoded, isNot(contains('size_code')));
      expect(f.activeCount, 5);
    });

    test('lưu / đọc lại bỏ từ khoá; xoá hết giữ từ khoá', () {
      final f = const ProductFilter(q: 'abc')
          .withFacet(ProductFacet.color, ['Xám'])
          .withToggle(ProductToggle.hasImage, true);
      final back = ProductFilter.fromJson(f.toJson());
      expect(back.q, '');
      expect(back.valuesOf(ProductFacet.color), ['Xám']);
      expect(back.toggles, {ProductToggle.hasImage});
      final cleared = f.clearCriteria();
      expect(cleared.q, 'abc');
      expect(cleared.activeCount, 0);
    });
  });

  group('Ghép theo bộ (#27483)', () {
    test('query set_mode / set_of; đếm tiêu chí; xoá hết bỏ cả hai; đổi lọc khác không làm mất', () {
      final f = ProductFilter.empty
          .withSetMode(ProductSetMode.has)
          .withSetOf(' 93202 ')
          .withToggle(ProductToggle.selling, true)
          .withFacet(ProductFacet.color, ['Xám'])
          .copyWith(q: 'a');
      final q = f.toQuery();
      expect(q['set_mode'], 'has');
      expect(q['set_of'], '93202');
      expect(f.activeCount, 4);
      expect(f.withSetMode(ProductSetMode.single).toQuery()['set_mode'], 'single');
      final bo = f.withSetMode(null).withSetOf('  ').toQuery();
      expect(bo.containsKey('set_mode'), isFalse);
      expect(bo.containsKey('set_of'), isFalse);
      expect(f.clearCriteria().activeCount, 0);
    });

    test('lưu / đọc lại; giá trị lạ và bản lưu cũ ⇒ không lọc', () {
      final f = ProductFilter.empty.withSetMode(ProductSetMode.single).withSetOf('93202');
      final back = ProductFilter.fromJson(f.toJson());
      expect(back.setMode, ProductSetMode.single);
      expect(back.setOf, '93202');
      for (final j in [<String, dynamic>{}, {'set_mode': 'x', 'set_of': 5}]) {
        final la = ProductFilter.fromJson(j);
        expect(la.setMode, isNull);
        expect(la.setOf, '');
      }
    });

    testWidgets('tấm lọc: chọn Có bộ ghép + gõ mã ⇒ Áp dụng trả đúng; Xoá hết xoá cả ô gõ; bàn phím mở không tràn', (tester) async {
      tester.view.physicalSize = const Size(390 * 3, 780 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      ProductFilter? kq;
      await tester.pumpWidget(ProviderScope(
        overrides: [productFilterOptionsProvider.overrideWith((ref) async => ProductFilterOptions.fromJson(const {}))],
        child: MaterialApp(
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () async => kq = await showProductFilterSheet(c, ProductFilter.empty.withSetOf('111')),
              child: const Text('mở'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('mở'));
      await tester.pumpAndSettle();
      expect(find.text('111'), findsOneWidget);
      await tester.tap(find.text('Xoá hết'));
      await tester.pumpAndSettle();
      expect(find.text('111'), findsNothing);
      await tester.tap(find.text('Mẫu lẻ'));
      await tester.pump();
      await tester.tap(find.text('Có bộ ghép'));
      await tester.enterText(find.byType(TextField), '93202');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getBottomLeft(find.text('Áp dụng (2)')).dy, lessThan(480));
      await tester.tap(find.text('Áp dụng (2)'));
      await tester.pumpAndSettle();
      expect(kq!.setMode, ProductSetMode.has);
      expect(kq!.setOf, '93202');
    });
  });

  group('Chia sẻ: link ảnh hết hạn', () {
    test('404 (designlib/img chữ ký sai / hết hạn) cùng 401/403/410 ⇒ «Ảnh đã hết hạn»; mã khác ⇒ lỗi chia sẻ thường', () {
      for (final c in [401, 403, 404, 410]) {
        expect(isExpiredImageLinkStatus(c), isTrue, reason: '$c');
      }
      for (final c in [null, 400, 500, 502, 503]) {
        expect(isExpiredImageLinkStatus(c), isFalse, reason: '$c');
      }
    });
  });

  group('Hiển thị', () {
    test('màu trạng thái theo tên Bootstrap; lạ ⇒ xám', () {
      expect(statusColor('success'), const Color(0xFF198754));
      expect(statusColor('danger'), const Color(0xFFDC3545));
      expect(statusColor('secondary'), statusColor('khong-biet'));
    });

    test('ngày có múi giờ +07 đổi về giờ máy', () {
      final expected = DateTime.utc(2026, 12, 7, 9, 23).toLocal();
      String two(int v) => v.toString().padLeft(2, '0');
      expect(productFormatDate('2026-12-07 16:23:17+07'),
          '${two(expected.day)}/${two(expected.month)}/${expected.year} ${two(expected.hour)}:${two(expected.minute)}');
      expect(productFormatDate('2025-03-01', withTime: false), '01/03/2025');
    });
  });

  group('Cuộn vô hạn (PagedNotifier)', () {
    ProductPage<ProductRow> page(int current, int pageCount, List<int> ids) => ProductPage(
          items: [for (final id in ids) ProductRow(id: id, identifyCode: 'M$id')],
          total: 100,
          currentPage: current,
          pageCount: pageCount,
        );

    test('lấy trang từ meta.currentPage, khử trùng theo id', () async {
      final pages = {1: page(1, 3, [1, 2]), 2: page(2, 3, [2, 3])};
      final n = PagedNotifier<ProductRow>((p) async => pages[p]!, idOf: (r) => r.id);
      await pumpEventQueue();
      await n.loadMore();
      expect(n.state.items.map((r) => r.id), [1, 2, 3]);
      expect(n.state.page, 2);
      expect(n.state.hasMore, isTrue);
    });

    test('máy chủ không tiến trang (currentPage <= trang đang có) ⇒ dừng, không nối', () async {
      var calls = 0;
      final n = PagedNotifier<ProductRow>((p) async {
        calls++;
        // Trang 2 bị kẹp về trang 1 (vd per-page đổi / dữ liệu co lại).
        return page(1, 3, [1, 2]);
      }, idOf: (r) => r.id);
      await pumpEventQueue();
      await n.loadMore();
      expect(n.state.items.map((r) => r.id), [1, 2]);
      expect(n.state.hasMore, isFalse);
      await n.loadMore();
      expect(calls, 2, reason: 'đã dừng thì cuộn tiếp không gọi thêm');
    });

    test('tải lại lỗi khi ĐANG có dữ liệu ⇒ giữ nguyên nội dung, không thành màn lỗi', () async {
      var fail = false;
      final n = PagedNotifier<ProductRow>((p) async {
        if (fail) throw Exception('mất mạng');
        return page(p, 3, [p * 10 + 1, p * 10 + 2]);
      }, idOf: (r) => r.id);
      await pumpEventQueue();
      await n.loadMore();
      fail = true;
      expect(await n.refresh(), isFalse);
      expect(n.state.items.map((r) => r.id), [11, 12, 21, 22]);
      expect(n.state.page, 2);
      expect(n.state.hasMore, isTrue);
      expect(n.state.total, 100);
      expect(n.state.error, isNull);
      expect(n.state.loading, isFalse);
    });

    test('lượt tải lại bị lượt mới thay rồi mới lỗi ⇒ KHÔNG báo thất bại, không đụng state', () async {
      final slow = Completer<ProductPage<ProductRow>>();
      var call = 0;
      final n = PagedNotifier<ProductRow>((p) {
        call++;
        if (call == 2) return slow.future; // lượt bị thay
        return Future.value(page(1, 1, [call]));
      }, idOf: (r) => r.id);
      await pumpEventQueue();
      final first = n.refresh();
      expect(await n.refresh(), isTrue);
      slow.completeError(Exception('mất mạng'));
      expect(await first, isTrue);
      expect(n.state.items.map((r) => r.id), [3]);
      expect(n.state.error, isNull);
    });

    test('notifier đã huỷ trong lúc tải lại lỗi ⇒ trả false', () async {
      final slow = Completer<ProductPage<ProductRow>>();
      var call = 0;
      final n = PagedNotifier<ProductRow>((p) => ++call == 1 ? Future.value(page(1, 1, [1])) : slow.future);
      await pumpEventQueue();
      final pending = n.refresh();
      n.dispose();
      slow.completeError(Exception('mất mạng'));
      expect(await pending, isFalse);
    });

    test('tải lỗi khi CHƯA có dữ liệu ⇒ trạng thái lỗi', () async {
      final n = PagedNotifier<ProductRow>((p) async => throw Exception('mất mạng'));
      await pumpEventQueue();
      expect(n.state.error, isNotNull);
      expect(n.state.items, isEmpty);
    });

  });

  group('Bộ lọc lưu máy', () {
    test('áp dụng trước khi đọc xong bản lưu ⇒ GIỮ lựa chọn mới', () async {
      SharedPreferences.setMockInitialValues({
        ProductFilterNotifier.prefsKey: '{"facets":{"color":["Xám"]},"toggles":["selling"]}',
      });
      final n = ProductFilterNotifier();
      n.apply(ProductFilter.empty.withToggle(ProductToggle.newOnly, true));
      await pumpEventQueue();
      expect(n.state.filter.toggles, {ProductToggle.newOnly});
      expect(n.state.filter.valuesOf(ProductFacet.color), isEmpty);
    });

    test('không thao tác gì ⇒ đọc bản lưu', () async {
      SharedPreferences.setMockInitialValues({
        ProductFilterNotifier.prefsKey: '{"facets":{"color":["Xám"]},"toggles":["selling"]}',
      });
      final n = ProductFilterNotifier();
      await pumpEventQueue();
      expect(n.state.ready, isTrue);
      expect(n.state.filter.valuesOf(ProductFacet.color), ['Xám']);
    });
  });

  testWidgets('chi tiết: kéo để tải lại gọi lại API (danh sách tab nằm ở depth 2 của NestedScrollView)', (tester) async {
    SharedPreferences.setMockInitialValues({});
    var calls = 0;
    final d = ProductDetail.fromJson({
      'id': 1,
      'identify_code': 'VITTO.800X800UP.00801',
      'stock': _stockJson,
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [
        productDetailProvider.overrideWith((ref, id) async {
          calls++;
          return d;
        }),
      ],
      child: const MaterialApp(home: ProductDetailScreen(productId: 1)),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(calls, 1);
    await tester.fling(find.byType(NestedScrollView), const Offset(0, 400), 1000);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(calls, 2);
  });

  testWidgets('thẻ lưới: cỡ chữ PHI TUYẾN (chữ nhỏ x2, chữ lớn x1.5) ⇒ không tràn, nhãn không bị cắt', (tester) async {
    fakeInterFonts();
    const scaler = _NonLinearScaler();
    const cell = 180.0;
    final height = cell + gridTextExtent(scaler);
    const row = ProductRow(
      id: 1,
      identifyCode: 'PERFETTO.300X600UP.25525',
      designCode: '25525',
      brandName: 'XT2_PERFETTO',
      sizeCode: '300X600',
      enamelName: 'High Glossy',
      lifecycleLabel: 'Đang kinh doanh',
      lifecycleColor: 'success',
      isNew: true,
    );
    await tester.pumpWidget(MaterialApp(
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: scaler), child: child!),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            key: const ValueKey('cell'),
            width: cell,
            height: height,
            child: ProductGridCard(row: row, strings: const AppStrings(AppLanguage.vi), onTap: () {}),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull, reason: 'không có lỗi tràn');
    final cellRect = tester.getRect(find.byKey(const ValueKey('cell')));
    for (final e in find.byType(ProductTag).evaluate()) {
      final r = tester.getRect(find.byWidget(e.widget));
      expect(r.bottom, lessThanOrEqualTo(cellRect.bottom), reason: 'nhãn nằm trọn trong ô');
    }
    // Chiều cao tính sẵn KHÔNG phải scale một tổng: chữ nhỏ (≤14) x2 phải lớn hơn tổng x1.5.
    expect(gridTextExtent(scaler), greaterThan(gridTextExtent(const TextScaler.linear(1.5))));
  });

  testWidgets('ô tìm: gõ ký tự đầu (hiện nút xoá) KHÔNG đổi chiều cao ô', (tester) async {
    fakeInterFonts();
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
      overrides: [
        productListProvider.overrideWith((ref) => PagedNotifier<ProductRow>(
              (p) async => const ProductPage(items: [], total: 0, currentPage: 1, pageCount: 1),
            )),
      ],
      child: const MaterialApp(home: ProductsScreen()),
    ));
    await tester.pump();
    final before = tester.getSize(find.byType(TextField)).height;
    expect(find.byIcon(Icons.clear_rounded), findsNothing);
    await tester.enterText(find.byType(TextField), 'v');
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byIcon(Icons.clear_rounded), findsOneWidget);
    expect(tester.getSize(find.byType(TextField)).height, before);
  });

  group('Ảnh 360°', () {
    test('đọc view_url; panorama CHỈ khi kind=panorama VÀ có view_url', () {
      final pano = ProductAsset.fromJson(
          {'id': 1, 'kind': 'panorama', 'kind_name': 'Ảnh panorama 360°', 'large_url': '/l.jpg', 'view_url': '/v.jpg'});
      expect(pano.viewUrl, '/v.jpg');
      expect(pano.imageUrl, '/l.jpg', reason: 'xem phẳng / chia sẻ dùng bản phẳng');
      expect(pano.isPanorama, isTrue);
      expect(ProductAsset.fromJson({'id': 2, 'kind': 'panorama', 'large_url': '/l.jpg'}).isPanorama, isFalse,
          reason: 'thiếu view_url ⇒ ảnh thường');
      expect(ProductAsset.fromJson({'id': 3, 'kind': 'face', 'view_url': '/v.jpg'}).isPanorama, isFalse);
    });

    Future<void> pumpDetail(WidgetTester tester, List<Map<String, dynamic>> assets) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(400, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final d = ProductDetail.fromJson({'id': 1, 'identify_code': 'X.1', 'assets': assets});
      await tester.pumpWidget(ProviderScope(
        overrides: [productDetailProvider.overrideWith((ref, id) async => d)],
        child: const MaterialApp(home: ProductDetailScreen(productId: 1)),
      ));
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('tab Ảnh: chạm ô panorama ⇒ trình xem 360°; ô ảnh thường ⇒ trình xem ảnh', (tester) async {
      await pumpDetail(tester, [
        {'id': 1, 'kind': 'face', 'kind_name': 'Ảnh mặt', 'large_url': '/a.jpg'},
        {'id': 2, 'kind': 'panorama', 'kind_name': 'Ảnh panorama 360°', 'large_url': '/p.jpg', 'view_url': '/v.jpg'},
      ]);
      expect(find.text('Ảnh panorama 360° (1)'), findsOneWidget);
      // Huy hiệu: băng ảnh đầu (trang panorama — chưa hiện vì trang đầu là ảnh mặt) + ô tab Ảnh.
      await tester.tap(find.byType(ProductPanoramaBadge).last);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(ProductPanoramaScreen), findsOneWidget);
      expect(find.byType(AppFullScreenImageViewer), findsNothing);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byType(ProductImage).at(1)); // ô đầu của tab Ảnh (0 = băng ảnh)
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(AppFullScreenImageViewer), findsOneWidget);
      expect(find.byType(ProductPanoramaScreen), findsNothing);
    });

    testWidgets('trình xem 360° chỉ kéo tay: sensorControl none, không có nút xoay theo điện thoại', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final png = MemoryImage(img.encodePng(img.Image(width: 4, height: 2)));
      const asset = ProductAsset(id: 1, kind: 'panorama', largeUrl: '/p.jpg', viewUrl: '/v.jpg');
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          home: ProductPanoramaScreen(asset: asset, shareBaseName: 'X', imageFor: (_) => png),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
      await tester.pump();
      expect(tester.widget<PanoramaViewer>(find.byType(PanoramaViewer)).sensorControl, SensorControl.none);
      expect(find.byIcon(Icons.screen_lock_rotation_rounded), findsNothing);
      expect(find.byIcon(Icons.screen_rotation_rounded), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('kind=panorama nhưng thiếu view_url ⇒ không huy hiệu, mở trình xem ảnh thường', (tester) async {
      await pumpDetail(tester, [
        {'id': 2, 'kind': 'panorama', 'kind_name': 'Ảnh panorama 360°', 'large_url': '/p.jpg'},
      ]);
      expect(find.byType(ProductPanoramaBadge), findsNothing);
      await tester.tap(find.byType(ProductImage).last);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(AppFullScreenImageViewer), findsOneWidget);
      expect(find.byType(ProductPanoramaScreen), findsNothing);
    });
  });
}

class _NonLinearScaler extends TextScaler {
  const _NonLinearScaler();

  @override
  double scale(double fontSize) => fontSize <= 14 ? fontSize * 2 : fontSize * 1.5;

  @override
  double get textScaleFactor => 2;
}

/// Tồn kho mẫu theo hợp đồng mới (mã hàng → lô màu → phẩm cấp); lô thứ hai của mã đầu không chia lô màu.
const _stockJson = [
  {
    'item_code': '19101820677',
    'item_name': 'Gạch 300X600, mã 82067',
    'shades': [
      {
        'shade': '05',
        'grades': [
          {'code': 'L1', 'name': 'Loại 1', 'band': 'lt500'},
          {'code': 'LB', 'name': 'Loại B', 'band': 'low'},
        ],
      },
      {
        'shade': '',
        'grades': [
          {'code': 'L1', 'name': 'Loại 1', 'band': 'low'},
        ],
      },
    ],
  },
  {
    'item_code': '19139820670',
    'item_name': 'Gạch 300X600, mã 82067 (lô B)',
    'shades': [
      {
        'shade': '07',
        'grades': [
          {'code': 'L1', 'name': 'Loại 1', 'band': 'gt1000'},
        ],
      },
    ],
  },
];
