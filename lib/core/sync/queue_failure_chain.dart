import 'dart:convert';

/// Chuỗi lỗi máy chủ của mục con chặn check-out (ảnh / phiếu của lượt — [AppDatabase.checkoutGatedEntities]) trong hàng
/// đợi: đủ [queueMaxServerFailures] lần lỗi liên tiếp VÀ chuỗi lỗi đã kéo dài ≥ [queueServerGiveUpAfter] thì mục thôi giữ
/// check-out (mục vẫn thử lại). Cần CẢ HAI điều kiện vì "Đồng bộ ngay" / kéo làm mới / đẩy trước check-out bỏ qua lịch
/// thử lại: chỉ đếm số lần thì vài phút API 502 lúc triển khai + NV kéo làm mới 10 lần là thả check-out oan. 30 phút đủ
/// qua một lần máy chủ khởi động lại / triển khai, đủ ngắn để NV còn ở gần điểm bán khi thấy "Lỗi đồng bộ". Luật chống
/// kẹt của hàng đợi trên máy, không phải nghiệp vụ.
const int queueMaxServerFailures = 10;
const Duration queueServerGiveUpAfter = Duration(minutes: 30);

/// Hai lỗi máy chủ cách nhau quá khoảng này thì KHÔNG còn là "liên tiếp" — bắt đầu chuỗi mới. Lớn hơn trần lịch thử lại
/// (5 phút) cộng biên: máy ngoại tuyến / tắt máy vài giờ giữa hai lỗi không được tính thành "đã lỗi 30 phút".
const Duration queueServerFailureChainGap = Duration(minutes: 10);

/// Trần chờ đẩy mục con của lượt (ảnh / phiếu) trước check-out trực tuyến — quá trần thì check-out đi hàng đợi (vẫn đứng
/// sau chúng), nút check-out không quay mãi.
const Duration visitChildFlushTimeout = Duration(seconds: 20);

Map<String, dynamic>? _payloadMap(String payload) {
  try {
    final p = jsonDecode(payload);
    if (p is Map) return Map<String, dynamic>.from(p);
  } catch (_) {}
  return null;
}

/// Số lần lỗi máy chủ liên tiếp đã ghi trong payload hàng đợi (khoá `_server_failures`; không bị "Đồng bộ ngay" đặt
/// lại như `attempts`).
int queueServerFailures(String payload) {
  final v = _payloadMap(payload)?['_server_failures'];
  return v is num ? v.toInt() : 0;
}

/// Ghi một lần lỗi của mục vào payload. [serverError] = máy chủ trả lỗi (5xx / phản hồi sai); false = lỗi mạng / tạm
/// khác ⇒ chuỗi lỗi máy chủ bị cắt (đặt lại). Trả payload mới (giữ nguyên khi không đổi / payload hỏng) và chuỗi đã tới
/// trần chưa.
(String, bool) recordQueueServerFailure(String payload, {required bool serverError, required int nowMs}) {
  final p = _payloadMap(payload);
  if (p == null) return (payload, false);
  if (!serverError) {
    if (!p.containsKey('_server_failures') && !p.containsKey('_server_failure_first_ms')) return (payload, false);
    p
      ..remove('_server_failures')
      ..remove('_server_failure_first_ms')
      ..remove('_server_failure_last_ms');
    return (jsonEncode(p), false);
  }
  final last = p['_server_failure_last_ms'] is num ? (p['_server_failure_last_ms'] as num).toInt() : null;
  // Khoảng nghỉ dài (ngoại tuyến, tắt máy — không có lần gửi nào để cắt chuỗi) ⇒ chuỗi cũ hết hiệu lực. Payload xếp hàng
  // từ bản app trước (có mốc đầu, THIẾU mốc gần nhất) cũng coi là đứt — không biết lần lỗi cuối là khi nào.
  final broken = last == null
      ? p.containsKey('_server_failure_first_ms')
      : nowMs - last > queueServerFailureChainGap.inMilliseconds;
  final failures = (broken || p['_server_failures'] is! num ? 0 : (p['_server_failures'] as num).toInt()) + 1;
  final first = !broken && p['_server_failure_first_ms'] is num ? (p['_server_failure_first_ms'] as num).toInt() : nowMs;
  p['_server_failures'] = failures;
  p['_server_failure_first_ms'] = first;
  p['_server_failure_last_ms'] = nowMs;
  final out = jsonEncode(p);
  return (out, serverFailureChainExhausted(out));
}

/// Chuỗi lỗi máy chủ ghi trong payload (bằng [recordQueueServerFailure]) đã tới trần chưa: ĐỦ [queueMaxServerFailures]
/// lần VÀ kéo dài ≥ [queueServerGiveUpAfter]. Dùng cho ảnh/phiếu của lượt (thôi giữ check-out, mục vẫn thử lại). Có
/// [nowMs]: lần hỏng cuối cách quá [queueServerFailureChainGap] thì chuỗi đã đứt (máy ngoại tuyến lâu, chưa thử lại) ⇒
/// không tính — cùng luật ghi chuỗi.
bool serverFailureChainExhausted(String payload, {int? nowMs}) {
  final p = _payloadMap(payload);
  if (p == null) return false;
  final failures = p['_server_failures'] is num ? (p['_server_failures'] as num).toInt() : 0;
  final first = p['_server_failure_first_ms'];
  final last = p['_server_failure_last_ms'];
  if (first is! num || last is! num) return false;
  if (nowMs != null && nowMs - last > queueServerFailureChainGap.inMilliseconds) return false;
  return failures >= queueMaxServerFailures && last - first >= queueServerGiveUpAfter.inMilliseconds;
}
