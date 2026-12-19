import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/services/location_service.dart';
import '../../data/datasources/employee_tracking_api_service.dart';
import '../../data/datasources/employee_tracking_local_storage.dart';
import '../../data/models/location_pending_request_model.dart';
import '../../data/models/location_ping_point_model.dart';
import '../../domain/entities/employee_tracking_state.dart';

final employeeTrackingLocalStorageProvider = Provider<EmployeeTrackingLocalStorage>((ref) {
  return EmployeeTrackingLocalStorage();
});

final employeeTrackingProvider =
    StateNotifierProvider<EmployeeTrackingNotifier, EmployeeTrackingState>((ref) {
  final apiService = ref.watch(employeeTrackingApiServiceProvider);
  final storage = ref.watch(employeeTrackingLocalStorageProvider);

  final notifier = EmployeeTrackingNotifier(
    apiService: apiService,
    storage: storage,
  );
  return notifier;
});

class EmployeeTrackingNotifier extends StateNotifier<EmployeeTrackingState>
    with WidgetsBindingObserver {
  final EmployeeTrackingApiService _apiService;
  final EmployeeTrackingLocalStorage _storage;

  Timer? _periodicTimer;
  StreamSubscription<Position>? _positionStreamSubscription;
  bool _isDisposed = false;
  int _lastHandledRequestId = -1;
  Position? _lastKnownPosition;

  /// Đã qua [startService] (người dùng đã đồng ý điều khoản) — trước mốc này KHÔNG được tự bật gửi vị trí.
  bool _serviceStarted = false;

  /// Đọc quyền vị trí của hệ điều hành — tách ra để test thay được (mặc định Geolocator).
  final Future<LocationPermission> Function() _checkPermission;

  EmployeeTrackingNotifier({
    required EmployeeTrackingApiService apiService,
    required EmployeeTrackingLocalStorage storage,
    Future<LocationPermission> Function()? checkPermission,
  })  : // ignore: prefer_initializing_formals
        // ignore: prefer_initializing_formals
        _apiService = apiService,
        // ignore: prefer_initializing_formals
        _storage = storage,
        _checkPermission = checkPermission ?? Geolocator.checkPermission,
        super(const EmployeeTrackingState()) {
    WidgetsBinding.instance.addObserver(this);
  }

  /// Khởi động dịch vụ theo dõi vị trí khi người dùng đăng nhập / mở app
  Future<void> startService() async {
    if (_isDisposed) return;
    _serviceStarted = true;

    // 1. Kiểm tra quyền vị trí (§0: Không có quyền thì tắt tính năng, không chặn app)
    await _checkPermissionStatus();

    // 2. Tải số lượng điểm chờ trong hàng đợi offline
    final pendingCount = await _storage.getPendingCount();
    state = state.copyWith(pendingPointsCount: pendingCount);

    // 3. Hỏi trạng thái từ server & kiểm tra lệnh chờ (§3: GET /dms/locations/pending)
    await refreshPendingRequest();

    // 4. Bắt đầu dịch vụ theo dõi vị trí nền & hẹn giờ gửi (§0 & §2)
    _startOrRestartTracking();
  }

  @override
  // ignore: avoid_renaming_method_parameters
  void didChangeAppLifecycleState(AppLifecycleState lifecycleState) {
    if (_isDisposed) return;

    switch (lifecycleState) {
      case AppLifecycleState.resumed:
        // App mở lại foreground -> đọc lại quyền, đảm bảo tracking vẫn chạy và kiểm tra lệnh chờ
        _onResumed();
        break;

      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        // App chuyển nền (ấn Home, khoá màn hình, chuyển app khác):
        // KHÔNG DỪNG TRACKING!
        // Duy trì chạy nền qua Foreground Service / Background Location và gửi GPS định kỳ bình thường.
        debugPrint('[EmployeeTracking] App ở trạng thái nền (${lifecycleState.name}) - Duy trì gửi GPS định kỳ');
        break;

      case AppLifecycleState.detached:
        // App bị kill hoàn toàn (thoát ứng dụng):
        // Cố gắng gửi 1 điểm cuối cùng source=app_exit và dừng dịch vụ
        debugPrint('[EmployeeTracking] App bị đóng (detached) - Gửi điểm cuối và dừng dịch vụ');
        _sendAppExitPoint();
        _stopTracking();
        break;
    }
  }

  /// App quay lại foreground — kể cả ngay sau hộp thoại xin quyền của hệ điều hành (iOS/Android đều đưa app
  /// qua inactive/paused rồi resumed).
  ///
  /// 🔴 Đọc LẠI quyền vị trí ở đây: quyền chỉ đọc một lần lúc [startService] thì máy mở app khi chưa có quyền
  /// (iOS "Hỏi lần sau" / "Cho phép một lần") sẽ không gửi GPS định kỳ suốt phiên, dù sau đó luồng check-in
  /// xin được quyền — đo prod 02/12/2026: 6/32 máy iPhone check-in có toạ độ mà 0 điểm `dms_location_ping`.
  Future<void> _onResumed() async {
    if (_serviceStarted) {
      final wasSharing = state.isSharing;
      await _checkPermissionStatus();
      if (_isDisposed) return;
      // Vừa được cấp quyền ⇒ bật; vừa bị thu quyền ⇒ [_startOrRestartTracking] tự dừng vì không còn isSharing.
      if (state.isSharing != wasSharing ||
          _periodicTimer == null ||
          _positionStreamSubscription == null) {
        _startOrRestartTracking();
      }
    }
    refreshPendingRequest();
  }

  /// Cấu hình cài đặt vị trí nền cho Android (Foreground Service) và iOS
  LocationSettings _buildLocationSettings(int intervalSec) {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
        forceLocationManager: false,
        intervalDuration: Duration(seconds: intervalSec),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'VTHM Đồng hành - Chia sẻ vị trí',
          notificationText: 'Ứng dụng đang duy trì cập nhật vị trí công tác',
          enableWakeLock: true,
          setOngoing: true,
        ),
      );
    } else if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.high,
        activityType: ActivityType.other,
        distanceFilter: 0,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
        allowBackgroundLocationUpdates: true,
      );
    } else {
      return const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
      );
    }
  }

  /// Khởi chạy Stream vị trí nền kèm Foreground Service để giữ tiến trình sống trong nền
  void _startLocationStream(int intervalSec) {
    _positionStreamSubscription?.cancel();

    try {
      final locationSettings = _buildLocationSettings(intervalSec);
      _positionStreamSubscription = Geolocator.getPositionStream(
        locationSettings: locationSettings,
      ).listen(
        (Position position) {
          _lastKnownPosition = position;
          LocationService.updateCachedPosition(position);
        },
        onError: (e) {
          debugPrint('[EmployeeTracking] Lỗi stream vị trí nền: $e');
          // Luồng hỏng lúc app Ở NỀN (Android 14+ từ chối mở dịch vụ vị trí nền — prod 17/12/2026) thì bỏ hẳn: giữ lại thì
          // [_onResumed] tưởng luồng còn sống, không khởi động lại ⇒ mất GPS định kỳ cả phiên. App đang mở (lỗi tạm như tắt/bật
          // GPS) thì giữ luồng — không có gì khởi động lại khi app vẫn ở trước. Huỷ luồng chết có thể ném «No active stream to
          // cancel» — nuốt.
          final lc = WidgetsBinding.instance.lifecycleState;
          if (lc == null || lc == AppLifecycleState.resumed) return; // null = vừa khởi động, app đang mở
          final dead = _positionStreamSubscription;
          _positionStreamSubscription = null;
          dead?.cancel().catchError((_) {});
        },
      );
    } catch (e) {
      debugPrint('[EmployeeTracking] Không thể khởi động stream vị trí: $e');
    }
  }

  /// Bắt đầu hoặc khởi động lại tiến trình gửi vị trí định kỳ (foreground + background)
  void _startOrRestartTracking() {
    _stopTracking();

    if (!state.isSharing) {
      return;
    }

    final intervalSec = state.nextIntervalSec > 0 ? state.nextIntervalSec : 180;
    debugPrint('[EmployeeTracking] Bắt đầu theo dõi vị trí (chu kỳ $intervalSec giây, hỗ trợ chạy nền)');

    // 1. Khởi chạy vị trí nền với Foreground Service
    _startLocationStream(intervalSec);

    // 2. Hẹn giờ gửi vị trí định kỳ
    _periodicTimer = Timer.periodic(Duration(seconds: intervalSec), (timer) {
      _onPeriodicTick();
    });
  }

  void _stopTracking() {
    _periodicTimer?.cancel();
    _periodicTimer = null;
    _positionStreamSubscription?.cancel();
    _positionStreamSubscription = null;
  }

  /// Đang hẹn giờ gửi vị trí định kỳ.
  @visibleForTesting
  bool get isTrackingActive => _periodicTimer != null;

  void _startOrRestartPeriodicTimer() {
    _startOrRestartTracking();
  }

  void _stopPeriodicTimer() {
    _stopTracking();
  }

  /// Xử lý mỗi nhịp hẹn giờ foreground (source: 'auto')
  Future<void> _onPeriodicTick() async {
    if (!state.isSharing || state.isPinging) return;

    try {
      final pos = await _getCurrentPosition();
      if (pos == null) return;
      _lastKnownPosition = pos;

      // Đo mới hỏng ⇒ [_getCurrentPosition] trả vị trí LƯU SẴN: bỏ nhịp định kỳ này, không gửi toạ độ cũ như vị trí hiện tại.
      final point = pointFromPosition(pos, source: 'auto', fromCache: _lastFixFromCache);
      if (point == null) {
        debugPrint('[EmployeeTracking] Không đo được GPS mới (chỉ còn vị trí lưu sẵn) — bỏ nhịp gửi định kỳ');
        return;
      }

      // Đưa vào hàng đợi và gửi bù (kèm các điểm offline trước đó nếu có)
      // Đã huỷ (đăng xuất / đổi tài khoản) trong lúc chờ GPS ⇒ không ghi điểm vào hàng đợi của người đang đăng nhập.
      if (_isDisposed) return;
      await _storage.enqueuePoint(point);
      await _flushQueue();
    } catch (e) {
      debugPrint('[EmployeeTracking] Lỗi tick định kỳ: $e');
    }
  }

  /// Gửi MỘT điểm cuối khi app chuyển nền hoặc thoát (source: 'app_exit')
  Future<void> _sendAppExitPoint() async {
    if (state.isPermissionForbidden || state.isFeatureBlockedByRule) return;

    try {
      Position? pos;
      var fromCache = false;
      try {
        // Cố gắng đo nhanh với timeout 2.5s, nếu không kịp dùng tọa độ gần nhất
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(milliseconds: 2500),
          ),
        );
      } catch (_) {
        pos = _lastKnownPosition ?? LocationService.currentCachedPosition;
        fromCache = true;
      }

      if (pos == null) return;

      final point = pointFromPosition(pos, source: 'app_exit', fromCache: fromCache)!;

      // Đưa vào hàng đợi
      // Đã huỷ (đăng xuất / đổi tài khoản) trong lúc chờ GPS ⇒ không ghi điểm vào hàng đợi của người đang đăng nhập.
      if (_isDisposed) return;
      await _storage.enqueuePoint(point);

      // Cố gắng gửi ngay trong vòng đời còn lại
      final batch = await _storage.getPendingBatch(limit: 200);
      if (batch.isNotEmpty) {
        final res = await _apiService.pingLocations(batch);
        if (res.success) {
          await _storage.removeByClientUuids(batch.map((p) => p.clientUuid));
        }
      }
    } catch (e) {
      debugPrint('[EmployeeTracking] Lỗi gửi điểm app_exit: $e');
      // Điểm đã lưu trong storage, sẽ tự động gửi bù ở lần mở app kế tiếp
    }
  }

  /// Gửi toàn bộ điểm trong hàng đợi (tối đa 200 điểm/lượt)
  Future<void> _flushQueue() async {
    if (state.isPinging) return;

    final batch = await _storage.getPendingBatch(limit: 200);
    if (batch.isEmpty) return;

    state = state.copyWith(isPinging: true);

    try {
      final res = await _apiService.pingLocations(batch);

      // Cập nhật số điểm đã dọn khỏi hàng đợi
      final sentUuids = batch.map((p) => p.clientUuid).toList();
      await _storage.removeByClientUuids(sentUuids);

      final remainingCount = await _storage.getPendingCount();

      // Cập nhật nhịp gửi kế tiếp từ server nếu thay đổi
      final hasIntervalChanged = res.nextIntervalSec != state.nextIntervalSec;

      state = state.copyWith(
        isPinging: false,
        lastPingTime: DateTime.now(),
        lastPingSuccess: true,
        pendingPointsCount: remainingCount,
        nextIntervalSec: res.nextIntervalSec,
      );

      // Nếu admin đổi nhịp gửi (ví dụ 180 -> 300) -> cập nhật lại Timer ngay
      if (hasIntervalChanged) {
        _startOrRestartPeriodicTimer();
      }

      // Kiểm tra có lệnh xin vị trí đang chờ trong phản hồi ping không (§2 & §3)
      if (res.pendingRequest != null) {
        await handlePendingRequest(res.pendingRequest!);
      }
    } on LocationTrackingDisabledException catch (e) {
      // 422 LOCATION_RULE: Server tắt tính năng -> Ngừng gửi, không retry
      debugPrint('[EmployeeTracking] Server tắt tính năng vị trí: $e');
      _stopPeriodicTimer();
      state = state.copyWith(
        isPinging: false,
        isFeatureBlockedByRule: true,
        lastError: e.toString(),
      );
    } on LocationPermissionDeniedException catch (e) {
      // 403: Thiếu quyền -> Tắt hẳn tính năng trên máy đó
      debugPrint('[EmployeeTracking] Thiếu quyền 403: $e');
      _stopPeriodicTimer();
      state = state.copyWith(
        isPinging: false,
        isPermissionForbidden: true,
        lastError: e.toString(),
      );
    } on LocationValidationException catch (e) {
      // 422 VALIDATION_ERROR: Lỗi dữ liệu lập trình -> Xoá các điểm lỗi khỏi queue để không kẹt vòng lặp
      debugPrint('[EmployeeTracking] Lỗi validation 422: $e');
      await _storage.removeByClientUuids(batch.map((p) => p.clientUuid));
      final remainingCount = await _storage.getPendingCount();
      state = state.copyWith(
        isPinging: false,
        pendingPointsCount: remainingCount,
        lastError: e.toString(),
      );
    } catch (e) {
      debugPrint('[EmployeeTracking] Lỗi gửi vị trí (ngoại tuyến / mạng): $e');
      state = state.copyWith(
        isPinging: false,
        lastPingSuccess: false,
        lastError: e.toString(),
      );
    }
  }

  /// Hỏi trạng thái server & kiểm tra lệnh "Xin vị trí ngay" (§3: GET /dms/locations/pending)
  Future<void> refreshPendingRequest() async {
    try {
      final res = await _apiService.getPendingRequest();

      final hasIntervalChanged = res.nextIntervalSec != state.nextIntervalSec;
      final wasSharing = state.isSharing;

      state = state.copyWith(
        isEnabledByServer: res.enabled,
        nextIntervalSec: res.nextIntervalSec,
        activePendingRequest: res.pendingRequest,
        isFeatureBlockedByRule: !res.enabled,
        // Máy chủ trả lời bình thường ⇒ không còn bị chặn quyền (403 trước đó đã được gỡ) — cờ này không tự hết trong phiên.
        isPermissionForbidden: false,
      );

      // Bật lại / tắt khi máy chủ đổi trạng thái — trước chỉ khởi động lại khi đổi nhịp gửi, nên bị chặn (422 / 403) rồi
      // máy chủ mở lại thì không gửi GPS tới lần app quay lại foreground kế tiếp (#26462).
      if (hasIntervalChanged || (_serviceStarted && state.isSharing != wasSharing)) {
        _startOrRestartPeriodicTimer();
      }

      if (res.pendingRequest != null) {
        await handlePendingRequest(res.pendingRequest!);
      }
    } on LocationPermissionDeniedException {
      state = state.copyWith(isPermissionForbidden: true);
      _stopPeriodicTimer();
    } catch (e) {
      debugPrint('[EmployeeTracking] Lỗi kiểm tra pending: $e');
    }
  }

  /// Xử lý lệnh "Xin vị trí ngay": lấy GPS một lần rồi gửi `source: requested` (§3 — bỏ bước thông báo, chốt 05/11/2026)
  Future<void> handlePendingRequest(LocationPendingRequestModel request) async {
    // Tránh xử lý trùng lặp cùng 1 request_id
    if (_lastHandledRequestId == request.id && !request.isOpen) {
      return;
    }

    // 🔴 Quá expires_at thì ĐỪNG gửi nữa (§3)
    if (request.isExpired()) {
      debugPrint('[EmployeeTracking] Lệnh #${request.id} đã quá hạn (${request.expiresAt}), bỏ qua.');
      state = state.copyWith(clearActivePendingRequest: true);
      return;
    }

    _lastHandledRequestId = request.id;
    state = state.copyWith(activePendingRequest: request);

    // Không hiện thông báo cho nhân viên — app trả vị trí lặng lẽ (chủ hệ thống chốt 05/11/2026).

    // =========================================================================
    // BƯỚC 1: Lấy GPS một lần
    // =========================================================================
    Position? pos = await _getCurrentPosition();
    if (pos == null) {
      debugPrint('[EmployeeTracking] Không thể lấy GPS để trả lời lệnh #${request.id}');
      return;
    }
    _lastKnownPosition = pos;

    // =========================================================================
    // BƯỚC 2: POST /dms/locations/ping với source: "requested" và request_id
    // =========================================================================
    final point = pointFromPosition(pos, source: 'requested', requestId: request.id, fromCache: _lastFixFromCache)!;

    try {
      final res = await _apiService.pingLocations([point]);
      if (res.success) {
        debugPrint('[EmployeeTracking] Đã trả lời lệnh #${request.id} thành công');
        state = state.copyWith(
          clearActivePendingRequest: true,
          lastPingTime: DateTime.now(),
          lastPingSuccess: true,
        );
      }
    } catch (e) {
      debugPrint('[EmployeeTracking] Lỗi gửi trả lời requested ping: $e');
      // Nếu mất mạng, lưu vào queue kèm request_id
      // Đã huỷ (đăng xuất / đổi tài khoản) trong lúc chờ GPS ⇒ không ghi điểm vào hàng đợi của người đang đăng nhập.
      if (_isDisposed) return;
      await _storage.enqueuePoint(point);
    }
  }

  /// Tiếp nhận sự kiện Realtime từ Centrifugo: `dms.location.request` (§3.1)
  /// payload: `{request_id, expires_at, requested_by, reason}`
  Future<void> handleCentrifugoEvent(Map<String, dynamic> payload) async {
    try {
      final req = LocationPendingRequestModel(
        id: payload['request_id'] as int? ?? payload['id'] as int? ?? 0,
        requestedBy: payload['requested_by'] as String? ?? 'Quản lý',
        requestedAt: payload['requested_at'] as String? ?? DateTime.now().toIso8601String(),
        expiresAt: payload['expires_at'] as String? ?? '',
        status: 'delivered',
        statusLabel: 'Yêu cầu trực tiếp',
        isOpen: true,
        reason: payload['reason'] as String?,
      );
      await handlePendingRequest(req);
    } catch (e) {
      debugPrint('[EmployeeTracking] Lỗi xử lý Centrifugo event: $e');
    }
  }

  /// Kiểm tra trạng thái quyền vị trí
  Future<void> _checkPermissionStatus() async {
    try {
      final perm = await _checkPermission();
      if (_isDisposed) return;
      final isGranted = perm == LocationPermission.always ||
          perm == LocationPermission.whileInUse;
      state = state.copyWith(isPermissionGranted: isGranted);
    } catch (_) {}
  }

  /// Yêu cầu người dùng cấp quyền vị trí tường minh (§0 & §7)
  Future<bool> requestPermission() async {
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      final isGranted = perm == LocationPermission.always ||
          perm == LocationPermission.whileInUse;
      state = state.copyWith(isPermissionGranted: isGranted);

      if (isGranted) {
        _startOrRestartPeriodicTimer();
      }
      return isGranted;
    } catch (_) {
      return false;
    }
  }

  /// Lần đo gần nhất của [_getCurrentPosition] là vị trí LƯU SẴN (đo mới hỏng / dịch vụ vị trí tắt), không phải đo mới.
  bool _lastFixFromCache = false;

  /// Dựng điểm gửi từ [pos] (rà soát 24/11/2026). Vị trí ĐO MỚI ⇒ `client_time` = bây giờ (như trước). Vị trí LƯU SẴN
  /// ([fromCache]) ⇒ điểm định kỳ `auto` bỏ nhịp (`null` — gửi lại toạ độ cũ chỉ vẽ "đứng yên" giả); `app_exit` / `requested`
  /// vẫn gửi với `client_time` = lúc đo (`pos.timestamp`), không đóng dấu giờ mới lên toạ độ cũ.
  /// KHÔNG so giờ đo với đồng hồ máy để phán "cũ": giờ GPS và đồng hồ máy lệch nhau (máy để giờ tay nhanh hơn) thì mọi điểm
  /// đều bị coi là cũ (review 1135353).
  @visibleForTesting
  static LocationPingPointModel? pointFromPosition(
    Position pos, {
    required String source,
    int? requestId,
    DateTime? now,
    bool fromCache = false,
  }) {
    final at = now ?? DateTime.now();
    if (fromCache && source == 'auto') return null;
    // geolocator trả giờ UTC — đổi về giờ máy cho cùng dạng `client_time` cũ (không hậu tố Z); giờ đo lệch VỀ SAU đồng hồ
    // máy thì lấy giờ máy, không gửi điểm "ở tương lai".
    var measuredAt = fromCache ? pos.timestamp.toLocal() : at;
    if (measuredAt.isAfter(at)) measuredAt = at;
    return LocationPingPointModel.create(
      lat: pos.latitude,
      lng: pos.longitude,
      accuracyM: pos.accuracy,
      isMockLocation: pos.isMocked,
      source: source,
      requestId: requestId,
      appVersion: AppConstants.appVersion,
      measuredAt: measuredAt,
    );
  }

  /// Đo GPS hiện tại an toàn, tối ưu cho cả foreground và background
  Future<Position?> _getCurrentPosition() async {
    try {
      // 1. Nếu toạ độ từ stream nền còn tươi mới (< 60s), ưu tiên dùng ngay để không delay
      if (_lastKnownPosition != null) {
        final age = DateTime.now().difference(_lastKnownPosition!.timestamp);
        if (age.inSeconds < 60) {
          _lastFixFromCache = false;
          return _lastKnownPosition;
        }
      }

      final isServiceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!isServiceEnabled) {
        _lastFixFromCache = true;
        return _lastKnownPosition ?? LocationService.currentCachedPosition;
      }

      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        return null;
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      _lastKnownPosition = pos;
      LocationService.updateCachedPosition(pos);
      _lastFixFromCache = false;
      return pos;
    } catch (e) {
      debugPrint('[EmployeeTracking] Đo GPS thất bại: $e');
      _lastFixFromCache = true;
      return _lastKnownPosition ?? LocationService.currentCachedPosition;
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _stopTracking();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
