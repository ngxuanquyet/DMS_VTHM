import 'dart:convert';

/// Mã lỗi server khi mở lượt mới mà còn lượt cũ chưa check-out (`OpenVisitException::CODE`).
const String openVisitErrorCode = 'DMS_VISIT_STILL_OPEN';

/// Lượt đang chặn trong `data` của lỗi [openVisitErrorCode] (server từ 15/11/2026, #25390): (`open_visit_id`,
/// `open_visit_client_uuid`), `null` khi server cũ / không có cả hai. Id 0 và uuid rỗng nghĩa là "không có".
(int, String)? openVisitRefOf(Map<String, dynamic>? data) {
  final id = int.tryParse(data?['open_visit_id']?.toString() ?? '') ?? 0;
  final uuid = data?['open_visit_client_uuid']?.toString() ?? '';
  return id <= 0 && uuid.isEmpty ? null : (id, uuid);
}

class AppException implements Exception {
  final String message;
  final int? statusCode;
  final String? code;
  final String? errorId;

  /// `data` của phản hồi lỗi (vd 422 DMS_VISIT_STILL_OPEN mang `open_visit_id` / `open_visit_client_uuid`, #25390).
  final Map<String, dynamic>? data;

  const AppException(this.message, [this.statusCode, this.code, this.errorId, this.data]);

  /// Chuỗi mã lỗi định danh chuẩn hóa để hiển thị trên UI, gửi cho quản trị viên tra cứu
  String? get displayErrorCode {
    if (errorId != null && errorId!.trim().isNotEmpty) {
      if (code != null && code!.trim().isNotEmpty && !errorId!.contains(code!)) {
        return '$errorId ($code)';
      }
      return errorId;
    }
    if (code != null && code!.trim().isNotEmpty) {
      if (statusCode != null && statusCode! > 0) {
        return '$code ($statusCode)';
      }
      return code;
    }
    if (statusCode != null && statusCode! > 0) {
      return 'HTTP-$statusCode';
    }
    return null;
  }

  /// Chuỗi thông báo thân thiện kèm mã lỗi định danh để hiển thị trên UI/SnackBar/Dialog
  String get userMessage {
    if (errorId != null && errorId!.isNotEmpty) {
      return '$message\n(Mã lỗi: $errorId)';
    }
    final errCode = displayErrorCode;
    if (errCode != null && errCode.isNotEmpty) {
      return '$message\n(Mã lỗi: $errCode)';
    }
    return message;
  }

  @override
  String toString() {
    if (errorId != null && errorId!.isNotEmpty) {
      return '$message (Mã lỗi: $errorId)';
    }
    final errCode = displayErrorCode;
    if (errCode != null && errCode.isNotEmpty) {
      return '$message (Mã lỗi: $errCode)';
    }
    return 'AppException: $message (code: $statusCode, error_code: $code)';
  }
}

/// Ngoại lệ khi tài khoản chưa được phân quyền truy cập app DMS (HTTP 403 DMS_APP_FORBIDDEN)
class DmsAppForbiddenException extends AppException {
  const DmsAppForbiddenException([
    String message = 'Tài khoản chưa được cấp quyền dùng app VTHM Đồng hành. Vui lòng liên hệ quản lý.',
    String? errorId,
  ]) : super(message, 403, 'DMS_APP_FORBIDDEN', errorId);
}

/// Mã 403 của máy chủ khi tài khoản đang bị BUỘC ĐỔI MẬT KHẨU (quản trị vừa đặt lại — `PasswordChangeRequiredFilter`):
/// mọi API trừ `auth/*` và `user/me/change-password` bị chặn tới khi người dùng đổi xong (#25831). Lỗi của PHIÊN, không
/// phải của dữ liệu: hàng đợi giữ mục chờ gửi; app đưa người dùng vào màn đổi mật khẩu bắt buộc.
const String passwordChangeRequiredCode = 'PASSWORD_CHANGE_REQUIRED';

class NetworkException extends AppException {
  /// Request CÓ THỂ đã tới server (đã gửi xong mà quá giờ chờ phản hồi / đứt giữa chừng) — khác lỗi chưa kết nối được.
  /// Nơi ghi (check-in) cần biết để không coi bản ghi là "chắc chắn chưa có trên server" (#24698 lỗi 6).
  final bool mayHaveReachedServer;

  const NetworkException([
    String message = 'Không có kết nối mạng. Vui lòng kiểm tra lại.',
    String? errorId,
  ])  : mayHaveReachedServer = false,
        super(message, null, null, errorId);

  const NetworkException.maybeSent(String message, [String? errorId])
      : mayHaveReachedServer = true,
        super(message, null, null, errorId);
}

class ServerException extends AppException {
  const ServerException([
    super.message = 'Lỗi máy chủ. Vui lòng thử lại sau.',
    super.statusCode,
    super.code,
    super.errorId,
    super.data,
  ]);
}

class UnauthorizedException extends AppException {
  const UnauthorizedException([
    String message = 'Phiên đăng nhập đã hết hạn.',
    String? errorId,
  ]) : super(message, 401, null, errorId);
}

class CacheException extends AppException {
  const CacheException([
    String message = 'Lỗi truy xuất bộ nhớ cục bộ.',
    String? errorId,
  ]) : super(message, null, null, errorId);
}


/// Máy chủ TỪ CHỐI HẲN yêu cầu (gửi lại y nguyên vẫn sai): 4xx, TRỪ lỗi của phiên đăng nhập (401, 403
/// `DMS_APP_FORBIDDEN` — đăng nhập lại là gửi được; 403 [passwordChangeRequiredCode] — đổi mật khẩu xong là gửi được),
/// 408 / 429 (tạm) và 409 (đã có trên server). Cùng luật phân loại của
/// hàng đợi đồng bộ (SyncService) — đường gửi trực tuyến dùng để quyết định "báo lỗi ngay" hay "xếp hàng gửi sau".
bool isPermanentRejection(Object e) {
  if (e is! AppException) return false;
  final c = e.statusCode;
  if (c == null || c < 400 || c >= 500) return false;
  if (c == 401 || c == 408 || c == 409 || c == 429) return false;
  return e.code != 'DMS_APP_FORBIDDEN' && e.code != nonApiResponseCode && e.code != passwordChangeRequiredCode;
}

/// Máy chủ trả 403 «không có quyền» cho MỘT cửa (thân JSON của API) — KHÔNG phải thu quyền cả app (`DMS_APP_FORBIDDEN`), không phải
/// buộc đổi mật khẩu, không phải trang HTML của proxy (#26220): khung chọn danh mục báo «không có quyền» thay vì «bật mạng».
bool isPermissionDenied(Object e) =>
    e is AppException &&
    e is! DmsAppForbiddenException &&
    e.statusCode == 403 &&
    e.code != 'DMS_APP_FORBIDDEN' &&
    e.code != nonApiResponseCode &&
    e.code != passwordChangeRequiredCode;

/// Mã gắn cho phản hồi 4xx mà thân KHÔNG phải JSON của API (trang HTML của WAF / proxy, Traefik 404 lúc nạp lại ingress khi
/// deploy…) — không phải lời từ chối của nghiệp vụ ⇒ lỗi TẠM, thử lại; coi là vĩnh viễn thì cả lô hàng đợi chết cùng lúc,
/// check-in / check-out / chấm công mất hẳn (rà soát 24/11/2026).
const String nonApiResponseCode = 'NON_API_RESPONSE';

/// [statusCode] 4xx (trừ 401) với thân [data] không phải JSON của API ⇒ [nonApiResponseCode]; ngoài ra `null`.
/// Thân dạng bytes / chuỗi (lời gọi `ResponseType.bytes` / `plain`) mà giải ra JSON object vẫn là lời của API.
String? nonApiErrorCode(int? statusCode, Object? data) {
  if (statusCode == null || statusCode < 400 || statusCode >= 500 || statusCode == 401 || data is Map) return null;
  try {
    final text = data is List<int> ? utf8.decode(data) : (data is String ? data : null);
    if (text != null && jsonDecode(text) is Map) return null;
  } catch (_) {}
  return nonApiResponseCode;
}

/// Máy chủ trả lỗi TẠM (cổng / k3s đang đổi bản: 502/503/504, 408, 429): gửi lại cùng client_uuid là đúng (server khử
/// trùng) ⇒ đường gửi trực tuyến xếp hàng như mất mạng. 500 KHÔNG tính: thường là lỗi lặp lại theo dữ liệu — xếp hàng thì
/// thử lại mãi mà người dùng tưởng đã lưu, báo ngay để họ biết.
/// Trang 4xx không phải JSON của API ([nonApiResponseCode] — WAF / proxy / Traefik lúc deploy) cũng là lỗi tạm: hàng đợi đã
/// coi nó là tạm ([isPermanentRejection]), đường trực tuyến phải cùng luật, không thì báo lỗi oan rồi người dùng bấm lại
/// (rà soát 24/11/2026).
/// 403 [passwordChangeRequiredCode] (#25831) cũng tạm: đổi mật khẩu xong là gửi được — báo lỗi thì check-in / check-out /
/// huỷ lượt trực tuyến mất, làm lại sau khi đổi là lệch giờ, toạ độ.
bool isTemporaryServerError(Object e) {
  if (e is! AppException) return false;
  return const {408, 429, 502, 503, 504}.contains(e.statusCode) ||
      e.code == nonApiResponseCode ||
      e.code == passwordChangeRequiredCode;
}
