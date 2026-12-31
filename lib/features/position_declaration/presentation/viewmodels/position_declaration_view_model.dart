// ignore_for_file: prefer_initializing_formals
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import '../../../../core/rules/mobile_rules_model.dart';
import '../../../../core/rules/mobile_rules_service.dart';
import '../../../../core/services/location_service.dart';
import '../../../../core/errors/app_exceptions.dart';
import '../../../../core/utils/geo.dart';
import '../../../../core/utils/photo_watermark_helper.dart';
import '../../../../core/utils/photo_temp_files.dart';
import '../../../../core/utils/string_utils.dart';
import '../../domain/entities/position_declaration_entity.dart';
import '../../domain/entities/position_reason_entity.dart';
import '../../domain/repositories/position_declaration_repository.dart';
import '../../data/repositories/position_declaration_repository_impl.dart';
import '../states/position_declaration_state.dart';

final positionDeclarationViewModelProvider = StateNotifierProvider<
    PositionDeclarationViewModel, PositionDeclarationState>((ref) {
  return PositionDeclarationViewModel(
    repository: ref.read(positionDeclarationRepositoryProvider),
    locationService: ref.read(locationServiceProvider),
    rules: () => ref.read(mobileRulesProvider).position,
  );
});

class PositionDeclarationViewModel
    extends StateNotifier<PositionDeclarationState> {
  final PositionDeclarationRepository _repository;
  final LocationService _locationService;
  final ImagePicker _picker;

  /// Luật máy chủ cấp (mobile-rules `position`): số ảnh tối thiểu, danh sách văn phòng.
  final PositionRules Function() _rules;

  /// Vị trí trong bộ nhớ đệm chỉ được dùng thay GPS mới khi chưa quá tuổi này.
  static const _maxFallbackAge = Duration(minutes: 5);

  /// Đi xa hơn chừng này so với lúc lấy vị trí thì ảnh đã chụp không còn là ảnh ở chỗ đang đứng.
  static const _movedM = 200.0;

  /// Lúc đo toạ độ đang giữ trong state.
  DateTime? _locatedAt;

  /// Chỗ và lúc chụp của từng ảnh (theo đường dẫn) — giữ riêng, không mất khi lấy lại vị trí.
  final Map<String, ({double lat, double lng, double accuracy, DateTime at})> _photosAt = {};

  PositionDeclarationViewModel({
    required PositionDeclarationRepository repository,
    required LocationService locationService,
    PositionRules Function()? rules,
    ImagePicker? picker,
  })  : _repository = repository,
        _locationService = locationService,
        _picker = picker ?? ImagePicker(),
        _rules = rules ?? (() => const PositionRules()),
        super(const PositionDeclarationState()) {
    init();
  }

  Future<void> init() async {
    await Future.wait([
      loadReasons(),
      loadHistory(),
    ]);
  }

  /// Tải danh mục lý do đang bật (§2)
  Future<void> loadReasons({bool forceRefresh = false}) async {
    // Làm mới lúc mở màn không đụng `status`: lượt gửi trước có thể còn đang chạy, đổi status là nút gửi mở lại.
    if (!forceRefresh) state = state.copyWith(status: PositionDeclarationStatus.loading);
    try {
      final reasons =
          await _repository.getActiveReasons(forceRefresh: forceRefresh);
      // Lý do đang chọn đã bị tắt / xoá trên One ⇒ bỏ chọn, bắt chọn lại: không gửi lý do máy chủ sẽ từ chối, cũng không
      // tự đổi sang lý do khác sau lưng người dùng.
      final previous = state.selectedReason;
      // Tự chọn lý do đầu CHỈ ở lần tải đầu tiên; đã bỏ chọn thì chờ người dùng chọn.
      final selected = previous == null
          ? (state.reasons.isEmpty ? reasons.firstOrNull : null)
          : reasons.where((r) => r.id == previous.id).firstOrNull;
      state = state.copyWith(
        status: forceRefresh ? null : PositionDeclarationStatus.initial,
        reasons: reasons,
        selectedReason: selected,
        clearSelectedReason: selected == null,
        errorMessage: previous != null && selected == null
            ? 'Lý do «${previous.name}» không còn dùng. Vui lòng chọn lại lý do.'
            : null,
      );
    } catch (e) {
      state = state.copyWith(
        status: forceRefresh ? null : PositionDeclarationStatus.initial,
        errorMessage: 'Không thể tải danh mục lý do. Đang dùng dữ liệu sẵn có.',
      );
    }
  }

  /// Tải danh sách lịch sử các lượt khai báo vị trí lưu trong máy (§8)
  Future<void> loadHistory() async {
    state = state.copyWith(isLoadingHistory: true);
    try {
      final history = await _repository.getLocalDeclarations();
      state = state.copyWith(
        history: history,
        isLoadingHistory: false,
      );
    } catch (e) {
      state = state.copyWith(isLoadingHistory: false);
    }
  }

  /// Chọn lý do khai báo
  void selectReason(PositionReasonEntity reason) {
    // Đổi lý do ⇒ bỏ điểm bán đã chọn: nó thuộc về việc của lý do trước.
    state = state.copyWith(selectedReason: reason, clearOutlet: reason.id != state.selectedReason?.id);
  }

  /// Chọn điểm bán liên quan (`null` = bỏ chọn).
  void setOutlet(int? outletId) {
    state = state.copyWith(outletId: outletId, clearOutlet: outletId == null);
  }

  /// Điều kiện theo lý do còn thiếu, `null` = đủ. Máy chủ kiểm lại lúc nhận; kiểm ở đây để báo ngay, kể cả khi mất mạng.
  String? reasonProblem() {
    final reason = state.selectedReason;
    if (reason == null) return 'Hãy chọn một lý do trong danh mục.';
    if (reason.requiresOutlet && state.outletId == null) {
      return 'Lý do «${reason.name}» cần chọn điểm bán liên quan.';
    }
    if (reason.officeOnly && state.lat != null && state.lng != null) {
      final near = _rules().nearestOffice(state.lat!, state.lng!);
      if (near != null && near.gapM > 0) {
        return 'Lý do «${reason.name}» chỉ gửi được khi đang ở văn phòng. Gần nhất là ${near.office.name}, '
            'còn cách ${formatGap(near.gapM)}.';
      }
    }
    return null;
  }

  /// Khoảng cách tới mép vùng: `120 m`, `1,3 km`.
  static String formatGap(double meters) => meters >= 1000
      ? '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')} km'
      : '${meters.ceil()} m';

  static bool _isRecent(Position pos) => DateTime.now().difference(pos.timestamp).abs() <= _maxFallbackAge;

  /// Lấy vị trí GPS hiện tại của nhân viên
  Future<void> fetchCurrentLocation(BuildContext? context) async {
    // Bỏ toạ độ của lần mở trước: GPS hỏng thì phải chặn gửi, không gửi vị trí cũ.
    state = state.copyWith(isFetchingLocation: true, clearLocation: true);
    try {
      // Vị trí MỚI trước. Không được thì `checkAndGetLocation` lo xin quyền / nhắc bật GPS, nhưng nó có thể trả vị trí từ
      // hàng giờ trước ⇒ chỉ nhận bản còn mới; quá tuổi thì thử GPS thêm một lượt (vừa được cấp quyền), vẫn hỏng thì chặn.
      var pos = await _locationService.getFreshPosition();
      if (pos == null && context != null && context.mounted) {
        pos = await _locationService.checkAndGetLocation(context);
        if (pos != null && !_isRecent(pos)) {
          pos = await _locationService.getFreshPosition();
          // `checkAndGetLocation` còn chạy ngầm một lượt GPS sai số vừa — trong nhà lượt đó hay xong trước.
          final cached = LocationService.currentCachedPosition;
          if (pos == null && cached != null && _isRecent(cached)) pos = cached;
        }
      }

      if (pos != null) {
        _locatedAt = pos.timestamp;
        state = state.copyWith(
          lat: pos.latitude,
          lng: pos.longitude,
          accuracyM: pos.accuracy,
          isMockLocation: pos.isMocked,
          isFetchingLocation: false,
        );
      } else {
        state = state.copyWith(
          isFetchingLocation: false,
          errorMessage: 'Chưa lấy được vị trí GPS mới. Vui lòng bật định vị, ra chỗ thoáng rồi bấm lấy lại vị trí.',
        );
      }
    } catch (e) {
      state = state.copyWith(
        isFetchingLocation: false,
        errorMessage: 'Lỗi khi lấy vị trí: $e',
      );
    }
  }

  /// Toạ độ còn đúng chỗ đang đứng không — gọi ngay trước khi gửi, và ([force]) khi quay lại từ màn khác. Quá cũ thì đo lại; ảnh chụp ở
  /// chỗ khác thì bỏ. Trả `false` = chưa gửi được, đã báo lý do.
  Future<bool> ensureFreshLocation(BuildContext? context, {bool force = false}) async {
    final (address, at, oldLat, oldLng) = (state.address, _locatedAt, state.lat, state.lng);
    if (force || at == null || DateTime.now().difference(at).abs() > _maxFallbackAge) {
      await fetchCurrentLocation(context);
      if (!mounted) return false;
      // Đứng nguyên thì địa chỉ cũ còn đúng — mất mạng thì không tra lại được. Đã đi chỗ khác thì để trống, không gắn địa chỉ chỗ cũ.
      final (lat, lng) = (state.lat, state.lng);
      if (state.address == null && address != null && oldLat != null && oldLng != null && lat != null && lng != null &&
          haversineMeters(oldLat, oldLng, lat, lng) <= _movedM) {
        state = state.copyWith(address: address);
      }
    }
    if (state.lat == null || state.lng == null) return false;
    final today = state.photos.where((f) => !_takenOnOtherDay(f)).toList();
    final here = today.where((f) => !_takenElsewhere(f)).toList();
    if (here.length == state.photos.length) return true;

    state = state.copyWith(
      photos: here,
      errorMessage: today.length < state.photos.length
          ? 'Đã bỏ ảnh chụp từ hôm trước. Vui lòng chụp ảnh mới tại đây.'
          : 'Đã bỏ ảnh chụp ở chỗ khác vì vị trí đã thay đổi. Vui lòng kiểm tra lại vị trí và chụp ảnh tại đây.',
    );
    return false;
  }

  /// Ảnh [photo] còn lại từ lần khai bỏ dở của ngày khác (app sống qua đêm).
  bool _takenOnOtherDay(File photo) {
    final at = _photosAt[photo.path]?.at;
    return at != null && !DateUtils.isSameDay(at, DateTime.now());
  }

  /// Ảnh [photo] chụp ở chỗ khác chỗ đang đứng. Trừ sai số của cả hai lần đo: đứng yên mà GPS nhảy thì không phải đã đi.
  bool _takenElsewhere(File photo) {
    final (from, lat, lng) = (_photosAt[photo.path], state.lat, state.lng);
    if (from == null || lat == null || lng == null) return false;
    return haversineMeters(from.lat, from.lng, lat, lng) - from.accuracy - (state.accuracyM ?? 0) > _movedM;
  }

  /// Địa chỉ thẻ bản đồ vừa tra được cho toạ độ ([lat], [lng]) — chỉ nhận khi đó còn là toạ độ hiện tại: lượt tra của lần
  /// mở trước về muộn không được gắn địa chỉ (hay dựng lại toạ độ) cũ.
  void setResolvedAddress(double lat, double lng, String? address) {
    if (address == null || address.isEmpty || state.lat != lat || state.lng != lng) return;
    state = state.copyWith(address: address);
  }

  /// Xoá vị trí
  void clearLocation() {
    state = state.copyWith(clearLocation: true);
  }

  /// Chụp ảnh hiện trường: BẮT BUỘC CHỈ TỪ CAMERA (theo §3)
  /// Tự động nén và mã hoá JPEG để tránh lỗi định dạng HEIC của iOS
  Future<bool> takePhotoFromCamera() async {
    // Chưa có vị trí thì watermark tự lấy vị trí cũ trong máy ⇒ ảnh in toạ độ khác với khai báo.
    if (state.lat == null || state.lng == null) {
      state = state.copyWith(
        errorMessage: 'Chưa có vị trí GPS. Vui lòng chờ lấy xong vị trí rồi chụp ảnh.',
      );
      return false;
    }

    if (state.photos.length >= 10) {
      state = state.copyWith(
        errorMessage: 'Mỗi lượt khai báo gửi kèm tối đa 10 ảnh.',
      );
      return false;
    }

    final (shotLat, shotLng, shotAccuracy) = (state.lat!, state.lng!, state.accuracyM ?? 0);
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
        maxWidth: 1920,
        maxHeight: 1920,
      );

      if (picked != null) {
        final file = File(picked.path);
        final watermarked = await PhotoWatermarkHelper.addWatermark(
          imageFile: file,
          timestamp: DateTime.now(),
          latitude: shotLat,
          longitude: shotLng,
          accuracy: shotAccuracy,
          locationName: (state.address != null && state.address!.isNotEmpty)
              ? state.address!
              : 'Khai báo vị trí',
        );
        // Ảnh gốc máy ảnh đã có bản gắn watermark ⇒ bỏ ngay, không để lượt quét dọn (#24407).
        await PhotoTempFiles.deleteUnlessSame(file, watermarked);
        _photosAt[watermarked.path] = (lat: shotLat, lng: shotLng, accuracy: shotAccuracy, at: DateTime.now());
        final updatedPhotos = List<File>.from(state.photos)..add(watermarked);
        state = state.copyWith(
          photos: updatedPhotos,
          errorMessage: null,
        );
        return true;
      }
    } catch (e) {
      state = state.copyWith(
        errorMessage: 'Không thể mở máy ảnh hoặc chụp ảnh: $e',
      );
    }
    return false;
  }

  /// Xoá ảnh đã chụp
  void removePhoto(int index) {
    if (index >= 0 && index < state.photos.length) {
      final updatedPhotos = List<File>.from(state.photos)..removeAt(index);
      state = state.copyWith(photos: updatedPhotos);
    }
  }

  /// Cập nhật địa chỉ thủ công nếu cần
  void updateAddress(String address) {
    state = state.copyWith(address: address);
  }

  String get _photoRequiredMessage =>
      'Vui lòng chụp ít nhất ${_rules().minPhotos} ảnh chứng minh trước khi gửi khai báo.';

  /// Báo lỗi khi người dùng chưa chụp đủ ảnh chứng minh
  void setPhotoRequiredError() {
    state = state.copyWith(
      errorMessage: _photoRequiredMessage,
    );
  }

  /// Gửi khai báo vị trí (§4)
  Future<(bool success, String? message)> submitDeclaration({
    String? note,
  }) async {
    final problem = reasonProblem();
    if (problem != null) {
      final msg = problem;
      state = state.copyWith(errorMessage: msg);
      return (false, msg);
    }

    if (state.lat == null || state.lng == null) {
      const msg = 'Vui lòng xác định vị trí GPS trước khi gửi khai báo.';
      state = state.copyWith(errorMessage: msg);
      return (false, msg);
    }

    if (state.photos.length < _rules().minPhotos) {
      final msg = _photoRequiredMessage;
      state = state.copyWith(errorMessage: msg);
      return (false, msg);
    }

    state = state.copyWith(
      status: PositionDeclarationStatus.submitting,
      errorMessage: null,
      successMessage: null,
    );

    // Sinh UUID v4 duy nhất một lần lúc bấm (§4.3)
    final clientUuid = const Uuid().v4();
    final now = DateTime.now();
    final clientTimeIso = now.toIso8601String();

    final declaration = PositionDeclarationEntity(
      clientUuid: clientUuid,
      reasonId: state.selectedReason!.id,
      reasonCode: state.selectedReason!.code,
      reasonName: state.selectedReason!.name,
      reasonColor: state.selectedReason!.color,
      outletId: state.selectedReason!.requiresOutlet ? state.outletId : null,
      lat: state.lat!,
      lng: state.lng!,
      accuracyM: state.accuracyM,
      address: state.address,
      isMockLocation: state.isMockLocation,
      note: note?.trim().isNotEmpty == true ? note!.trim() : null,
      localPhotoPaths: state.photos.map((f) => f.path).toList(),
      clientTime: clientTimeIso,
      createdAtMs: now.millisecondsSinceEpoch,
      syncStatus: 'pending',
    );

    try {
      final result = await _repository.submitDeclaration(declaration);
      await loadHistory();

      if (result.isSynced) {
        final successMsg = 'Khai báo vị trí thành công lúc ${result.declaredAt ?? "vừa xong"}!';
        state = state.copyWith(
          status: PositionDeclarationStatus.success,
          successMessage: successMsg,
          lastSubmitted: result,
          photos: [], // Reset form
          clearOutlet: true,
          clearSelectedReason: false,
        );
        return (true, successMsg);
      } else {
        // Đã lưu ngoại tuyến trên máy
        const offlineMsg = 'Đã lưu khai báo trên máy. Dữ liệu sẽ tự động gửi khi có mạng trở lại.';
        state = state.copyWith(
          status: PositionDeclarationStatus.success,
          successMessage: offlineMsg,
          lastSubmitted: result,
          photos: [], // Reset form
          clearOutlet: true,
        );
        return (true, offlineMsg);
      }
    } on DioException catch (dioErr) {
      final msg = _extractDioErrorMessage(dioErr);
      state = state.copyWith(
        status: PositionDeclarationStatus.error,
        errorMessage: msg,
      );
      await loadHistory();
      return (false, msg);
    } catch (e) {
      final msg = StringUtils.formatUserFriendlyError(e);
      state = state.copyWith(
        status: PositionDeclarationStatus.error,
        errorMessage: msg,
      );
      await loadHistory();
      return (false, msg);
    }
  }

  /// Đổi lý do và gửi lại bản ghi lỗi (khi gặp 422: Lý do đã ngừng sử dụng theo §5.3)
  Future<(bool success, String? message)> retryDeclarationWithNewReason(
    PositionDeclarationEntity failedDeclaration,
    PositionReasonEntity newReason,
  ) async {
    final updated = failedDeclaration.copyWith(
      reasonId: newReason.id,
      reasonCode: newReason.code,
      reasonName: newReason.name,
      reasonColor: newReason.color,
      syncStatus: 'pending',
      syncError: null,
    );

    try {
      final result = await _repository.submitDeclaration(updated);
      await loadHistory();
      if (result.isSynced) {
        return (true, 'Đã cập nhật lý do và gửi thành công!');
      } else {
        return (true, 'Đã cập nhật lý do và lưu trên máy, sẽ tự động gửi khi có mạng.');
      }
    } catch (e) {
      await loadHistory();
      return (false, 'Không thể gửi lại: ${StringUtils.formatUserFriendlyError(e)}');
    }
  }

  void clearMessage() {
    state = state.copyWith(errorMessage: null, successMessage: null);
  }

  String _extractDioErrorMessage(DioException dioErr) {
    if (dioErr.error is AppException) {
      return (dioErr.error as AppException).userMessage;
    }
    if (dioErr.response?.data is Map<String, dynamic>) {
      final data = dioErr.response!.data as Map<String, dynamic>;
      final msg = data['message']?.toString().trim();
      final code = data['code'] ?? data['error_code'];
      final errId = data['errorId'] ?? data['incident_id'];
      final resolvedCode = errId ?? code ?? (dioErr.response?.statusCode != null ? 'HTTP-${dioErr.response!.statusCode}' : null);
      if (msg != null && msg.isNotEmpty) {
        if (resolvedCode != null) {
          return '$msg (Mã lỗi: $resolvedCode)';
        }
        return msg;
      }
    }
    return StringUtils.formatUserFriendlyError(dioErr);
  }
}
