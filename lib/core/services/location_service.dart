import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import '../location/location_provider.dart';
import '../utils/system_clock.dart';
import '../localization/language_provider.dart';
import '../router/app_router.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../widgets/location_dialog.dart';

final locationServiceProvider = Provider<LocationService>((ref) {
  return LocationService(ref);
});

class LocationService {
  final Ref _ref;
  StreamSubscription<ServiceStatus>? _serviceStatusSubscription;
  static Position? _cachedPosition;

  static Position? get currentCachedPosition => _cachedPosition;

  static void updateCachedPosition(Position pos) {
    _cachedPosition = pos;
  }

  LocationService(this._ref);

  /// Lượt lấy vị trí mới đang chạy — nhiều nơi cùng gọi (Tuyến tính khoảng cách + chấm công + check-in khi quay về
  /// app) thì dùng chung một lượt GPS thay vì bật GPS độ chính xác cao song song.
  Future<Position?>? _freshInflight;
  bool _backgroundRefreshing = false;

  /// Lượt lấy MỚI gần nhất ([getFreshPosition]) và mốc lấy theo đồng hồ ĐƠN ĐIỆU của máy — KHÔNG phải [_cachedPosition]
  /// (bản đó có thể là "vị trí đã biết gần nhất" của hệ thống từ hàng giờ trước, do [checkAndGetLocation] nạp). Mốc
  /// không dùng giờ tường: chỉnh lùi đồng hồ máy (đúng trò chống gian lận lệch giờ đang canh) sẽ làm vị trí cũ "mới" mãi.
  /// Đồng hồ đơn điệu có thể ĐỨNG khi máy ngủ sâu tới khi [SystemClock] neo lại lúc mở app ⇒ xét TUỔI theo CẢ HAI đồng hồ
  /// (đơn điệu + `timestamp` của fix): qua mặt phải vừa cho máy ngủ vừa chỉnh lùi giờ, và server vẫn tự kiểm vùng.
  Position? _lastFreshPosition;
  int? _lastFreshAtMonoMs;

  /// Lấy vị trí MỚI từ GPS — KHÁC [checkAndGetLocation] (trả ngay bản cache, có thể từ hàng giờ trước). Không bật hộp
  /// thoại nào: chưa cấp quyền / tắt GPS / quá [timeLimit] ⇒ `null`, người gọi tự quyết dùng gì thay. Lấy được thì cập
  /// nhật luôn cache cho các màn khác. Đang có lượt chạy thì trả chung lượt đó ([timeLimit] của lượt đầu).
  Future<Position?> getFreshPosition({Duration timeLimit = const Duration(seconds: 8)}) {
    final inflight = _freshInflight;
    if (inflight != null) return inflight;
    final fresh = _fetchFreshPosition(timeLimit);
    _freshInflight = fresh;
    unawaited(fresh.whenComplete(() {
      if (identical(_freshInflight, fresh)) _freshInflight = null;
    }));
    return fresh;
  }

  /// Vị trí cho thao tác cần GPS "đủ mới" (bấm Chấm công): lượt lấy MỚI gần nhất chưa quá [maxAge] và sai số ≤
  /// [maxAccuracyM] thì trả ngay — khỏi chờ GPS bắt lại (1–4 giây, phần lớn thời gian chờ sau khi bấm nút); không thì
  /// như [getFreshPosition]. [maxAge] bằng 0 ⇒ luôn lấy mới. Ngưỡng do server cấp (`config.gps`, tham số
  /// `app_punch_gps_reuse_*`), không hardcode ở đây.
  Future<Position?> getRecentOrFreshPosition({
    required Duration maxAge,
    required double maxAccuracyM,
    Duration timeLimit = const Duration(seconds: 8),
  }) {
    // Đang có lượt lấy mới chạy dở (màn vừa mở) ⇒ chờ nó: sắp có vị trí mới hơn bản đang giữ.
    final inflight = _freshInflight;
    if (inflight != null) return inflight;
    final last = _lastFreshPosition;
    final at = _lastFreshAtMonoMs;
    if (last != null &&
        at != null &&
        maxAge > Duration.zero &&
        SystemClock.nowMonotonicMs - at <= maxAge.inMilliseconds &&
        // Hệ điều hành có thể trả ngay một fix sẵn có (iOS) — tuổi của chính fix đó cũng phải trong hạn.
        DateTime.now().difference(last.timestamp).abs() <= maxAge &&
        // accuracy 0 = máy KHÔNG BIẾT sai số (Android không có hasAccuracy, nhiều nguồn giả lập) — không phải "tuyệt đối".
        last.accuracy > 0 &&
        last.accuracy <= maxAccuracyM) {
      return Future.value(last);
    }
    return getFreshPosition(timeLimit: timeLimit);
  }

  /// Máy có quyền vị trí nhưng chỉ cấp vị trí GẦN ĐÚNG (Android 12+/iOS 14+ tắt «Vị trí chính xác») ⇒ toạ độ bị làm
  /// mờ theo ô lưới, lệch 1–3 km (sai số báo về 2.000 m) — người đứng tại điểm bán vẫn luôn "cách xa" và GPS mới cũng
  /// không cứu được. Gọi ở chỗ sắp báo "cách xa": đúng ca đó thì thay bằng hộp thoại dẫn tới Cài đặt và trả `true`.
  Future<bool> isReducedAccuracy() async {
    if (kIsWeb) return false;
    try {
      return await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.reduced;
    } catch (_) {
      return false;
    }
  }

  /// Như [isReducedAccuracy], đúng ca thì hiện hộp thoại «Chưa bật vị trí chính xác» (nút mở Cài đặt ứng dụng).
  Future<bool> warnIfReducedAccuracy(BuildContext context) async {
    if (!await isReducedAccuracy()) return false;
    if (context.mounted) {
      await LocationPermissionDialog.show(
        context,
        type: LocationDialogType.reducedAccuracy,
        strings: _ref.read(stringsProvider),
        onPrimaryAction: () => Geolocator.openAppSettings(),
      );
    }
    return true;
  }

  Future<Position?> _fetchFreshPosition(Duration timeLimit) async {
    if (kIsWeb) return null;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) return null;
      final position = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(accuracy: LocationAccuracy.high, timeLimit: timeLimit),
      );
      _cachedPosition = position;
      _lastFreshPosition = position;
      _lastFreshAtMonoMs = SystemClock.nowMonotonicMs;
      // Cập nhật trạng thái GPS của app như các nhánh khác — lỗi ở đây không được làm mất vị trí vừa lấy.
      try {
        unawaited(
          _ref.read(locationProvider.notifier).checkLocationStatus(showDialogIfDisabled: false).catchError((_) => false),
        );
      } catch (_) {}
      return position;
    } catch (_) {
      return null;
    }
  }

  void dispose() {
    _serviceStatusSubscription?.cancel();
  }

  /// Bắt đầu lắng nghe stream trạng thái GPS của máy khi app ĐÃ CÓ QUYỀN VỊ TRÍ
  void _startListeningToServiceStatus() {
    if (kIsWeb) return;
    _serviceStatusSubscription?.cancel();

    try {
      _serviceStatusSubscription =
          Geolocator.getServiceStatusStream().listen((status) {
        final isEnabled = status == ServiceStatus.enabled;
        if (isEnabled) {
          // Khi người dùng vừa bật lại GPS -> Tự động đóng dialog nhắc bật GPS
          if (LocationPermissionDialog.isShowing &&
              LocationPermissionDialog.currentDialogType ==
                  LocationDialogType.serviceDisabled) {
            LocationPermissionDialog.dismiss();
            showLocationRestoredToast();
          }
        }
      });
    } catch (_) {}
  }

  /// Hàm kiểm tra toàn diện và lấy tọa độ người dùng:
  /// - Bước 1: Kiểm tra & Yêu cầu quyền vị trí (requestPermission / openAppSettings)
  /// - Bước 2: Kiểm tra GPS máy (isLocationServiceEnabled / openLocationSettings)
  /// - Bước 3: Lấy tọa độ thực tế Position và trả về
  Future<Position?> checkAndGetLocation(
    BuildContext context, {
    bool showDialog = true,
  }) async {
    final strings = _ref.read(stringsProvider);

    if (kIsWeb) {
      return Position(
        longitude: 105.6049,
        latitude: 21.3089,
        timestamp: DateTime.now(),
        accuracy: 10,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0,
      );
    }

    try {
      // =======================================================================
      // BƯỚC 1: KIỂM TRA QUYỀN VỊ TRÍ (Location Permission)
      // =======================================================================
      var permission = await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        // Chưa có quyền -> Gọi popup xin quyền của hệ thống (requestPermission)
        permission = await Geolocator.requestPermission();

        if (permission == LocationPermission.denied) {
          if (showDialog && context.mounted) {
            LocationPermissionDialog.show(
              context,
              type: LocationDialogType.permissionDenied,
              strings: strings,
              onPrimaryAction: () async {
                final newPerm = await Geolocator.requestPermission();
                if (newPerm == LocationPermission.deniedForever && context.mounted) {
                  LocationPermissionDialog.show(
                    context,
                    type: LocationDialogType.permissionDeniedForever,
                    strings: strings,
                    onPrimaryAction: () => Geolocator.openAppSettings(),
                  );
                }
              },
            );
          }
          return null;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        // Người dùng đã từ chối vĩnh viễn -> Gợi ý mở App Settings
        if (showDialog && context.mounted) {
          LocationPermissionDialog.show(
            context,
            type: LocationDialogType.permissionDeniedForever,
            strings: strings,
            onPrimaryAction: () => Geolocator.openAppSettings(),
          );
        }
        return null;
      }

      // =======================================================================
      // BƯỚC 2: KIỂM TRA TRẠNG THÁI GPS MÁY (Location Service Enabled)
      // Chỉ kiểm tra khi quyền vị trí ĐÃ ĐƯỢC CẤP
      // =======================================================================
      // Bắt đầu lắng nghe stream trạng thái GPS
      _startListeningToServiceStatus();

      final isServiceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!isServiceEnabled) {
        if (showDialog && context.mounted) {
          LocationPermissionDialog.show(
            context,
            type: LocationDialogType.serviceDisabled,
            strings: strings,
            onPrimaryAction: () => Geolocator.openLocationSettings(),
          );
        }
        return null;
      }

      // =======================================================================
      // BƯỚC 3: CẢ 2 ĐIỀU KIỆN ĐỀU THỎA MÃN -> TIẾN HÀNH LẤY TỌA ĐỘ
      // =======================================================================
      // 1. Kiểm tra cache trong bộ nhớ trước (<0.1ms) để phản hồi tức thì
      if (_cachedPosition != null) {
        _ref.read(locationProvider.notifier).checkLocationStatus(showDialogIfDisabled: false);
        _refreshPositionInBackground();
        return _cachedPosition;
      }

      // 2. Thử lấy vị trí đã biết gần nhất từ hệ thống (<5ms)
      final lastKnown = await Geolocator.getLastKnownPosition();
      if (lastKnown != null) {
        _cachedPosition = lastKnown;
        _ref.read(locationProvider.notifier).checkLocationStatus(showDialogIfDisabled: false);
        _refreshPositionInBackground();
        return lastKnown;
      }

      // 3. Fallback lấy vị trí mới với timeout hợp lý cho thiết bị đời cũ (6 giây)
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 6),
        ),
      );

      _cachedPosition = position;
      _ref.read(locationProvider.notifier).checkLocationStatus(showDialogIfDisabled: false);
      return position;
    } catch (_) {
      try {
        final lastKnown = await Geolocator.getLastKnownPosition();
        if (lastKnown != null) {
          _cachedPosition = lastKnown;
          _ref.read(locationProvider.notifier).checkLocationStatus(showDialogIfDisabled: false);
          return lastKnown;
        }
        return _cachedPosition;
      } catch (_) {
        return _cachedPosition;
      }
    }
  }

  void _refreshPositionInBackground() {
    // Đã có lượt GPS đang chạy (làm mới ngầm hoặc lấy vị trí mới) thì nó sẽ cập nhật cache — không bật thêm lượt nữa.
    if (_backgroundRefreshing || _freshInflight != null) return;
    _backgroundRefreshing = true;
    unawaited(
      Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 8),
        ),
      ).then((freshPos) {
        _cachedPosition = freshPos;
        _ref.read(locationProvider.notifier).checkLocationStatus(showDialogIfDisabled: false);
      }).catchError((_) {}).whenComplete(() {
        _backgroundRefreshing = false;
      }),
    );
  }

  /// Hiển thị toast thông báo màu xanh khi GPS đã được bật lại thành công
  void showLocationRestoredToast() {
    final context = rootNavigatorKey.currentContext;
    if (context == null) return;
    final strings = _ref.read(stringsProvider);

    rootScaffoldMessengerKey.currentState?.removeCurrentSnackBar();
    rootScaffoldMessengerKey.currentState?.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 3),
        backgroundColor: AppColors.primary,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: AppRadius.roundedMd),
        content: Row(
          children: [
            const Icon(Icons.location_on_rounded, color: Colors.white, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                strings.locationEnabledToast,
                style: AppTypography.bodyMedium(color: Colors.white).copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Mô phỏng kiểm tra vị trí cho mục demo / testing trên màn Cá nhân
  void simulateLocationOff(BuildContext context) {
    final strings = _ref.read(stringsProvider);
    LocationPermissionDialog.show(
      context,
      type: LocationDialogType.serviceDisabled,
      strings: strings,
      onPrimaryAction: () => Geolocator.openLocationSettings(),
    );

    Future.delayed(const Duration(seconds: 3), () {
      LocationPermissionDialog.dismiss();
      showLocationRestoredToast();
    });
  }
}
