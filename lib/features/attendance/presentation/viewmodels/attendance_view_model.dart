import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/errors/app_exceptions.dart';
import '../../../../core/sync/sync_service.dart';
import '../../data/repositories/attendance_repository_impl.dart';
import '../../domain/entities/attendance_entity.dart';
import '../../domain/repositories/attendance_repository.dart';
import '../../domain/usecases/attendance_usecases.dart';
import '../states/attendance_state.dart';

final getAttendanceConfigUseCaseProvider = Provider<GetAttendanceConfigUseCase>((ref) {
  return GetAttendanceConfigUseCase(ref.read(attendanceRepositoryProvider));
});

final punchAttendanceUseCaseProvider = Provider<PunchAttendanceUseCase>((ref) {
  return PunchAttendanceUseCase(ref.read(attendanceRepositoryProvider));
});

final uploadPunchPhotoUseCaseProvider = Provider<UploadPunchPhotoUseCase>((ref) {
  return UploadPunchPhotoUseCase(ref.read(attendanceRepositoryProvider));
});

final getAttendanceHistoryUseCaseProvider = Provider<GetAttendanceHistoryUseCase>((ref) {
  return GetAttendanceHistoryUseCase(ref.read(attendanceRepositoryProvider));
});

final getAttendanceDetailUseCaseProvider = Provider<GetAttendanceDetailUseCase>((ref) {
  return GetAttendanceDetailUseCase(ref.read(attendanceRepositoryProvider));
});


final getMobileShiftsUseCaseProvider = Provider<GetMobileShiftsUseCase>((ref) {
  return GetMobileShiftsUseCase(ref.read(attendanceRepositoryProvider));
});

final getMobileDaysUseCaseProvider = Provider<GetMobileDaysUseCase>((ref) {
  return GetMobileDaysUseCase(ref.read(attendanceRepositoryProvider));
});

final attendanceViewModelProvider =
    StateNotifierProvider.autoDispose<AttendanceViewModel, AttendanceState>((ref) {
  return AttendanceViewModel(
    getConfigUseCase: ref.read(getAttendanceConfigUseCaseProvider),
    punchUseCase: ref.read(punchAttendanceUseCaseProvider),
    uploadPhotoUseCase: ref.read(uploadPunchPhotoUseCaseProvider),
    getHistoryUseCase: ref.read(getAttendanceHistoryUseCaseProvider),
    getAttendanceDetailUseCase: ref.read(getAttendanceDetailUseCaseProvider),
    getMobileShiftsUseCase: ref.read(getMobileShiftsUseCaseProvider),
    getMobileDaysUseCase: ref.read(getMobileDaysUseCaseProvider),
    attendanceRepository: ref.read(attendanceRepositoryProvider),
    syncService: ref.read(syncServiceProvider),
  );
});

class AttendanceViewModel extends StateNotifier<AttendanceState> {
  final GetAttendanceConfigUseCase getConfigUseCase;
  final PunchAttendanceUseCase punchUseCase;
  final UploadPunchPhotoUseCase uploadPhotoUseCase;
  final GetAttendanceHistoryUseCase getHistoryUseCase;
  final GetAttendanceDetailUseCase getAttendanceDetailUseCase;
  final GetMobileShiftsUseCase? getMobileShiftsUseCase;
  final GetMobileDaysUseCase? getMobileDaysUseCase;
  final AttendanceRepository? attendanceRepository;
  final SyncService? syncService;

  /// Lượt chấm ĐÃ ghi (trực tuyến hoặc hàng đợi) mà bước lưu ảnh sau đó lỗi ⇒ bấm "Gửi" lại trong [_retryPunchWindow] dùng
  /// LẠI `client_uuid` này: server khử trùng theo nó, sinh uuid mới là ghi thêm một lượt chấm (#24698).
  String? _retryPunchUuid;
  DateTime? _retryPunchAt;

  /// Ảnh (theo loại front/back) của [_retryPunchUuid] đã xếp hàng xong, kèm đường dẫn tệp đã gửi — bấm lại với CÙNG tệp
  /// thì không xếp lại (ảnh trùng); chụp lại tệp khác thì xếp ảnh mới.
  final Map<String, (String, AttendancePunchPhotoEntity)> _retryQueuedPhotos = {};

  /// Khoảng còn coi là "bấm lại cùng lượt" — quá khoảng này là lượt chấm MỚI (không được trả lượt cũ dưới dạng trùng).
  /// Trần kỹ thuật của luồng thử lại trên máy, không phải tham số nghiệp vụ.
  static const Duration _retryPunchWindow = Duration(minutes: 2);

  AttendanceViewModel({
    required this.getConfigUseCase,
    required this.punchUseCase,
    required this.uploadPhotoUseCase,
    required this.getHistoryUseCase,
    required this.getAttendanceDetailUseCase,
    this.getMobileShiftsUseCase,
    this.getMobileDaysUseCase,
    this.attendanceRepository,
    this.syncService,
  }) : super(const AttendanceState()) {
    loadInitialData();
  }

  /// Số thứ tự lượt [loadInitialData] — lượt cũ về muộn bị bỏ.
  int _loadSeq = 0;

  /// Tăng lúc BẮT ĐẦU và lúc XONG mỗi lượt chấm: [loadInitialData] chạy đè lên lượt chấm (quay về từ máy ảnh là app tải lại) mang
  /// dữ liệu TRƯỚC khi chấm ⇒ không được ghi đè, nút sẽ quay lại «Chấm Vào».
  int _punchEpoch = 0;

  /// Tải dữ liệu ban đầu khi mở màn hình (§2 & §5)
  Future<void> loadInitialData({double? lat, double? lng}) async {
    final seq = ++_loadSeq;
    final epoch = _punchEpoch;
    state = state.copyWith(
      status: AttendanceStatus.loading,
      errorMessage: null,
    );

    try {
      // 1. Tải cấu hình và danh sách địa điểm
      final config = await getConfigUseCase(lat: lat, lng: lng);

      // 2. Tải lịch sử chấm công của chính mình
      final history = await getHistoryUseCase(days: state.selectedDays);

      // 3. Lượt chấm gần nhất hôm nay
      final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final todayPunches = history.where((p) => p.punchAt.startsWith(todayStr)).toList();

      AttendancePunchEntity? latest;
      if (todayPunches.isNotEmpty) {
        todayPunches.sort((a, b) => a.punchAt.compareTo(b.punchAt));
        latest = todayPunches.last;
      }

      final legacyDetail = await getAttendanceDetailUseCase();

      // 4. Tải lịch ca làm việc (§8: GET /attendance/mobile/shifts?days=7)
      List<AttendanceShiftScheduleEntity> shiftsList = [];
      try {
        if (getMobileShiftsUseCase != null) {
          shiftsList = await getMobileShiftsUseCase!(days: 7);
        }
      } catch (shiftErr) {
        debugPrint('[AttendanceViewModel] Không tải được lịch ca tuần: $shiftErr');
      }

      // Nhắc vào/ra ca: CHỈ push của server theo ca thật (21/10/2026) — app không tự đặt lịch nhắc cục bộ nữa.

      if (!mounted || seq != _loadSeq) return;
      if (epoch != _punchEpoch && state.config != null) {
        state = state.copyWith(
          status: AttendanceStatus.loaded,
          detail: legacyDetail,
          shifts: shiftsList,
          errorMessage: state.errorMessage,
          successMessage: state.successMessage,
        );
        unawaited(loadMonthResults());
        return;
      }

      // Lựa chọn địa điểm chấm công: giữ lựa chọn cũ hoặc chọn địa điểm gần nhất
      final (activeLoc, picked) = _pickLocation(config);

      state = state.copyWith(
        status: AttendanceStatus.loaded,
        config: config,
        selectedLocation: activeLoc,
        locationPickedByUser: picked,
        history: history,
        latestPunch: latest,
        detail: legacyDetail,
        shifts: shiftsList,
        errorMessage: null,
      );
      unawaited(loadMonthResults());
    } catch (e) {
      debugPrint('[AttendanceViewModel] Lỗi load dữ liệu: $e');
      if (!mounted || seq != _loadSeq) return;
      state = state.copyWith(
        status: AttendanceStatus.error,
        errorMessage: e.toString().replaceAll('AppException: ', ''),
      );
    }
  }

  /// Tháng lịch chấm công đang xem — lần tải lại toàn màn (`loadInitialData`) giữ đúng tháng này, không nhảy về tháng hiện tại.
  DateTime _viewedMonth = DateTime(DateTime.now().year, DateTime.now().month, 1);

  /// Số thứ tự lượt tải gần nhất — lượt cũ về muộn (bấm chuyển tháng liên tục) bị bỏ, không đè tháng đang xem.
  int _monthRequest = 0;

  /// Tải kết quả bảng công (vào muộn / ra sớm) của một tháng cho lịch chấm công — server đã tính, app không tự đếm.
  /// GET /attendance/mobile/days?month=yyyy-MM (§8.4). Người nhiều mã NV có thể ra nhiều dòng một ngày ⇒ giữ TỪNG dòng.
  Future<void> loadMonthResults([DateTime? month]) async {
    if (getMobileDaysUseCase == null) return;
    if (month != null) _viewedMonth = DateTime(month.year, month.month, 1);
    final req = ++_monthRequest;
    try {
      final monthKey = DateFormat('yyyy-MM').format(_viewedMonth);
      final rows = await getMobileDaysUseCase!(monthKey);
      if (req != _monthRequest || !mounted) return;
      final results = <String, List<AttendanceDayResultEntity>>{};
      for (final r in rows) {
        results.putIfAbsent(r.workDate, () => []).add(r);
      }
      // copyWith xoá thông báo khi không truyền — giữ nguyên để lần tải chạy ngầm này không nuốt câu báo vừa hiện.
      state = state.copyWith(
        dayResults: results,
        dayResultsMonth: monthKey,
        errorMessage: state.errorMessage,
        successMessage: state.successMessage,
      );
    } catch (e) {
      debugPrint('[AttendanceViewModel] Không tải được kết quả công tháng: $e');
    }
  }

  /// Thứ tự lượt tải cấu hình theo vị trí: lượt về MUỘN hơn lượt mới hơn (mạng chậm, hoặc chạy ngầm sau
  /// [applyPositionLocally]) mang khoảng cách của vị trí CŨ — bỏ, không đè.
  int _locationRefreshSeq = 0;

  /// Cập nhật toạ độ GPS của người dùng và gọi lại config để tính khoảng cách (§2)
  Future<void> updateUserLocation(Position position) async {
    final seq = ++_locationRefreshSeq;
    state = state.copyWith(
      currentPosition: position,
      errorMessage: state.errorMessage,
      successMessage: state.successMessage,
    );
    try {
      final updatedConfig = await getConfigUseCase(
        lat: position.latitude,
        lng: position.longitude,
      );
      if (!mounted || seq != _locationRefreshSeq) return;
      // Lịch sử còn lượt chờ gửi: có thể đã gửi xong ở nền ⇒ tải lại CÙNG cấu hình, không thì giờ Ra vừa chấm biến mất khi khối
      // "hôm nay" mới của máy chủ chưa tính lượt đó.
      List<AttendancePunchEntity>? history;
      if (state.history.any((p) => p.id <= 0)) {
        try {
          history = await getHistoryUseCase(days: state.selectedDays);
        } catch (e) {
          debugPrint('[AttendanceViewModel] Lỗi tải lại lịch sử: $e');
        }
      }
      if (!mounted || seq != _locationRefreshSeq) return;

      final (activeLoc, picked) = _pickLocation(updatedConfig);

      state = state.copyWith(
        config: updatedConfig,
        history: history,
        selectedLocation: activeLoc,
        locationPickedByUser: picked,
        errorMessage: state.errorMessage,
        successMessage: state.successMessage,
      );
    } catch (e) {
      debugPrint('[AttendanceViewModel] Lỗi refresh config theo vị trí: $e');
    }
  }

  /// Như [updateUserLocation] nhưng KHÔNG CHỜ máy chủ: khoảng cách tới từng địa điểm tính ngay trên máy theo [position]
  /// (cùng phép đo với server — [AttendanceConfigEntity.withDistancesFrom]) để xét vùng tức thì. Dùng lúc bấm "Chấm
  /// công": chờ một vòng mạng (0,3–1s trên 4G) ở đây chỉ kéo dài thời gian người dùng đứng chờ, mà server vẫn tự kiểm vùng
  /// khi nhận lượt. Cấu hình server (trạng thái hôm nay, địa điểm vừa đổi) vẫn được tải lại NGẦM sau đó — không mất độ
  /// tươi so với trước, chỉ không bắt người dùng chờ. Chưa có cấu hình thì rơi về [updateUserLocation].
  Future<void> applyPositionLocally(Position position) async {
    final config = state.config;
    if (config == null) return updateUserLocation(position);
    final updated = config.withDistancesFrom(position.latitude, position.longitude);
    final (activeLoc, picked) = _pickLocation(updated);
    state = state.copyWith(
      currentPosition: position,
      config: updated,
      selectedLocation: activeLoc,
      locationPickedByUser: picked,
      errorMessage: state.errorMessage,
      successMessage: state.successMessage,
    );
    unawaited(updateUserLocation(position));
  }

  /// Địa điểm chấm công sau khi tải lại [config]: giữ địa điểm người dùng TỰ chọn nếu còn trong danh sách; còn lại theo địa
  /// điểm gần nhất (và thôi coi là tự chọn — giữ bản thay thế tự động là lại kẹt địa điểm cũ, #24698 vòng 3).
  (AttendanceLocationItemEntity?, bool) _pickLocation(AttendanceConfigEntity config) {
    final selected = state.locationPickedByUser ? state.selectedLocation : null;
    final match = selected == null ? null : config.locations.where((l) => l.id == selected.id).firstOrNull;
    return match != null ? (match, true) : (config.closestLocation, false);
  }

  /// Địa điểm gửi lên khi chấm: CHỈ khi người dùng TỰ chọn. Địa điểm app tự chọn theo khoảng cách không gửi — server
  /// tự dò (đứng trong điểm bán kính nào ghi điểm đó, ngoài hết mới rơi về "Mọi nơi"); gửi nó là biến lựa chọn tự động
  /// thành ràng buộc và chặn oan người ngoài văn phòng của nhóm có "Mọi nơi".
  int? get _chosenGeofenceId => state.locationPickedByUser ? state.selectedLocation?.id : null;

  /// Người dùng chủ động chọn địa điểm chấm công
  void selectLocation(AttendanceLocationItemEntity location) {
    state = state.copyWith(selectedLocation: location, locationPickedByUser: true);
  }

  /// Bỏ địa điểm người dùng tự chọn — gọi mỗi lần MỞ màn chấm công (chủ hệ thống chốt 06/11/2026, #24698 vòng 8). VM sống
  /// suốt phiên (Trang chủ giữ) ⇒ lựa chọn buổi sáng còn gửi `geofence_id` buổi chiều, server chặn 422 khi đứng ngoài nó.
  void forgetPickedLocation() {
    if (!state.locationPickedByUser) return;
    state = state.copyWith(
      selectedLocation: state.config?.closestLocation ?? state.selectedLocation,
      locationPickedByUser: false,
    );
  }

  /// Đổi khoảng thời gian xem lịch sử (§5)
  Future<void> setHistoryDays(int days) async {
    state = state.copyWith(selectedDays: days);
    try {
      final history = await getHistoryUseCase(days: days);
      state = state.copyWith(history: history);
    } catch (e) {
      debugPrint('[AttendanceViewModel] Lỗi tải lịch sử $days ngày: $e');
    }
  }

  /// Thực hiện một lượt chấm công (§3)
  /// Trả về đối tượng lượt chấm thành công hoặc null nếu thất bại
  Future<AttendancePunchEntity?> punch({
    required Position position,
    bool addToHistory = true,
  }) async {
    // 🔴 QUY TẮC §3: client_uuid SINH LÚC BẤM NÚT
    final clickUuid = const Uuid().v4();
    _punchEpoch++;

    state = state.copyWith(
      isPunching: true,
      errorMessage: null,
      successMessage: null,
    );

    try {
      final punchResult = await punchUseCase(
        lat: position.latitude,
        lng: position.longitude,
        accuracyM: position.accuracy,
        isMockLocation: position.isMocked,
        clientUuid: clickUuid,
        geofenceId: _chosenGeofenceId,
      );

      final msg = punchResult.duplicate
          ? 'Lượt chấm này đã có trên hệ thống trước đó.'
          : 'Đã ghi nhận chấm công lúc ${punchResult.timeFormatted}.';

      if (addToHistory) {
        // Cập nhật danh sách lịch sử
        final updatedHistory = List<AttendancePunchEntity>.from(state.history);
        updatedHistory.removeWhere((p) => p.clientUuid == punchResult.clientUuid);
        updatedHistory.insert(0, punchResult);

        state = state.copyWith(
          isPunching: false,
          latestPunch: punchResult,
          history: updatedHistory,
          successMessage: msg,
          errorMessage: null,
        );
      } else {
        state = state.copyWith(
          isPunching: false,
          latestPunch: punchResult,
          successMessage: msg,
          errorMessage: null,
        );
      }

      _refreshTodayAfterPunch(punchResult, position);
      return punchResult;
    } catch (e) {
      final msg = e.toString().replaceAll('AppException: ', '').replaceAll('ServerException: ', '');
      debugPrint('[AttendanceViewModel] Lỗi chấm công: $msg');
      state = state.copyWith(
        isPunching: false,
        errorMessage: msg,
      );
      return null;
    }
  }

  /// Gửi lượt chấm công thật kèm ảnh (§3 & §4)
  /// Tối ưu UX: Ghi nhận lượt chấm nhanh, chuyển ảnh vào hàng đợi upload nền SyncService,
  /// cập nhật giao diện lập tức (Optimistic UI) giúp người dùng không phải chờ đợi.
  Future<bool> submitPunchWithPhotos({
    required Position position,
    File? frontPhoto,
    File? backPhoto,
    void Function(double progress, String status)? onProgress,
  }) async {
    _punchEpoch++;
    state = state.copyWith(
      isPunching: true,
      errorMessage: null,
      successMessage: null,
    );

    try {
      onProgress?.call(0.20, 'Đang ghi nhận lượt chấm công...');

      // 1. Gửi lượt chấm công lên server (§3) hoặc lưu offline nếu mất mạng
      final retryAt = _retryPunchAt;
      final clickUuid = (_retryPunchUuid != null &&
              retryAt != null &&
              DateTime.now().difference(retryAt) < _retryPunchWindow)
          ? _retryPunchUuid!
          : const Uuid().v4();
      if (clickUuid != _retryPunchUuid) _retryQueuedPhotos.clear();
      _retryPunchUuid = null;
      final punchResult = await punchUseCase(
        lat: position.latitude,
        lng: position.longitude,
        accuracyM: position.accuracy,
        isMockLocation: position.isMocked,
        clientUuid: clickUuid,
        geofenceId: _chosenGeofenceId,
      );

      // Từ đây lượt chấm đã có (server hoặc hàng đợi): lỗi ở bước sau mà người dùng bấm lại ⇒ cùng lượt.
      _retryPunchUuid = clickUuid;
      _retryPunchAt = DateTime.now();

      final List<AttendancePunchPhotoEntity> attachedPhotos = [];

      // 2. Chuyển ảnh vào hàng đợi nền và gắn ngay vào bản ghi chấm công cục bộ
      if (frontPhoto != null && attendanceRepository != null) {
        onProgress?.call(0.50, 'Đang lưu ảnh chân dung...');
        final frontCached = _retryQueuedPhotos['front'];
        final frontEntity = (frontCached != null && frontCached.$1 == frontPhoto.path ? frontCached.$2 : null) ??
            await attendanceRepository!.enqueuePunchPhoto(
              punchId: punchResult.id,
              file: frontPhoto,
              photoType: 'front',
              lat: position.latitude,
              lng: position.longitude,
              parentUuid: punchResult.clientUuid,
            );
        _retryQueuedPhotos['front'] = (frontPhoto.path, frontEntity);
        attachedPhotos.add(frontEntity);
      }

      if (backPhoto != null && attendanceRepository != null) {
        onProgress?.call(0.80, 'Đang lưu ảnh khung cảnh...');
        final backCached = _retryQueuedPhotos['back'];
        final backEntity = (backCached != null && backCached.$1 == backPhoto.path ? backCached.$2 : null) ??
            await attendanceRepository!.enqueuePunchPhoto(
              punchId: punchResult.id,
              file: backPhoto,
              photoType: 'back',
              lat: position.latitude,
              lng: position.longitude,
              parentUuid: punchResult.clientUuid,
            );
        _retryQueuedPhotos['back'] = (backPhoto.path, backEntity);
        attachedPhotos.add(backEntity);
      }

      _retryPunchUuid = null;
      _retryQueuedPhotos.clear();
      // Kích hoạt tiến trình đồng bộ ảnh chạy nền
      syncService?.syncQueue();

      onProgress?.call(1.0, 'Đã chấm công thành công!');

      final updatedRequirements = AttendanceRequirementsEntity(
        photoCount: attachedPhotos.length,
        minPhotos: state.config?.photo.minPhotos ?? 2,
        maxPhotos: state.config?.photo.maxPhotos ?? 10,
        needFront: !attachedPhotos.any((p) => p.photoType == 'front'),
        needBack: !attachedPhotos.any((p) => p.photoType == 'back'),
        requireBoth: true,
        satisfied: true,
      );

      final livePunchWithPhotos = AttendancePunchEntity(
        id: punchResult.id,
        punchAt: punchResult.punchAt,
        clientUuid: punchResult.clientUuid,
        direction: punchResult.direction,
        directionLabel: punchResult.directionLabel,
        lat: punchResult.lat,
        lng: punchResult.lng,
        accuracyM: punchResult.accuracyM,
        geofenceId: punchResult.geofenceId,
        geofenceName: punchResult.geofenceName,
        isOutsideGeofence: punchResult.isOutsideGeofence,
        isMockLocation: punchResult.isMockLocation,
        isTimeTampered: punchResult.isTimeTampered,
        duplicate: punchResult.duplicate,
        photos: attachedPhotos,
        requirements: updatedRequirements,
      );

      final updatedHistory = List<AttendancePunchEntity>.from(state.history);
      updatedHistory.removeWhere((p) => p.clientUuid == punchResult.clientUuid);
      updatedHistory.insert(0, livePunchWithPhotos);

      // Làm mới lịch sử từ server nếu có
      List<AttendancePunchEntity> finalHistory = updatedHistory;
      try {
        final refreshedHistory = await getHistoryUseCase(days: state.selectedDays);
        if (refreshedHistory.isNotEmpty) {
          finalHistory = refreshedHistory;
        }
      } catch (_) {}

      final msg = punchResult.duplicate
          ? 'Lượt chấm này đã có trên hệ thống trước đó.'
          : 'Đã ghi nhận chấm công lúc ${punchResult.timeFormatted}.';

      state = state.copyWith(
        isPunching: false,
        latestPunch: livePunchWithPhotos,
        history: finalHistory,
        successMessage: msg,
        errorMessage: null,
      );

      _refreshTodayAfterPunch(punchResult, position);
      return true;
    } catch (e) {
      final msg = e.toString().replaceAll('AppException: ', '').replaceAll('ServerException: ', '');
      debugPrint('[AttendanceViewModel] Lỗi gửi lượt chấm thật: $msg');
      state = state.copyWith(
        isPunching: false,
        errorMessage: msg,
      );
      return false;
    }
  }

  /// Số thứ tự lần tải lại cấu hình sau khi chấm gần nhất — lần cũ về muộn bị bỏ, không đè cấu hình mới hơn.
  int _todayRefreshSeq = 0;

  /// Lượt vừa chấm đã lên máy chủ ⇒ tải lại cấu hình (khối "hôm nay": nút Vào/Ra, giờ Vào/Ra) theo vị trí lúc chấm, chạy
  /// nền — không thì nút / giờ đứng nguyên tới lần tải sau (#24698 nhóm 4). Như [updateUserLocation] (khớp lại địa điểm
  /// đang chọn), và GIỮ câu báo đang hiện (copyWith xoá nếu không truyền).
  /// Lượt chờ gửi cũng tải lại: kho cấu hình tự cộng các lượt chờ gửi hôm nay vào khối "hôm nay" (nút sang «Chấm Ra»);
  /// ngoại tuyến đọc bộ đệm trong máy, nhanh. Không tự đẩy trong RAM — chồng lên khối đã cộng sẵn là đếm đôi (05/12/2026).
  void _refreshTodayAfterPunch(AttendancePunchEntity punch, Position position) {
    final seq = ++_todayRefreshSeq;
    _punchEpoch++;
    unawaited(() async {
      try {
        // Lượt chờ gửi: máy chủ chưa có nó ⇒ chỉ đọc bản lưu (kho cộng lượt chờ gửi), không chờ mạng hỏng tới 15 s trong khi
        // nút vẫn «Chấm Vào» (#26462).
        final config = await getConfigUseCase(lat: position.latitude, lng: position.longitude, cacheOnly: punch.id <= 0);
        if (!mounted || seq != _todayRefreshSeq) return;
        final (activeLoc, picked) = _pickLocation(config);
        state = state.copyWith(
          config: config,
          selectedLocation: activeLoc,
          locationPickedByUser: picked,
          successMessage: state.successMessage,
          errorMessage: state.errorMessage,
        );
      } catch (e) {
        debugPrint('[AttendanceViewModel] Lỗi tải lại cấu hình sau khi chấm: $e');
      }
    }());
  }

  /// `client_uuid` của lượt chấm [punchId] trong màn (lượt mới nhất hoặc lịch sử); `null` khi không thấy.
  String? _clientUuidOfPunch(int punchId) {
    final latest = state.latestPunch;
    if (latest != null && latest.id == punchId) return latest.clientUuid;
    for (final p in state.history) {
      if (p.id == punchId) return p.clientUuid;
    }
    return null;
  }

  /// Tải ảnh camera bổ sung cho lượt chấm (§4). [punchClientUuid]: `client_uuid` của chính lượt đó (nơi gọi đang cầm
  /// lượt) — thiếu thì dò trong lượt mới nhất / lịch sử đang nạp. - Chạy nền và cập nhật UI ngay lập tức
  Future<AttendancePunchPhotoEntity?> uploadPunchPhoto({
    required int punchId,
    required File file,
    required String photoType,
    double? lat,
    double? lng,
    String? punchClientUuid,
  }) async {
    state = state.copyWith(isUploadingPhoto: true, errorMessage: null);

    try {
      AttendancePunchPhotoEntity photo;
      if (attendanceRepository != null) {
        // Lượt cha = CHÍNH lượt được bổ sung ảnh (có thể là lượt cũ trong lịch sử), không phải lượt mới nhất: lượt chấm
        // ngoại tuyến (id âm) được dò id máy chủ qua lượt cha ⇒ lấy lượt mới nhất là gắn ảnh vào nhầm lượt (#24698).
        // Lượt đọc từ máy chủ thiếu `client_uuid` mang chuỗi rỗng ⇒ coi như không có.
        String? nonEmpty(String? v) => (v == null || v.isEmpty) ? null : v;
        final parentUuid = nonEmpty(punchClientUuid) ?? nonEmpty(_clientUuidOfPunch(punchId));
        if (parentUuid == null && punchId <= 0) {
          throw const AppException('Không tìm thấy lượt chấm công cần bổ sung ảnh. Vui lòng tải lại màn hình.');
        }
        photo = await attendanceRepository!.enqueuePunchPhoto(
          punchId: punchId,
          file: file,
          photoType: photoType,
          takenAt: DateTime.now(),
          lat: lat,
          lng: lng,
          parentUuid: parentUuid,
        );
        syncService?.syncQueue();
      } else {
        photo = await uploadPhotoUseCase(
          punchId: punchId,
          file: file,
          photoType: photoType,
          takenAt: DateTime.now(),
          lat: lat,
          lng: lng,
        );
      }

      // Cập nhật lượt được bổ sung ảnh — lượt mới nhất HOẶC lượt cũ trong lịch sử (trước đây chỉ lượt mới nhất ⇒ lượt cũ
      // vẫn hiện "Thiếu ảnh" dù ảnh đã vào hàng đợi, #24698 nhóm 4).
      final latest = state.latestPunch;
      final target = (latest != null && latest.id == punchId)
          ? latest
          : state.history.where((p) => p.id == punchId).firstOrNull;
      if (target != null) {
        final currentPhotos = List<AttendancePunchPhotoEntity>.from(target.photos);
        currentPhotos.removeWhere((p) => p.photoType == photoType);
        currentPhotos.add(photo);

        final hasFront = currentPhotos.any((p) => p.photoType == 'front');
        final hasBack = currentPhotos.any((p) => p.photoType == 'back');

        final updatedRequirements = AttendanceRequirementsEntity(
          photoCount: currentPhotos.length,
          minPhotos: state.config?.photo.minPhotos ?? 2,
          maxPhotos: state.config?.photo.maxPhotos ?? 10,
          needFront: !hasFront,
          needBack: !hasBack,
          requireBoth: true,
          satisfied: hasFront && hasBack,
        );

        final updatedPunch = AttendancePunchEntity(
          id: target.id,
          punchAt: target.punchAt,
          clientUuid: target.clientUuid,
          lat: target.lat,
          lng: target.lng,
          accuracyM: target.accuracyM,
          geofenceId: target.geofenceId,
          geofenceName: target.geofenceName,
          isOutsideGeofence: target.isOutsideGeofence,
          isMockLocation: target.isMockLocation,
          isTimeTampered: target.isTimeTampered,
          duplicate: target.duplicate,
          direction: target.direction,
          directionLabel: target.directionLabel,
          photos: currentPhotos,
          requirements: updatedRequirements,
        );

        final updatedHistory = List<AttendancePunchEntity>.from(state.history);
        final idx = updatedHistory.indexWhere((p) => p.id == punchId);
        if (idx >= 0) {
          updatedHistory[idx] = updatedPunch;
        }

        state = state.copyWith(
          isUploadingPhoto: false,
          latestPunch: identical(target, latest) ? updatedPunch : latest,
          history: updatedHistory,
        );
      } else {
        state = state.copyWith(isUploadingPhoto: false);
      }

      return photo;
    } catch (e) {
      debugPrint('[AttendanceViewModel] Lỗi upload ảnh chấm công: $e');
      state = state.copyWith(
        isUploadingPhoto: false,
        // toString() của AppException kèm "(code: …, error_code: …)" — người dùng chỉ cần câu báo.
        errorMessage: e is AppException ? e.message : e.toString(),
      );
      return null;
    }
  }

  /// Tương thích ngược
  Future<void> loadAttendance() async {
    await loadInitialData();
  }

  void clearMessages() {
    state = state.copyWith(errorMessage: null, successMessage: null);
  }

}
