/// Thực thể tab «Sản phẩm» — tra cứu Thư viện mẫu, CHỈ XEM (#26951).
/// Đọc theo hợp đồng `GET /dms/products*`; mọi trường đọc phòng thủ (thiếu / sai kiểu ⇒ null), không ném lỗi.
library;

String? _str(dynamic v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

int? _int(dynamic v) => v is int ? v : (v is num ? v.toInt() : int.tryParse(v?.toString() ?? ''));

double? _double(dynamic v) => v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '');

bool _bool(dynamic v) => v == true || v == 1 || v == '1' || v == 'true';

Map<String, dynamic> _map(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : const {};

List<Map<String, dynamic>> _maps(dynamic v) =>
    v is List ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const [];

/// Một trang kết quả + `meta` phân trang của envelope chuẩn.
class ProductPage<T> {
  final List<T> items;
  final int total;
  final int currentPage;
  final int pageCount;

  const ProductPage({required this.items, required this.total, required this.currentPage, required this.pageCount});

  bool get hasMore => currentPage < pageCount;

  /// [perPage] dùng khi máy chủ không trả `meta` (trang đủ cỡ ⇒ coi như còn trang sau).
  factory ProductPage.fromEnvelope(
    Map<String, dynamic> body,
    T Function(Map<String, dynamic>) parse, {
    required int page,
    required int perPage,
  }) {
    final items = _maps(body['data']).map(parse).toList();
    final meta = _map(body['meta']);
    final current = _int(meta['currentPage']) ?? page;
    final pageCount = _int(meta['pageCount']) ?? (items.length >= perPage ? current + 1 : current);
    return ProductPage(
      items: items,
      total: _int(meta['total']) ?? items.length,
      currentPage: current,
      pageCount: pageCount,
    );
  }
}

/// Dòng danh sách `GET /dms/products`.
class ProductRow {
  final int id;
  final String identifyCode;
  final String? name;
  final String? designCode;
  final String? brandName;
  final String? sizeCode;
  final String? enamelName;
  final String? lifecycleLabel;
  final String? lifecycleColor;
  final bool isNew;
  final String? thumbUrl;

  const ProductRow({
    required this.id,
    required this.identifyCode,
    this.name,
    this.designCode,
    this.brandName,
    this.sizeCode,
    this.enamelName,
    this.lifecycleLabel,
    this.lifecycleColor,
    this.isNew = false,
    this.thumbUrl,
  });

  factory ProductRow.fromJson(Map<String, dynamic> j) => ProductRow(
        id: _int(j['id']) ?? 0,
        identifyCode: _str(j['identify_code']) ?? '',
        name: _str(j['name']),
        designCode: _str(j['design_code']),
        brandName: _str(j['brand_name']) ?? _str(j['brand_code']),
        sizeCode: _str(j['size_code']),
        enamelName: _str(j['enamel_name']),
        lifecycleLabel: _str(j['lifecycle_label']),
        lifecycleColor: _str(j['lifecycle_color']),
        isNew: _bool(j['is_new']),
        thumbUrl: _str(j['thumb_url']),
      );

  /// «VITTO · 600X600» (thẻ lưới) — bỏ phần trống.
  String get brandSize => [brandName, sizeCode].whereType<String>().join(' · ');

  /// «60x60 · Mờ» — bỏ phần trống.
  String get sizeEnamel => [sizeCode, enamelName].whereType<String>().join(' · ');
}

/// Một giá trị chọn của ô lọc (`value` luôn để dạng chuỗi — gửi lên query cũng là chuỗi).
class ProductFilterChoice {
  final String value;
  final String label;
  final String? color;

  const ProductFilterChoice({required this.value, required this.label, this.color});

  /// Phần tử là chuỗi trần (`"60x60"`) hoặc `{value, label, color?}`.
  static ProductFilterChoice? fromAny(dynamic v) {
    if (v is Map) {
      final value = _str(v['value']);
      if (value == null) return null;
      return ProductFilterChoice(value: value, label: _str(v['label']) ?? value, color: _str(v['color']));
    }
    final s = _str(v);
    return s == null ? null : ProductFilterChoice(value: s, label: s);
  }
}

/// `GET /dms/products/filter-options` — khoá là tên ô lọc của hợp đồng (brands, sizes…).
class ProductFilterOptions {
  final Map<String, List<ProductFilterChoice>> byKey;

  const ProductFilterOptions(this.byKey);

  factory ProductFilterOptions.fromJson(Map<String, dynamic> j) => ProductFilterOptions({
        for (final e in j.entries)
          if (e.value is List)
            e.key: (e.value as List).map(ProductFilterChoice.fromAny).whereType<ProductFilterChoice>().toList(),
      });

  List<ProductFilterChoice> of(String optionKey) => byKey[optionKey] ?? const [];

  String labelOf(String optionKey, String value) {
    for (final c in of(optionKey)) {
      if (c.value == value) return c.label;
    }
    return value;
  }
}

/// Một phẩm cấp trong một lô màu — CHỈ có khoảng tồn (`band`), không có số m² thật.
class ProductStockGrade {
  final String? code;
  final String? name;
  final String? band;

  const ProductStockGrade({this.code, this.name, this.band});

  factory ProductStockGrade.fromJson(Map<String, dynamic> j) =>
      ProductStockGrade(code: _str(j['code']), name: _str(j['name']), band: _str(j['band']));
}

/// Một lô màu của mã hàng. [shade] rỗng = hàng không chia lô màu.
class ProductStockShade {
  final String shade;
  final List<ProductStockGrade> grades;

  const ProductStockShade({this.shade = '', this.grades = const []});

  factory ProductStockShade.fromJson(Map<String, dynamic> j) => ProductStockShade(
        shade: j['shade']?.toString().trim() ?? '',
        grades: _maps(j['grades']).map(ProductStockGrade.fromJson).toList(),
      );
}

/// Tồn kho một mã hàng ERP (khớp Connect cùng mã): mã + tên, chia theo lô màu → phẩm cấp.
class ProductStockItem {
  final String? itemCode;
  final String? itemName;
  final List<ProductStockShade> shades;

  const ProductStockItem({this.itemCode, this.itemName, this.shades = const []});

  factory ProductStockItem.fromJson(Map<String, dynamic> j) => ProductStockItem(
        itemCode: _str(j['item_code']),
        itemName: _str(j['item_name']),
        shades: _maps(j['shades']).map(ProductStockShade.fromJson).where((sh) => sh.grades.isNotEmpty).toList(),
      );
}

/// Mốc ngưỡng của khoảng tồn (m²).
class ProductStockBands {
  final num? high;
  final num? mid;
  final num? low;

  const ProductStockBands({this.high, this.mid, this.low});

  factory ProductStockBands.fromJson(Map<String, dynamic> j) =>
      ProductStockBands(high: _double(j['high']), mid: _double(j['mid']), low: _double(j['low']));
}

/// Sản phẩm rút gọn (thành viên bộ phối, mẫu được gộp vào).
class ProductRef {
  final int id;
  final String? identifyCode;
  final String? name;
  final String? sizeCode;
  final String? thumbUrl;
  final String? largeUrl;

  const ProductRef({required this.id, this.identifyCode, this.name, this.sizeCode, this.thumbUrl, this.largeUrl});

  static ProductRef? fromJson(dynamic v) {
    if (v is! Map) return null;
    final id = _int(v['id']);
    if (id == null || id <= 0) return null;
    return ProductRef(
      id: id,
      identifyCode: _str(v['identify_code']),
      name: _str(v['name']),
      sizeCode: _str(v['size_code']),
      thumbUrl: _str(v['thumb_url']),
      largeUrl: _str(v['large_url']),
    );
  }
}

/// Một mẫu trong bộ phối. [product] null ⇒ mã thiết kế chưa có trong thư viện (hiện ô mã xám).
class ProductSetMember {
  final String? designCode;
  final bool isSelf;
  final ProductRef? product;

  const ProductSetMember({this.designCode, this.isSelf = false, this.product});

  factory ProductSetMember.fromJson(Map<String, dynamic> j) => ProductSetMember(
        designCode: _str(j['design_code']),
        isSelf: _bool(j['is_self']),
        product: ProductRef.fromJson(j['product']),
      );
}

class ProductAsset {
  final int id;
  final String? kind;
  final String? kindName;
  final bool isPrimary;
  final String? thumbUrl;
  final String? largeUrl;

  /// Bản equirectangular 4096×2048 cho trình xem 360° — CHỈ ảnh panorama có; ảnh thường null. thumb/large vẫn là bản phẳng.
  final String? viewUrl;

  const ProductAsset({
    required this.id,
    this.kind,
    this.kindName,
    this.isPrimary = false,
    this.thumbUrl,
    this.largeUrl,
    this.viewUrl,
  });

  factory ProductAsset.fromJson(Map<String, dynamic> j) => ProductAsset(
        id: _int(j['id']) ?? 0,
        kind: _str(j['kind']),
        kindName: _str(j['kind_name']) ?? _str(j['kind']),
        isPrimary: _bool(j['is_primary']),
        thumbUrl: _str(j['thumb_url']),
        largeUrl: _str(j['large_url']),
        viewUrl: _str(j['view_url']),
      );

  /// Ảnh phẳng để xem to / chia sẻ: bản lớn, thiếu thì bản nhỏ.
  String? get imageUrl => largeUrl ?? thumbUrl;

  /// Mở bằng trình xem 360°: loại panorama VÀ có bản equirectangular — thiếu `view_url` thì coi như ảnh thường.
  bool get isPanorama => kind == 'panorama' && viewUrl != null;
}

/// `GET /dms/products/{id}`.
class ProductDetail {
  final int id;
  final String identifyCode;
  final String? name;
  final String? designCode;
  final String? brandName;
  final String? trademarkName;
  final String? sizeCode;
  final String? bonesCode;
  final String? bonesName;
  final String? enamelName;
  final String? enamelEffect;
  final String? printEffect;
  final String? sampleChannelName;
  final String? patternModelName;
  final String? designDescription;
  final String? texture;
  final String? color;
  final String? antiSlip;
  final String? facesNumb;
  final String? collectionName;
  final String? firstSoldAt;
  final String? lifecycleLabel;
  final String? lifecycleColor;
  final bool isNew;
  final bool isCut;
  final bool isPlating;
  final String? unitSales;
  final double? m2PerBox;
  final double? piecesPerBox;
  final double? kgPerM2;
  final List<ProductStockItem> stock;
  final ProductStockBands stockBands;

  /// Lần đọc kho gần nhất (giờ máy chủ, «2026-12-14 13:07:34»).
  final String? stockRefreshedAt;

  /// Data Warehouse lỗi — đang hiện bản đọc được lần cuối.
  final bool stockStale;

  /// Chưa đọc được kho lần nào ⇒ không có số (khác «Hết hàng»).
  final bool stockUnavailable;
  final List<List<ProductSetMember>> sets;
  final List<ProductAsset> assets;
  final ProductRef? mergedInto;

  const ProductDetail({
    required this.id,
    required this.identifyCode,
    this.name,
    this.designCode,
    this.brandName,
    this.trademarkName,
    this.sizeCode,
    this.bonesCode,
    this.bonesName,
    this.enamelName,
    this.enamelEffect,
    this.printEffect,
    this.sampleChannelName,
    this.patternModelName,
    this.designDescription,
    this.texture,
    this.color,
    this.antiSlip,
    this.facesNumb,
    this.collectionName,
    this.firstSoldAt,
    this.lifecycleLabel,
    this.lifecycleColor,
    this.isNew = false,
    this.isCut = false,
    this.isPlating = false,
    this.unitSales,
    this.m2PerBox,
    this.piecesPerBox,
    this.kgPerM2,
    this.stock = const [],
    this.stockBands = const ProductStockBands(),
    this.stockRefreshedAt,
    this.stockStale = false,
    this.stockUnavailable = false,
    this.sets = const [],
    this.assets = const [],
    this.mergedInto,
  });

  factory ProductDetail.fromJson(Map<String, dynamic> j) => ProductDetail(
        id: _int(j['id']) ?? 0,
        identifyCode: _str(j['identify_code']) ?? '',
        name: _str(j['name']),
        designCode: _str(j['design_code']),
        brandName: _str(j['brand_name']) ?? _str(j['brand_code']),
        trademarkName: _str(j['trademark_name']),
        sizeCode: _str(j['size_code']),
        bonesCode: _str(j['bones_code']),
        bonesName: _str(j['bones_name']),
        enamelName: _str(j['enamel_name']) ?? _str(j['enamel_code']),
        enamelEffect: _str(j['enamel_effect']),
        printEffect: _str(j['print_effect']),
        sampleChannelName: _str(j['sample_channel_name']),
        patternModelName: _str(j['pattern_model_name']),
        designDescription: _str(j['design_description']),
        texture: _str(j['texture']),
        color: _str(j['color']),
        antiSlip: _str(j['anti_slip']),
        facesNumb: _str(j['faces_numb']),
        collectionName: _str(j['collection_name']),
        firstSoldAt: _str(j['first_sold_at']),
        lifecycleLabel: _str(j['lifecycle_label']),
        lifecycleColor: _str(j['lifecycle_color']),
        isNew: _bool(j['is_new']),
        isCut: _bool(j['is_cut']),
        isPlating: _bool(j['is_plating']),
        unitSales: _str(j['unit_sales']),
        m2PerBox: _double(j['m2_per_box']),
        piecesPerBox: _double(j['pieces_per_box']),
        kgPerM2: _double(j['kg_per_m2']),
        // Bỏ lô màu hết phẩm cấp, mã hàng hết lô màu / thiếu mã — «Hết hàng» xét trên danh sách đã lọc.
        stock: _maps(j['stock'])
            .map(ProductStockItem.fromJson)
            .where((i) => i.itemCode != null && i.shades.isNotEmpty)
            .toList(),
        stockBands: ProductStockBands.fromJson(_map(j['stock_bands'])),
        stockRefreshedAt: _str(j['stock_refreshed_at']),
        stockStale: _bool(j['stock_stale']),
        stockUnavailable: _bool(j['stock_unavailable']),
        sets: (j['sets'] is List ? j['sets'] as List : const [])
            .map((s) => _maps(s).map(ProductSetMember.fromJson).toList())
            .where((s) => s.isNotEmpty)
            .toList(),
        assets: _maps(j['assets']).map(ProductAsset.fromJson).toList(),
        mergedInto: ProductRef.fromJson(j['merged_into']),
      );

  String get sizeLine => [identifyCode, sizeCode].whereType<String>().where((s) => s.isNotEmpty).join(' · ');

  /// Ảnh có đường xem được, đúng thứ tự máy chủ trả (đã sắp theo loại, ảnh chính trước).
  List<ProductAsset> get viewableAssets => assets.where((a) => a.imageUrl != null).toList();
}

class ProductDisplayPhoto {
  final String? url;
  final String? thumbUrl;

  const ProductDisplayPhoto({this.url, this.thumbUrl});

  String? get viewUrl => url ?? thumbUrl;
}

/// Ảnh trưng bày điểm bán (SOS) có mã hàng của sản phẩm.
class ProductDisplayPhotoRow {
  final String id;
  final String? measuredAt;
  final String? displayType;
  final String? outletName;
  final String? outletCode;
  final String? userName;
  final List<ProductDisplayPhoto> photos;

  const ProductDisplayPhotoRow({
    required this.id,
    this.measuredAt,
    this.displayType,
    this.outletName,
    this.outletCode,
    this.userName,
    this.photos = const [],
  });

  factory ProductDisplayPhotoRow.fromJson(Map<String, dynamic> j) {
    final outlet = _map(j['outlet']);
    return ProductDisplayPhotoRow(
      id: _str(j['id']) ?? '',
      measuredAt: _str(j['measured_at']),
      displayType: _str(j['display_type']),
      outletName: _str(outlet['name']),
      outletCode: _str(outlet['code']),
      userName: _str(_map(j['user'])['name']),
      photos: _maps(j['photos'])
          .map((p) => ProductDisplayPhoto(url: _str(p['url']), thumbUrl: _str(p['thumb_url'])))
          .where((p) => p.viewUrl != null)
          .toList(),
    );
  }
}
