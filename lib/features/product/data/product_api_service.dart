import '../../../core/errors/app_exceptions.dart';
import '../../../core/network/api_client.dart';
import '../domain/entities/product_entities.dart';
import '../domain/product_filter.dart';

/// REST tab «Sản phẩm» (#26951) — CHỈ ĐỌC, cần mạng (không bộ đệm ngoại tuyến).
class ProductApiService {
  final ApiClient _api;

  ProductApiService(this._api);

  static const int pageSize = 20;

  Map<String, dynamic> _body(dynamic response) {
    if (response is! Map) throw const AppException('Phản hồi máy chủ không hợp lệ');
    final body = Map<String, dynamic>.from(response);
    if (body['success'] == false) {
      throw AppException(body['message']?.toString() ?? 'Không tải được dữ liệu');
    }
    return body;
  }

  Future<ProductPage<ProductRow>> list(ProductFilter filter, {int page = 1, int perPage = pageSize}) async {
    final res = await _api.get('/dms/products', queryParameters: filter.toQuery(page: page, perPage: perPage));
    return ProductPage.fromEnvelope(_body(res), ProductRow.fromJson, page: page, perPage: perPage);
  }

  Future<ProductFilterOptions> filterOptions() async {
    final data = _body(await _api.get('/dms/products/filter-options'))['data'];
    return ProductFilterOptions.fromJson(data is Map ? Map<String, dynamic>.from(data) : const {});
  }

  Future<ProductDetail> detail(int id) async {
    final data = _body(await _api.get('/dms/products/$id'))['data'];
    if (data is! Map) throw const AppException('Không tìm thấy sản phẩm', 404);
    return ProductDetail.fromJson(Map<String, dynamic>.from(data));
  }

  Future<ProductPage<ProductDisplayPhotoRow>> displayPhotos(int id, {int page = 1, int perPage = 12}) async {
    final res = await _api.get('/dms/products/$id/display-photos', queryParameters: {'page': page, 'per-page': perPage});
    return ProductPage.fromEnvelope(_body(res), ProductDisplayPhotoRow.fromJson, page: page, perPage: perPage);
  }

}
