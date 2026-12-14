/// Bộ lọc danh sách sản phẩm (#26951) — 10 ô chọn nhiều + 5 công tắc + từ khoá. Bất biến; dựng query theo hợp đồng
/// `GET /dms/products` (mảng gửi `key[]=A&key[]=B`).
library;

/// Ô chọn nhiều — thứ tự hiển thị trong tấm lọc. [queryKey] gửi lên API (kèm `[]`), [optionKey] là khoá trong
/// `GET /dms/products/filter-options`.
enum ProductFacet {
  brand('brand_code', 'brands'),
  size('size_code', 'sizes'),
  bones('bones_code', 'bones'),
  enamel('enamel_name', 'enamels'),
  collection('collection_id', 'collections'),
  lifecycle('lifecycle', 'lifecycles'),
  trademark('trademark_code', 'trademarks'),
  sampleChannel('sample_channel_code', 'sample_channels'),
  patternModel('pattern_model_code', 'pattern_models'),
  color('color', 'colors');

  final String queryKey;
  final String optionKey;

  const ProductFacet(this.queryKey, this.optionKey);
}

/// Công tắc — bật thì gửi `key=1`, tắt thì bỏ khỏi query.
enum ProductToggle {
  selling('selling'),
  hasImage('has_image'),
  newOnly('new_only'),
  isCut('is_cut'),
  isPlating('is_plating');

  final String queryKey;

  const ProductToggle(this.queryKey);
}

class ProductFilter {
  final String q;
  final Map<ProductFacet, List<String>> facets;
  final Set<ProductToggle> toggles;

  const ProductFilter({this.q = '', this.facets = const {}, this.toggles = const {}});

  static const empty = ProductFilter();

  List<String> valuesOf(ProductFacet f) => facets[f] ?? const [];

  /// Số tiêu chí đang bật (mỗi giá trị đã chọn + mỗi công tắc) — số trên nút «Lọc», khớp số chip. Không tính từ khoá.
  int get activeCount => facets.values.fold<int>(0, (s, v) => s + v.length) + toggles.length;

  ProductFilter copyWith({String? q, Map<ProductFacet, List<String>>? facets, Set<ProductToggle>? toggles}) =>
      ProductFilter(q: q ?? this.q, facets: facets ?? this.facets, toggles: toggles ?? this.toggles);

  ProductFilter withFacet(ProductFacet f, List<String> values) {
    final next = Map<ProductFacet, List<String>>.from(facets);
    if (values.isEmpty) {
      next.remove(f);
    } else {
      next[f] = List.unmodifiable(values);
    }
    return copyWith(facets: next);
  }

  ProductFilter withoutValue(ProductFacet f, String value) =>
      withFacet(f, valuesOf(f).where((v) => v != value).toList());

  ProductFilter withToggle(ProductToggle t, bool on) {
    final next = Set<ProductToggle>.from(toggles);
    on ? next.add(t) : next.remove(t);
    return copyWith(toggles: next);
  }

  /// Xoá mọi tiêu chí lọc, GIỮ từ khoá.
  ProductFilter clearCriteria() => ProductFilter(q: q);

  /// Query cho `GET /dms/products`. Khoá mảng mang sẵn `[]` — Dio (ListFormat.multi) lặp khoá cho từng giá trị.
  Map<String, dynamic> toQuery({int page = 1, int perPage = 20}) {
    final query = <String, dynamic>{};
    final keyword = q.trim();
    if (keyword.isNotEmpty) query['q'] = keyword;
    for (final f in ProductFacet.values) {
      final values = valuesOf(f);
      if (values.isNotEmpty) query['${f.queryKey}[]'] = List<String>.from(values);
    }
    for (final t in ProductToggle.values) {
      if (toggles.contains(t)) query[t.queryKey] = 1;
    }
    query['page'] = page;
    query['per-page'] = perPage;
    return query;
  }

  /// Lưu máy (shared_preferences) — chỉ tiêu chí lọc, KHÔNG lưu từ khoá.
  Map<String, dynamic> toJson() => {
        'facets': {for (final e in facets.entries) e.key.name: e.value},
        'toggles': toggles.map((t) => t.name).toList(),
      };

  /// Đọc bản lưu; giá trị lạ (bản cũ / hỏng) bỏ qua.
  factory ProductFilter.fromJson(Map<String, dynamic> j) {
    final facets = <ProductFacet, List<String>>{};
    final rawFacets = j['facets'];
    if (rawFacets is Map) {
      for (final f in ProductFacet.values) {
        final v = rawFacets[f.name];
        if (v is List && v.isNotEmpty) facets[f] = v.map((e) => e.toString()).toList();
      }
    }
    final rawToggles = j['toggles'];
    final toggles = <ProductToggle>{
      if (rawToggles is List)
        for (final t in ProductToggle.values)
          if (rawToggles.contains(t.name)) t,
    };
    return ProductFilter(facets: facets, toggles: toggles);
  }
}
