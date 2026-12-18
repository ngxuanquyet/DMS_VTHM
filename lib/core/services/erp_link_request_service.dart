import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../network/api_client.dart';

/// Một khách ERP trùng/gần trùng với điểm bán đang tạo (`GET /crm/customer-erp-link-requests/suggest`).
/// Server KHÔNG trả SĐT/MST của khách ERP — chỉ mã, tên, địa chỉ, kênh và lý do khớp.
class ErpLinkSuggestion {
  /// Mã để nối: mã khách hàng One `KH…` (#26264). Bản 22 (#26369) bỏ dòng không có mã khách One — không còn gửi mã ERP khi nối.
  final String code;
  final String name;
  final String? address;

  /// Kênh bán hàng Bravo — chỉ khách thuộc kênh danh mục cho phép mới nối được (#24327).
  final int? channelId;
  final String? channelName;

  /// MÃ lý do khớp (`phone` · `tax_code` · `name_address`) — gửi NGUYÊN mã kèm đề xuất (server chỉ nhận đúng các mã
  /// này); hiển thị qua [matchReasonLabel].
  final String matchReason;

  /// Nhãn tiếng Việt của [matchReason].
  String get matchReasonLabel => switch (matchReason) {
        'phone' => 'Trùng SĐT',
        'tax_code' => 'Trùng mã số thuế',
        'name_address' => 'Tên / địa chỉ gần giống',
        _ => '',
      };

  const ErpLinkSuggestion({
    required this.code,
    required this.name,
    this.address,
    this.channelId,
    this.channelName,
    this.matchReason = '',
  });

  factory ErpLinkSuggestion.fromJson(Map<String, dynamic> json) => ErpLinkSuggestion(
        code: json['sales_customer_code']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        address: json['address']?.toString(),
        channelId: (json['channel_id'] as num?)?.toInt(),
        channelName: json['channel_name']?.toString(),
        matchReason: json['match_reason']?.toString() ?? '',
      );
}

/// Khoá gửi lên cho một mã nối (#26264): mã khách One (`KH` + ≥6 số — dãy số tự tăng, không cắt) ⇒ `sales_customer_code`; còn lại (mã ERP —
/// CHỈ còn ở nháp lưu máy đời cũ: từ bản 22 danh mục + gợi ý chỉ trả mã khách One, #26369) ⇒ `code`. Server còn nhận `code` tới khi
/// `app_min_build` ≥ 22 rồi gỡ — sau đó nháp cũ mang mã ERP bị từ chối như mã lạ.
Map<String, dynamic> erpLinkCodeKey(String code) => isSalesCustomerCode(code) ? {'sales_customer_code': code} : {'code': code};

/// Mã khách hàng One (`KH` + ≥6 số — dãy số tự tăng, không cắt), khác mã khách ERP Bravo. MỘT nơi cho danh mục NPP lưu máy và khoá gửi lên.
bool isSalesCustomerCode(String code) => RegExp(r'^KH\d{6,}$').hasMatch(code);

/// Loại đề xuất nối — khớp `ErpLinkRequestAction` phía server (#24331). Không còn "đổi vai": mối nối chỉ ghi điểm bán thuộc
/// NPP nào (chủ hệ thống bỏ vai 05/11/2026).
class ErpLinkAction {
  static const String add = 'add';
  static const String remove = 'remove';
}

/// Một mối nối đang có, hoặc một đề xuất CŨ (chờ / bị từ chối — tạo trước khi bỏ duyệt 30/11/2026, #26209) của điểm bán — ô "Khách hàng ERP" (#24327, #24331).
class ErpLinkState {
  /// Id đề xuất; `null` với mối nối đang có.
  final int? id;
  final String code;
  final String? name;
  final int? channelId;
  final String? channelName;

  /// Loại đề xuất ([ErpLinkAction]); `null` với mối nối đang có.
  final String? action;
  final String? actionLabel;

  /// Lý do quản lý từ chối.
  final String? decisionNote;

  const ErpLinkState({
    required this.code,
    this.id,
    this.name,
    this.channelId,
    this.channelName,
    this.action,
    this.actionLabel,
    this.decisionNote,
  });

  factory ErpLinkState.fromJson(Map<String, dynamic> json) => ErpLinkState(
        id: (json['id'] as num?)?.toInt(),
        code: json['code']?.toString() ?? '',
        name: json['name']?.toString(),
        channelId: (json['channel_id'] as num?)?.toInt(),
        channelName: json['channel_name']?.toString(),
        action: json['action']?.toString(),
        actionLabel: json['action_label']?.toString(),
        decisionNote: json['decision_note']?.toString(),
      );
}

/// Trạng thái nối khách ERP của một điểm bán (`GET /crm/customers/{id}`: `erp_links`, `erp_link_pending`, `erp_link_rejected`,
/// `erp_link_unknown`).
class ErpLinkStateOfStore {
  final List<ErpLinkState> links;
  final List<ErpLinkState> pending;
  final List<ErpLinkState> rejected;
  final bool unknown;

  const ErpLinkStateOfStore({required this.links, required this.pending, required this.unknown, this.rejected = const []});

  /// Khách đã nối / đang có đề xuất chờ — không thêm lại, không sửa thêm cho tới khi duyệt xong.
  Set<String> get codes => {...links.map((l) => l.code), ...pending.map((l) => l.code)};
}

final erpLinkRequestServiceProvider = Provider<ErpLinkRequestService>((ref) {
  return ErpLinkRequestService(ref.watch(apiClientProvider));
});

/// Gợi ý + nối điểm bán ↔ khách hàng (#23709; từ 30/11/2026 thay đổi áp NGAY, không còn bước quản lý duyệt — #26209). Chỉ dùng
/// khi CÓ MẠNG — mất mạng thì bỏ qua (nối sau trên web), không xếp hàng đồng bộ.
class ErpLinkRequestService {
  final ApiClient _apiClient;

  ErpLinkRequestService(this._apiClient);

  /// Khách ERP khớp theo SĐT / MST trước, rồi tên (+ địa chỉ) gần giống.
  Future<List<ErpLinkSuggestion>> suggest({
    String? name,
    String? phone,
    String? taxCode,
    String? address,
  }) async {
    String? sach(String? v) => v == null || v.trim().isEmpty ? null : v.trim();
    final params = {
      if (sach(name) != null) 'name': sach(name),
      if (sach(phone) != null) 'phone': sach(phone),
      if (sach(taxCode) != null) 'tax_code': sach(taxCode),
      if (sach(address) != null) 'address': sach(address),
    };
    if (params.isEmpty) return const [];
    final response = await _apiClient.get('/dms/outlet-erp-link-requests/suggest', queryParameters: params);
    final data = response is Map ? response['data'] : null;
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map((e) => ErpLinkSuggestion.fromJson(Map<String, dynamic>.from(e)))
        .where((s) => s.code.isNotEmpty)
        .toList();
  }

  /// Trạng thái nối của một điểm bán đã có trên server.
  Future<ErpLinkStateOfStore> stateOf(int customerId) async {
    final response = await _apiClient.get('/dms/outlets/$customerId');
    final data = response is Map && response['data'] is Map ? Map<String, dynamic>.from(response['data'] as Map) : const {};
    List<ErpLinkState> list(dynamic raw) => raw is List
        ? raw.whereType<Map>().map((e) => ErpLinkState.fromJson(Map<String, dynamic>.from(e))).toList()
        : const [];
    // Server mới (#26264): `sales_customer_links` = MỌI mối nối theo khách One (kể cả khách tiềm năng), mã nối là mã khách `KH…`.
    final theoKhach = data['sales_customer_links'];
    return ErpLinkStateOfStore(
      links: theoKhach is List
          ? theoKhach
              .whereType<Map>()
              .map((e) => ErpLinkState(
                    code: e['sales_customer_code']?.toString() ?? '',
                    name: e['sales_customer_name']?.toString(),
                    channelName: e['channel_name']?.toString(),
                  ))
              .where((l) => l.code.isNotEmpty)
              .toList()
          : list(data['erp_links']),
      pending: list(data['erp_link_pending']),
      rejected: list(data['erp_link_rejected']),
      unknown: data['erp_link_unknown'] == true,
    );
  }

  /// Gửi thay đổi mối nối của một điểm bán đã có (màn chi tiết, #24331) — `PATCH /dms/outlets/{id}` chỉ kèm
  /// `erp_link_changes`; áp NGAY (bỏ duyệt 30/11/2026). Cần mạng.
  /// @return Số thay đổi server đã áp.
  Future<int> sendChanges(int customerId, List<Map<String, dynamic>> changes) async {
    final response = await _apiClient.patch('/dms/outlets/$customerId', data: {'erp_link_changes': changes});
    final data = response is Map ? response['data'] : null;
    return data is Map ? ((data['erp_link_changes'] ?? data['erp_link_requests']) as num?)?.toInt() ?? 0 : 0;
  }
}
