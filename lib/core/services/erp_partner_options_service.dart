import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../network/api_client.dart';

/// Một khách hàng pháp nhân (khách ERP Bravo) cho ô biểu mẫu `ref_erp_partner`.
/// 🔴 [code] là MÃ dạng CHUỖI, thường có số 0 đầu (`"01200001"`) — tuyệt đối không parse sang số.
///
/// Ngoài khách ERP, admin có thể khai thêm GIÁ TRỊ NGOẠI LỆ cho ô (ví dụ "Khách lẻ"): server trả
/// `is_extra: true`, `code` = `"_:" + tên`, không có địa chỉ/kênh. Ô chọn nhiều không được trộn
/// ngoại lệ với khách ERP (server chặn 400) — xem `_ErpPartnerPickerSheetState._onTapItem`.
class ErpPartnerOption {
  /// Tiền tố mã của giá trị ngoại lệ
  static const String extraPrefix = '_:';

  final String code;
  final String name;
  final String? address;
  final String? channelName;

  /// Mã ERP của khách — CHỈ ô Khách hàng One (`ref_sales_customer`, #26264; [code] khi đó là mã khách `KH…`)
  final String? erpCode;

  /// Giá trị ngoại lệ (không phải khách ERP)
  final bool isExtra;

  const ErpPartnerOption({
    required this.code,
    required this.name,
    this.address,
    this.channelName,
    this.erpCode,
    this.isExtra = false,
  });

  /// Mã có phải giá trị ngoại lệ (`"_:<tên>"`) không
  static bool isExtraCode(String code) => code.startsWith(extraPrefix);

  /// Nhãn dự phòng khi chưa tra được tên (offline): ngoại lệ hiện phần tên sau `"_:"`, khách ERP hiện mã
  static String fallbackLabel(String code) =>
      isExtraCode(code) ? code.substring(extraPrefix.length) : code;

  /// Bản tạm cho mã chưa tra được tên — ngoại lệ vẫn suy ra được tên từ chính mã
  factory ErpPartnerOption.placeholder(String code) {
    final extra = isExtraCode(code);
    return ErpPartnerOption(code: code, name: extra ? fallbackLabel(code) : '', isExtra: extra);
  }

  /// Nhãn hiển thị chuẩn: `"<tên> (<mã>)"` — khách One có mã ERP thì `"<tên> (<mã khách> · ERP <mã ERP>)"`; giá trị ngoại lệ chỉ hiện tên
  String get displayLabel {
    if (isExtra) return name.isNotEmpty ? name : fallbackLabel(code);
    final ma = (erpCode != null && erpCode!.isNotEmpty) ? '$code · ERP $erpCode' : code;
    return name.isNotEmpty ? '$name ($ma)' : code;
  }

  factory ErpPartnerOption.fromJson(Map<String, dynamic> json) {
    final code = json['code']?.toString() ?? '';
    final address = json['address']?.toString();
    final channelName = json['channel_name']?.toString();
    final erpCode = json['erp_code']?.toString();
    return ErpPartnerOption(
      code: code,
      name: json['name']?.toString() ?? '',
      address: (address != null && address.trim().isNotEmpty) ? address : null,
      channelName: (channelName != null && channelName.trim().isNotEmpty) ? channelName : null,
      erpCode: (erpCode != null && erpCode.trim().isNotEmpty) ? erpCode : null,
      isExtra: json['is_extra'] == true || isExtraCode(code),
    );
  }
}

/// Một trang kết quả của GET /dms/erp-partner-options
class ErpPartnerOptionsPage {
  final List<ErpPartnerOption> items;
  final int page;
  final bool hasMore;

  const ErpPartnerOptionsPage({
    required this.items,
    required this.page,
    required this.hasMore,
  });

  factory ErpPartnerOptionsPage.fromResponse(dynamic response, {int requestedPage = 1}) {
    final data = response is Map ? response['data'] : null;
    if (data is! Map) {
      return ErpPartnerOptionsPage(items: const [], page: requestedPage, hasMore: false);
    }
    final rawItems = data['items'];
    final items = rawItems is List
        ? rawItems
            .whereType<Map>()
            .map((e) => ErpPartnerOption.fromJson(Map<String, dynamic>.from(e)))
            .where((e) => e.code.isNotEmpty)
            .toList()
        : <ErpPartnerOption>[];
    final rawPage = data['page'];
    return ErpPartnerOptionsPage(
      items: items,
      page: rawPage is int ? rawPage : (int.tryParse(rawPage?.toString() ?? '') ?? requestedPage),
      hasMore: data['has_more'] == true,
    );
  }
}

final erpPartnerOptionsServiceProvider = Provider<ErpPartnerOptionsService>((ref) {
  return ErpPartnerOptionsService(ref.watch(apiClientProvider));
});

/// Gọi API tìm khách hàng pháp nhân cho ô `ref_erp_partner` (phiếu thị trường + hồ sơ điểm bán).
/// Danh sách có hàng nghìn khách nên LUÔN tìm trên server (mỗi trang 50 dòng), không cache offline.
/// Server tự lọc theo kênh admin cấu hình cho ô [field] — app không tự lọc.
class ErpPartnerOptionsService {
  /// Danh sách khách ERP của ô `ref_erp_partner`
  static const String erpPartnerEndpoint = '/dms/erp-partner-options';

  /// Danh sách khách hàng One của ô `ref_sales_customer` (#26264) — cùng khuôn trả, mã là `KH…`
  static const String salesCustomerEndpoint = '/dms/sales-customer-options';

  final ApiClient _apiClient;

  ErpPartnerOptionsService(this._apiClient);

  /// GET /dms/erp-partner-options?field=&q=&page= — tìm theo tên/mã/tên viết tắt/địa chỉ (gõ không dấu được).
  /// Lỗi mạng / server ném [AppException] (thông báo tiếng Việt) để ô chọn hiện cho người dùng.
  Future<ErpPartnerOptionsPage> search({
    required String field,
    String query = '',
    int page = 1,
    String endpoint = erpPartnerEndpoint,
  }) async {
    final q = query.trim();
    final response = await _apiClient.get(
      endpoint,
      queryParameters: {
        'field': field,
        if (q.isNotEmpty) 'q': q,
        'page': page,
      },
    );
    return ErpPartnerOptionsPage.fromResponse(response, requestedPage: page);
  }

  /// GET /dms/erp-partner-options?field=&ids=<mã1,mã2> — tra nhãn cho các MÃ đang lưu (mở lại phiếu/hồ sơ).
  Future<List<ErpPartnerOption>> lookup({
    required String field,
    required List<String> codes,
    String endpoint = erpPartnerEndpoint,
  }) async {
    if (codes.isEmpty) return const [];
    final response = await _apiClient.get(
      endpoint,
      queryParameters: {
        'field': field,
        'ids': codes.join(','),
      },
    );
    return ErpPartnerOptionsPage.fromResponse(response).items;
  }
}
