import 'dart:io';
import '../entities/attendance_entity.dart';

abstract class AttendanceRepository {
  /// Lấy cấu hình chấm công và danh sách địa điểm (§2)
  /// [cacheOnly]: chỉ đọc bản lưu trong máy (cộng lượt chờ gửi), không gọi mạng — dùng ngay sau lượt chấm chờ gửi.
  Future<AttendanceConfigEntity> getConfig({double? lat, double? lng, bool cacheOnly = false});

  /// Gửi một lượt chấm công (§3)
  Future<AttendancePunchEntity> punch({
    required double lat,
    required double lng,
    double? accuracyM,
    bool? isMockLocation,
    String? clientUuid,
    int? geofenceId,
  });

  /// Tải ảnh camera cho lượt chấm (§4)
  Future<AttendancePunchPhotoEntity> uploadPunchPhoto({
    required int punchId,
    required File file,
    required String photoType,
    DateTime? takenAt,
    double? lat,
    double? lng,
    String? parentUuid,
  });

  /// Đưa ảnh chấm công vào hàng đợi để tải ngầm chạy nền (§4)
  Future<AttendancePunchPhotoEntity> enqueuePunchPhoto({
    required int punchId,
    required File file,
    required String photoType,
    DateTime? takenAt,
    double? lat,
    double? lng,
    String? parentUuid,
  });

  /// Lấy lịch sử chấm công của chính mình (§5)
  Future<List<AttendancePunchEntity>> getHistory({int days = 7});

  /// Lấy lịch ca làm việc nhiều ngày (§8.2 API-NHAC-CA-MOBILE-2026-10-17.md)
  Future<List<AttendanceShiftScheduleEntity>> getMobileShifts({String? from, int days = 7});

  /// Kết quả bảng công của tháng `yyyy-MM` — đi muộn / về sớm do server tính (§8.4 API-NHAC-CA-MOBILE-2026-10-17.md)
  Future<List<AttendanceDayResultEntity>> getMobileDays(String month);

  /// Hỗ trợ tương thích ngược
  Future<AttendanceDetailEntity> getAttendanceDetail();
}
