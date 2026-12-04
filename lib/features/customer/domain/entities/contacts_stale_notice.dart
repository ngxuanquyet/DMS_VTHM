import 'customer_entity.dart';

/// Mã nhóm lặp «Thông tin người liên hệ» của hồ sơ điểm bán — nhóm có PHIÊN BẢN (One #26311, `OutletContactGroupService::FIELD`).
const String kContactsGroupCode = 'thong_tin_nguoi_lien_he';

/// Lượt sửa điểm bán ĐÃ LƯU, nhưng máy chủ giữ nhóm người liên hệ KHÁC bản vừa gửi (`contacts_stale` — người khác vừa sửa xen giữa,
/// #26311). Không phải lỗi: màn sửa báo người dùng xem lại thay vì báo «thành công». [updated] = điểm bán theo bản máy chủ.
class ContactsStaleNotice implements Exception {
  /// Điểm bán sau lượt lưu, nhóm người liên hệ + phiên bản theo máy chủ.
  final CustomerEntity updated;

  const ContactsStaleNotice(this.updated);

  @override
  String toString() =>
      'Đã lưu thay đổi. Người liên hệ vừa được người khác sửa nên máy chủ giữ bản của họ — xem lại rồi sửa tiếp nếu cần.';
}

/// Dòng nhóm người liên hệ dùng làm BẢN GỐC (`contacts_base_rows`) — chỉ dòng có `line_id` chuỗi 1–64 ký tự: máy chủ không đối chiếu
/// được dòng thiếu mã (luôn giữ nguyên nó) và từ chối (422) cả lệnh nếu bản gốc có dòng như vậy.
List<Map<String, dynamic>> contactsBaseRows(dynamic rows) => rows is List
    ? rows
        .whereType<Map>()
        .where((r) => r['line_id'] is String && (r['line_id'] as String).isNotEmpty && (r['line_id'] as String).length <= 64)
        .map((r) => Map<String, dynamic>.from(r))
        .toList()
    : <Map<String, dynamic>>[];

/// Gắn `contacts_base_version` + `contacts_base_rows` vào lệnh sửa [changes] khi nó chạm nhóm người liên hệ (#26311) và chưa mang bản
/// gốc. [version]: phiên bản lúc tải (`null` = chưa biết ⇒ -1, máy chủ đối chiếu ba bên); [rows]: nhóm lúc tải, TRƯỚC khi áp lần sửa.
Map<String, dynamic> withContactsBase(Map<String, dynamic> changes, int? version, dynamic rows) {
  final data = changes['data'];
  if (data is! Map || !data.containsKey(kContactsGroupCode) || changes.containsKey('contacts_base_version')) return changes;
  return {...changes, 'contacts_base_version': version ?? -1, 'contacts_base_rows': contactsBaseRows(rows)};
}
