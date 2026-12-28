import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import '../../domain/entities/attendance_entity.dart';

enum AttendanceStatus { initial, loading, loaded, error }

class AttendanceState {
  final AttendanceStatus status;
  final AttendanceConfigEntity? config;
  final AttendanceLocationItemEntity? selectedLocation;
  /// [selectedLocation] do người dùng TỰ chọn — chỉ khi đó mới giữ qua các lần tải lại; app tự chọn thì luôn theo địa điểm
  /// gần nhất (lần chọn đầu khi chưa có GPS là địa điểm đầu theo tên — giữ nó là chặn oan "ngoài vùng", #24698 vòng 3).
  final bool locationPickedByUser;
  final List<AttendancePunchEntity> history;
  final AttendancePunchEntity? latestPunch;
  final int selectedDays;
  final bool isPunching;
  final bool isUploadingPhoto;
  final String? errorMessage;
  final String? successMessage;
  final AttendanceDetailEntity? detail;
  final Position? currentPosition;
  final List<AttendanceShiftScheduleEntity> shifts;
  /// Kết quả bảng công theo ngày `yyyy-MM-dd` của tháng [dayResultsMonth] (server tính — vào muộn / ra sớm). Mỗi ngày một
  /// danh sách: người nhiều mã NV có nhiều bảng công cùng ngày.
  final Map<String, List<AttendanceDayResultEntity>> dayResults;
  /// Tháng `yyyy-MM` mà [dayResults] thuộc về; `null` = chưa tải được tháng nào.
  final String? dayResultsMonth;

  const AttendanceState({
    this.status = AttendanceStatus.initial,
    this.config,
    this.selectedLocation,
    this.locationPickedByUser = false,
    this.history = const [],
    this.latestPunch,
    this.selectedDays = 30,
    this.isPunching = false,
    this.isUploadingPhoto = false,
    this.errorMessage,
    this.successMessage,
    this.detail,
    this.currentPosition,
    this.shifts = const [],
    this.dayResults = const {},
    this.dayResultsMonth,
  });

  /// Kiểm tra tài khoản có được phép chấm công hay không (§1.2 & §2)
  bool get canPunch => config?.canPunch ?? true;

  /// Lý do bị chặn từ server (nếu canPunch = false)
  String? get blockedReason => config?.blockedReason;

  /// Đã khai địa điểm chấm công nào chưa (§0)
  bool get hasLocations => config != null && config!.locations.isNotEmpty;

  /// Nhóm có chặn cứng ngoài vùng hay không (§2 group.enforce_geofence)
  bool get isGeofenceEnforced => config?.group.enforceGeofence ?? true;

  /// Địa điểm gần nhất do hệ thống xác định theo GPS
  AttendanceLocationItemEntity? get closestLocation => config?.closestLocation;

  /// Địa điểm chấm công đang chọn (ưu tiên lựa chọn của người dùng, mặc định theo địa điểm gần nhất)
  AttendanceLocationItemEntity? get activeLocation {
    if (selectedLocation != null) return selectedLocation;
    return closestLocation;
  }

  /// Người dùng có đang đứng trong bán kính của địa điểm chấm công đang chọn hay không
  bool get isWithinGeofence {
    if (config == null || config!.locations.isEmpty) return false;
    final active = activeLocation;
    if (active != null) {
      return active.isWithinRadius;
    }
    return config!.isWithinAnyGeofence();
  }

  /// Có bị chặn do ngoài vùng không
  bool get isBlockedByGeofence {
    if (config == null) return false;
    if (config!.locations.isEmpty) return true; // Chưa khai địa điểm nào
    if (isGeofenceEnforced && !isWithinGeofence) return true;
    return false;
  }

  /// Lượt chấm gần nhất có đang thiếu ảnh không
  bool get needsPhotos =>
      latestPunch != null && !latestPunch!.requirements.satisfied;

  /// Giờ Vào / giờ Ra gần nhất hôm nay — một nguồn cho Trang chủ và màn Chấm công; `null` = hôm nay chưa chấm lượt nào.
  ///
  /// Giờ Vào theo khối "hôm nay" của máy chủ (gồm cả lượt ở MÁY chấm công). Lịch sử trong app chỉ có lượt chấm bằng app nên
  /// KHÔNG so số lượt hai bên; nó chỉ bù hai việc: chưa có khối máy chủ thì lượt sớm nhất = Vào, và lượt app MỚI HƠN giờ Ra
  /// máy chủ đang giữ (bảng công 15 phút mới nhận lượt mới) = Ra gần nhất. Lượt máy chủ ghi chiều "Vào" (bấm lại trong vài
  /// phút, bảng công ghi thiếu ra) không thành Ra; máy chủ ghi thiếu Vào thì giờ Vào để trống, không lấy lượt Ra thế vào.
  AttendanceTodayEntity? get todaySummary {
    DateTime? parse(String? raw) => raw == null ? null : DateTime.tryParse(raw.replaceAll(' ', 'T'))?.toLocal();
    final block = config?.currentToday;
    final server = (block?.punchCount ?? 0) > 0 ? block : null;
    final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final punches = [
      for (final p in history)
        if (p.punchAt.startsWith(todayStr) && p.punchAtDateTime != null) 
          // Lượt chờ gửi đã được kho cộng sẵn vào khối "hôm nay"; bản trong lịch sử mang giờ MÁY, lệch giờ máy chủ ghi cho
          // chính lượt đó ⇒ tính lại là lượt Vào thành Ra.
          if (server == null || p.id > 0) (at: p.punchAtDateTime!.toLocal(), isIn: p.direction == 'in'),
    ]..sort((a, b) => a.at.compareTo(b.at));
    if (server == null && punches.isEmpty) return null;

    final inAt = server == null ? punches.first.at : parse(server.firstInAt);
    var outAt = parse(server?.lastOutAt);
    for (final p in punches) {
      if (!p.isIn && (inAt == null || p.at.isAfter(inAt)) && (outAt == null || p.at.isAfter(outAt))) outAt = p.at;
    }
    String? raw(DateTime? d) => d == null ? null : DateFormat('yyyy-MM-dd HH:mm:ss').format(d);
    return AttendanceTodayEntity(
      workDate: todayStr,
      punchCount: math.max(server?.punchCount ?? 0, punches.length),
      firstInAt: raw(inAt),
      lastOutAt: raw(outAt),
      shift: block?.shift,
    );
  }

  /// Chuỗi thời gian làm việc HH:mm:ss tại [now]: từ giờ Vào tới giờ Ra GẦN NHẤT (chấm Ra thêm thì tính tới lượt mới); chưa
  /// chấm Ra thì đếm tới [now]. Chưa có giờ Vào ⇒ 00:00:00. Màn tự gọi mỗi giây, KHÔNG cập nhật state mỗi giây.
  static String workDurationAt(AttendanceTodayEntity? today, DateTime now) {
    DateTime? parse(String? raw) => raw == null ? null : DateTime.tryParse(raw.replaceAll(' ', 'T'));
    final inAt = parse(today?.firstInAt);
    final seconds = inAt == null ? 0 : (parse(today?.lastOutAt) ?? now).difference(inAt).inSeconds;
    final total = seconds < 0 ? 0 : seconds;
    final hours = (total ~/ 3600).toString().padLeft(2, '0');
    final minutes = ((total % 3600) ~/ 60).toString().padLeft(2, '0');
    return '$hours:$minutes:${(total % 60).toString().padLeft(2, '0')}';
  }

  AttendanceState copyWith({
    AttendanceStatus? status,
    AttendanceConfigEntity? config,
    AttendanceLocationItemEntity? selectedLocation,
    bool? locationPickedByUser,
    List<AttendancePunchEntity>? history,
    AttendancePunchEntity? latestPunch,
    int? selectedDays,
    bool? isPunching,
    bool? isUploadingPhoto,
    String? errorMessage,
    String? successMessage,
    AttendanceDetailEntity? detail,
    Position? currentPosition,
    List<AttendanceShiftScheduleEntity>? shifts,
    Map<String, List<AttendanceDayResultEntity>>? dayResults,
    String? dayResultsMonth,
  }) {
    return AttendanceState(
      status: status ?? this.status,
      config: config ?? this.config,
      selectedLocation: selectedLocation ?? this.selectedLocation,
      locationPickedByUser: locationPickedByUser ?? this.locationPickedByUser,
      history: history ?? this.history,
      latestPunch: latestPunch ?? this.latestPunch,
      selectedDays: selectedDays ?? this.selectedDays,
      isPunching: isPunching ?? this.isPunching,
      isUploadingPhoto: isUploadingPhoto ?? this.isUploadingPhoto,
      errorMessage: errorMessage,
      successMessage: successMessage,
      detail: detail ?? this.detail,
      currentPosition: currentPosition ?? this.currentPosition,
      shifts: shifts ?? this.shifts,
      dayResults: dayResults ?? this.dayResults,
      dayResultsMonth: dayResultsMonth ?? this.dayResultsMonth,
    );
  }
}
