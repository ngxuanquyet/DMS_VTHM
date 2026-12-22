import '../../../core/localization/app_strings.dart';
import '../domain/entities/product_entities.dart';
import '../domain/product_filter.dart';

/// Chuỗi tab «Sản phẩm» (#26951) — cùng cơ chế [AppStrings] (`stringsProvider`), tách file riêng của phân hệ để khỏi
/// phình `app_strings.dart` dùng chung.
extension ProductStrings on AppStrings {
  String _t(String vi, String en) => isVietnamese ? vi : en;

  String get navProducts => _t('Sản phẩm', 'Products');
  String get productScreenTitle => _t('Sản phẩm', 'Products');
  String get productScreenSubtitle => _t('Tra cứu Thư viện mẫu', 'Sample library lookup');
  String get productSearchHint => _t('Tìm mã, tên mẫu...', 'Search code, name...');
  String get productFilter => _t('Lọc', 'Filter');
  String get productGridView => _t('Xem dạng lưới', 'Grid view');
  String get productListView => _t('Xem dạng danh sách', 'List view');
  String productCount(int n) => _t('$n mẫu', '$n items');
  String get productNew => _t('Mới', 'New');
  String get productEmptyTitle => _t('Không có mẫu nào', 'No products');
  String get productEmptyDesc =>
      _t('Không tìm thấy mẫu phù hợp. Thử đổi từ khoá hoặc bỏ bớt tiêu chí lọc.', 'No matching products. Try another keyword or fewer filters.');
  String get productLoadErrorTitle => _t('Không tải được dữ liệu', 'Could not load data');
  String get productLoadErrorDesc =>
      _t('Kiểm tra kết nối mạng rồi thử lại.', 'Check your connection and try again.');
  String get productLoadMoreError => _t('Không tải thêm được — chạm để thử lại', 'Could not load more — tap to retry');

  // Bộ lọc
  String get productFilterTitle => _t('Bộ lọc sản phẩm', 'Product filters');
  String get productClearAll => _t('Xoá hết', 'Clear all');
  String productApply(int n) => n > 0 ? _t('Áp dụng ($n)', 'Apply ($n)') : _t('Áp dụng', 'Apply');
  String get productDone => _t('Xong', 'Done');
  String get productSearchOption => _t('Tìm giá trị...', 'Search values...');
  String get productNoOption => _t('Không có giá trị', 'No values');
  String get productAnyValue => _t('Tất cả', 'All');
  String productSelectedCount(int n) => _t('Đã chọn $n', '$n selected');

  String facetLabel(ProductFacet f) => switch (f) {
        ProductFacet.brand => _t('Thương hiệu', 'Brand'),
        ProductFacet.size => _t('Kích thước', 'Size'),
        ProductFacet.bones => _t('Xương', 'Body'),
        ProductFacet.enamel => _t('Men', 'Glaze'),
        ProductFacet.collection => _t('Bộ sưu tập', 'Collection'),
        ProductFacet.lifecycle => _t('Trạng thái', 'Status'),
        ProductFacet.trademark => _t('Nhãn hiệu', 'Trademark'),
        ProductFacet.sampleChannel => _t('Kênh mẫu', 'Sample channel'),
        ProductFacet.patternModel => _t('Model vân', 'Pattern model'),
        ProductFacet.color => _t('Màu', 'Color'),
      };

  String toggleLabel(ProductToggle t) => switch (t) {
        ProductToggle.selling => _t('Đang bán', 'Selling'),
        ProductToggle.hasImage => _t('Có ảnh', 'Has image'),
        ProductToggle.newOnly => _t('Hàng mới', 'New items'),
        ProductToggle.isCut => _t('Hàng cắt', 'Cut tiles'),
        ProductToggle.isPlating => _t('Mạ', 'Plated'),
      };

  // Ghép theo bộ — cùng chữ với bộ lọc site sales (#27470)
  String get productSetMode => _t('Ghép theo bộ', 'Matching set');
  String setModeLabel(ProductSetMode m) => switch (m) {
        ProductSetMode.has => _t('Có bộ ghép', 'In a set'),
        ProductSetMode.single => _t('Mẫu lẻ', 'Standalone'),
      };
  String get productSetOf => _t('Cùng bộ với mã mẫu…', 'Same set as design code…');
  String productSetOfChip(String code) => _t('Cùng bộ: $code', 'Same set: $code');

  // Chi tiết
  String get productDetailTitle => _t('Chi tiết mẫu', 'Product detail');
  String get productNotFound => _t('Không tìm thấy sản phẩm', 'Product not found');
  String productMergedInto(String code) => _t('Mẫu đã gộp vào $code — chạm để xem', 'Merged into $code — tap to view');
  String get productTabPhotos => _t('Ảnh', 'Photos');
  String get productTabInfo => _t('Thông tin', 'Info');
  String get productTabDisplay => _t('Trưng bày', 'Displays');
  String get productNoPhotos => _t('Mẫu chưa có ảnh', 'No photos yet');
  String get productNoDisplay => _t('Chưa có ảnh trưng bày điểm bán', 'No outlet display photos');
  String get productShare => _t('Chia sẻ ảnh', 'Share photo');
  String get productShareFailed => _t('Không chia sẻ được ảnh. Vui lòng thử lại.', 'Could not share the photo. Please try again.');
  String get productShareLinkExpired => _t('Ảnh đã hết hạn — đóng ảnh, kéo xuống để tải lại rồi chia sẻ',
      'Photo link expired — close the photo, pull down to reload, then share');
  String get productNoPermission => _t('Bạn chưa có quyền xem chi tiết sản phẩm', 'You do not have permission to view product details');
  String get productPanoramaLoading => _t('Đang tải ảnh 360°…', 'Loading 360° photo…');
  String get productPanoramaExpired =>
      _t('Ảnh đã hết hạn — đóng, kéo xuống để tải lại', 'Photo link expired — close, then pull down to reload');
  String get productPanoramaFailed => _t('Không tải được ảnh 360°', 'Could not load the 360° photo');
  String get productOtherKind => _t('Ảnh khác', 'Other photos');

  String get productSpecs => _t('Thông số', 'Specifications');
  String get productPacking => _t('Đóng gói', 'Packing');
  String get productStock => _t('Tồn kho', 'Stock');
  String productStockShade(String shade) =>
      shade.isEmpty ? _t('Không lô màu', 'No shade lot') : _t('Lô màu $shade', 'Shade $shade');
  String productStockUpdatedAt(String time) => _t('Cập nhật lúc $time', 'Updated at $time');
  String get productStockStale => _t('(số liệu cũ — kho đang làm mới)', '(old figures — stock is refreshing)');
  String get productStockStaleNoTime =>
      _t('Số liệu tồn kho có thể đã cũ — kho đang làm mới', 'Stock figures may be out of date — stock is refreshing');
  String get productStockUnavailable => _t('Chưa đọc được tồn kho, thử lại sau', 'Stock not available yet, try later');
  String get productSets => _t('Phối cùng bộ', 'Matching set');
  String productSetN(int n) => _t('Bộ $n', 'Set $n');
  String get productThisItem => _t('Mẫu này', 'This item');
  String get productOutOfStock => _t('Hết hàng', 'Out of stock');

  String get pBrand => _t('Thương hiệu', 'Brand');
  String get pTrademark => _t('Nhãn hiệu', 'Trademark');
  String get pSize => _t('Kích thước', 'Size');
  String get pBones => _t('Xương', 'Body');
  String get pEnamel => _t('Men', 'Glaze');
  String get pEnamelEffect => _t('Hiệu ứng men', 'Glaze effect');
  String get pPrintEffect => _t('Hiệu ứng in', 'Print effect');
  String get pSampleChannel => _t('Kênh mẫu', 'Sample channel');
  String get pPatternModel => _t('Model vân', 'Pattern model');
  String get pDesignDescription => _t('Mô tả mẫu', 'Design description');
  String get pTexture => _t('Bề mặt / Texture', 'Surface / Texture');
  String get pColor => _t('Màu', 'Color');
  String get pAntiSlip => _t('Chống trơn', 'Anti-slip');
  String get pFaces => _t('Số mặt', 'Faces');
  String get pCollection => _t('Bộ sưu tập', 'Collection');
  String get pFirstSold => _t('Ngày bán đầu', 'First sold');
  String get pProcessing => _t('Gia công', 'Processing');
  String get pCut => _t('Hàng cắt', 'Cut');
  String get pPlating => _t('Mạ', 'Plated');
  String get pM2PerBox => _t('m²/hộp', 'm²/box');
  String get pPiecesPerBox => _t('Viên/hộp', 'Pieces/box');
  String get pKgPerM2 => _t('kg/m²', 'kg/m²');
  String get pUnit => _t('Đơn vị bán', 'Sales unit');

  /// Nhãn khoảng tồn như Connect (`stockBand`): CHỈ khoảng, không có số m² thật. `band` lạ ⇒ trả nguyên giá trị.
  String stockBandLabel(String? band, ProductStockBands bands) {
    String n(num? v) => v == null ? '?' : (v == v.roundToDouble() ? v.toInt().toString() : v.toString());
    return switch (band) {
      'gt1000' => '≥ ${n(bands.high)} m²',
      '500_1000' => '${n(bands.mid)}–${n(bands.high)} m²',
      'lt500' => '${n(bands.low)}–${n(bands.mid)} m²',
      'low' => _t('Sắp hết', 'Running low'),
      _ => band ?? productOutOfStock,
    };
  }
}
