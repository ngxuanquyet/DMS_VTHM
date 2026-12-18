import 'dart:convert';

import 'app_database.dart';

/// Phiếu biểu mẫu (dòng hàng đợi / nhật ký đã gửi) có thuộc lượt đang mở không — MỘT luật cho màn check-in, cổng check-out
/// và lần nạp biểu mẫu (#26665). Thuộc lượt khi: cha là uuid phiên hiện tại; HOẶC mã lượt trong phiếu = [visitId]; HOẶC dòng
/// lượt cha đã đồng bộ thành [visitId]. Lượt mở lại sau khi app bị tắt có thể mang uuid phiên MỚI (máy chủ không trả uuid),
/// và phiếu nộp lúc lượt còn ngoại tuyến mang mã lượt âm trong phiếu.
class VisitFormMatcher {
  VisitFormMatcher(this._db, {required this.sessionUuid, required this.visitId});

  final AppDatabase _db;
  final String sessionUuid;
  final int visitId;
  final Map<String, int?> _parentServerId = {};

  /// Mã cấu hình biểu mẫu của phiếu khi phiếu thuộc lượt, không thì `null`. Đọc `config_id` (dòng hàng đợi) hoặc
  /// `form_code` (nhật ký đã gửi chỉ giữ khoá này); số dạng chuỗi vẫn đọc được.
  Future<int?> configIdOf(String? parentUuid, String payload) async {
    Map? p;
    try {
      final d = jsonDecode(payload);
      if (d is Map) p = d;
    } catch (_) {}
    if (p == null) return null;
    final configId = _int(p['config_id'] ?? p['form_code']);
    if (configId == null) return null;
    if (parentUuid != null && parentUuid.isNotEmpty && parentUuid == sessionUuid) return configId;
    final payloadVisitId = _int(p['visit_id']);
    if (visitId != 0 && payloadVisitId == visitId) return configId;
    // Mã lượt SERVER khác ⇒ chắc chắn lượt khác — khỏi tra dòng cha (nhật ký 60 ngày nhiều nghìn dòng).
    if (payloadVisitId != null && payloadVisitId > 0) return null;
    if (visitId <= 0 || parentUuid == null || parentUuid.isEmpty) return null;
    if (!_parentServerId.containsKey(parentUuid)) {
      _parentServerId[parentUuid] = (await _db.getEntryByClientUuid(parentUuid))?.serverId;
    }
    return _parentServerId[parentUuid] == visitId ? configId : null;
  }

  static int? _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');
}
