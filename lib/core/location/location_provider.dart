import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import '../localization/language_provider.dart';
import '../router/app_router.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../widgets/location_dialog.dart';

class LocationState {
  final bool isServiceEnabled;
  final LocationPermission permission;
  final bool isChecking;
  final bool isDialogVisible;

  const LocationState({
    this.isServiceEnabled = true,
    this.permission = LocationPermission.whileInUse,
    this.isChecking = false,
    this.isDialogVisible = false,
  });

  bool get hasPermission =>
      permission == LocationPermission.whileInUse ||
      permission == LocationPermission.always;

  bool get isReady => isServiceEnabled && hasPermission;

  LocationState copyWith({
    bool? isServiceEnabled,
    LocationPermission? permission,
    bool? isChecking,
    bool? isDialogVisible,
  }) {
    return LocationState(
      isServiceEnabled: isServiceEnabled ?? this.isServiceEnabled,
      permission: permission ?? this.permission,
      isChecking: isChecking ?? this.isChecking,
      isDialogVisible: isDialogVisible ?? this.isDialogVisible,
    );
  }
}

/// Máy có quyền vị trí nhưng chỉ cấp vị trí GẦN ĐÚNG (Android 12+ / iOS 14+ tắt «Vị trí chính xác»). Lỗi / web ⇒ `false`.
Future<bool> isLocationAccuracyReduced() async => await locationAccuracyReducedOrNull() ?? false;

/// Như [isLocationAccuracyReduced] nhưng lỗi đọc ⇒ `null` (không coi lỗi là «chính xác»).
Future<bool?> locationAccuracyReducedOrNull() async {
  if (kIsWeb) return false;
  try {
    return await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.reduced;
  } catch (_) {
    return null;
  }
}

final locationProvider =
    StateNotifierProvider<LocationNotifier, LocationState>((ref) {
  return LocationNotifier(ref);
});

class LocationNotifier extends StateNotifier<LocationState>
    with WidgetsBindingObserver {
  final Ref ref;
  StreamSubscription<ServiceStatus>? _serviceStatusSubscription;
  Timer? _pollingTimer;

  /// Dò dự phòng chỉ chạy khi app ĐANG MỞ — ở nền (paused/hidden) huỷ hẳn timer: không ai thấy hộp thoại, thức dậy chỉ
  /// tốn pin. `inactive` (kéo thanh cài đặt nhanh xuống để bật GPS) vẫn tính là đang mở.
  DateTime? _lastFastCheck;

  /// Nhịp dò dự phòng khi GPS ĐANG BẬT (chỉ để bắt lúc bị tắt mà stream bỏ sót). GPS tắt thì dò mỗi tick 4 s để ẩn
  /// hộp "Chưa bật vị trí" ngay khi người dùng bật lại.
  static const _pollWhileEnabled = Duration(seconds: 30);

  LocationNotifier(this.ref) : super(const LocationState()) {
    WidgetsBinding.instance.addObserver(this);
    _initLocationListener();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _serviceStatusSubscription?.cancel();
    _pollingTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _pollingTimer?.cancel();
      _pollingTimer = null;
    }
    // When returning from quick settings shade / settings screen, check immediately
    if (state == AppLifecycleState.resumed) {
      _startFallbackPolling();
      checkLocationStatus(showDialogIfDisabled: true);
    }
  }

  void _initLocationListener() {
    // Initial check on app startup
    checkLocationStatus(showDialogIfDisabled: false);

    // Stream for GPS hardware on/off toggle in realtime (Android & iOS)
    if (!kIsWeb) {
      try {
        _serviceStatusSubscription =
            Geolocator.getServiceStatusStream().listen((status) async {
          final isEnabled = status == ServiceStatus.enabled;
          final wasEnabled = state.isServiceEnabled;

          state = state.copyWith(isServiceEnabled: isEnabled);

          if (!isEnabled) {
            // GPS TẮT -> Hiển thị popup cảnh báo Chưa bật GPS
            showLocationDisabledDialog();
          } else {
            // GPS ĐÃ ĐƯỢC BẬT LẠI:
            // 1. Tự động ẩn popup Chưa bật vị trí nếu đang hiển thị
            if (LocationPermissionDialog.currentDialogType ==
                LocationDialogType.serviceDisabled) {
              LocationPermissionDialog.dismiss();
              state = state.copyWith(isDialogVisible: false);
            }

            final permission = await Geolocator.checkPermission();
            final hasPerm = permission == LocationPermission.whileInUse ||
                permission == LocationPermission.always;

            state = state.copyWith(permission: permission);

            if (hasPerm) {
              // Đã có cả GPS và Quyền -> Thông báo toast xanh
              if (!wasEnabled) {
                showLocationRestoredToast();
              }
            } else {
              // Nếu chưa có quyền -> Chuyển sang hiện popup xin quyền
              if (permission == LocationPermission.deniedForever) {
                showPermissionDeniedForeverDialog();
              } else {
                showPermissionDeniedDialog();
              }
            }
          }
        });
      } catch (_) {}

      _startFallbackPolling();
    }
  }

  /// Fallback polling to guarantee response on Android devices if OS stream misses (nhịp: xem _pollWhileEnabled).
  void _startFallbackPolling() {
    if (kIsWeb || _pollingTimer != null || !mounted) return;
    final bindingName = WidgetsBinding.instance.runtimeType.toString();
    if (bindingName.contains('TestWidgetsFlutterBinding') ||
        bindingName.contains('AutomatedTestWidgetsFlutterBinding')) {
      return;
    }
    _pollingTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted) return;
      final last = _lastFastCheck;
      if (state.isServiceEnabled && last != null && DateTime.now().difference(last) < _pollWhileEnabled) {
        return;
      }
      _lastFastCheck = DateTime.now();
      _checkLocationFast();
    });
  }

  /// Fast background polling check
  Future<void> _checkLocationFast() async {
    try {
      final isServiceEnabled = await Geolocator.isLocationServiceEnabled();
      final wasEnabled = state.isServiceEnabled;

      if (isServiceEnabled != wasEnabled) {
        state = state.copyWith(isServiceEnabled: isServiceEnabled);

        if (isServiceEnabled) {
          // If GPS is now turned ON and the "Chưa bật vị trí" popup is still showing -> AUTO DISMISS IT!
          if (LocationPermissionDialog.currentDialogType ==
              LocationDialogType.serviceDisabled) {
            LocationPermissionDialog.dismiss();
            state = state.copyWith(isDialogVisible: false);

            final permission = await Geolocator.checkPermission();
            final hasPerm = permission == LocationPermission.whileInUse ||
                permission == LocationPermission.always;

            state = state.copyWith(permission: permission);

            if (hasPerm) {
              showLocationRestoredToast();
            } else {
              if (permission == LocationPermission.deniedForever) {
                showPermissionDeniedForeverDialog();
              } else {
                showPermissionDeniedDialog();
              }
            }
          }
        }
      }
    } catch (_) {}
  }

  /// Full check GPS & permission status
  Future<bool> checkLocationStatus({bool showDialogIfDisabled = true}) async {
    if (kIsWeb) {
      if (!state.isServiceEnabled || state.permission != LocationPermission.always) {
        state = state.copyWith(
          isServiceEnabled: true,
          permission: LocationPermission.always,
        );
      }
      return true;
    }

    try {
      final isServiceEnabled = await Geolocator.isLocationServiceEnabled();
      final permission = await Geolocator.checkPermission();
      final wasEnabled = state.isServiceEnabled;
      final wasPerm = state.permission;

      if (isServiceEnabled != wasEnabled || permission != wasPerm) {
        state = state.copyWith(
          isServiceEnabled: isServiceEnabled,
          permission: permission,
        );
      }

      final hasPerm = permission == LocationPermission.whileInUse ||
          permission == LocationPermission.always;

      // Đã có quyền mà hộp thoại «chưa cấp quyền» cũ còn treo (cấp quyền trong Cài đặt rồi quay lại) ⇒ đóng.
      if (hasPerm &&
          (LocationPermissionDialog.currentDialogType == LocationDialogType.permissionDenied ||
              LocationPermissionDialog.currentDialogType == LocationDialogType.permissionDeniedForever)) {
        LocationPermissionDialog.dismiss();
        state = state.copyWith(isDialogVisible: false);
      }

      if (isServiceEnabled) {
        if (LocationPermissionDialog.currentDialogType ==
            LocationDialogType.serviceDisabled) {
          LocationPermissionDialog.dismiss();
          state = state.copyWith(isDialogVisible: false);
          if (!wasEnabled && hasPerm) {
            showLocationRestoredToast();
          }
        }
      }

      if (!isServiceEnabled) {
        if (showDialogIfDisabled) {
          showLocationDisabledDialog();
        }
        return false;
      }

      if (permission == LocationPermission.denied) {
        if (showDialogIfDisabled) {
          showPermissionDeniedDialog();
        }
        return false;
      }

      if (permission == LocationPermission.deniedForever) {
        if (showDialogIfDisabled) {
          showPermissionDeniedForeverDialog();
        }
        return false;
      }

      return true;
    } catch (_) {
      return true;
    }
  }

  /// Ngày (yyyy-mm-dd) đã nhắc «Vị trí chính xác» chủ động ([checkPreciseAccuracy]) — tiến trình app sống nhiều ngày, nhắc lại mỗi ngày.
  String? _preciseNaggedDay;

  /// Lần kiểm trước máy đang cấp vị trí gần đúng — `null` = chưa kiểm.
  bool? _lastReduced;

  /// Đồng hồ cho «mỗi ngày» của [checkPreciseAccuracy] — test thay được.
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  /// Hộp thoại «Chưa bật vị trí chính xác» đang hiện là do [checkPreciseAccuracy] mở (chỉ tự đóng hộp thoại của mình — hộp thoại của
  /// `LocationService.warnIfReducedAccuracy` lúc check-in đang được chờ, đóng hộ là bỏ lượt check-in im lặng).
  bool _ownPreciseDialog = false;

  /// Kiểm CHỦ ĐỘNG «Vị trí chính xác» (#27336) — CHỈ màn chính gọi (lúc vào, khi app quay lại từ nền; sau đồng ý điều khoản): GPS bật + có
  /// quyền (đọc MỚI, không tin state mặc định) mà máy chỉ cấp vị trí GẦN ĐÚNG (Android 12+ / iOS 14+ tắt «Vị trí chính xác» — toạ độ lệch
  /// 1–3 km: check-in «cách xa», toạ độ điểm bán mới / chấm công / hành trình sai) ⇒ hộp thoại dẫn tới Cài đặt. Nhắc MỘT lần mỗi NGÀY
  /// (quay lại từ máy ảnh / chọn ảnh cũng là «resume» — không đè biểu mẫu MỖI tấm ảnh; lượt đầu ngày vẫn có thể hiện đè biểu mẫu MỘT lần),
  /// trừ khi vừa đổi từ chính xác sang gần đúng. Đã bật
  /// lại ⇒ tự đóng hộp thoại của mình. Lúc check-in bị báo «cách xa» vẫn nhắc như cũ (`LocationService.warnIfReducedAccuracy`).
  Future<void> checkPreciseAccuracy() async {
    if (kIsWeb) return;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return;
      final perm = await Geolocator.checkPermission();
      if (perm != LocationPermission.whileInUse && perm != LocationPermission.always) return;
    } catch (_) {
      return;
    }
    final reduced = await locationAccuracyReducedOrNull();
    if (reduced == null) return; // lỗi đọc — không đổi gì (không đóng hộp thoại, không tính là đã bật lại)
    final vuaTat = _lastReduced == false && reduced;
    if (!reduced) {
      _lastReduced = false;
      if (_ownPreciseDialog && LocationPermissionDialog.currentDialogType == LocationDialogType.reducedAccuracy) {
        LocationPermissionDialog.dismiss();
        state = state.copyWith(isDialogVisible: false);
      }
      _ownPreciseDialog = false;
      return;
    }
    final now = clock();
    final homNay = '${now.year}-${now.month}-${now.day}';
    if (_preciseNaggedDay == homNay && !vuaTat) {
      _lastReduced = true;
      return;
    }
    // Hộp thoại «vị trí chính xác» (của check-in) ĐANG hiện ⇒ coi như đã nhắc hôm nay.
    if (LocationPermissionDialog.isShowing && LocationPermissionDialog.currentDialogType == LocationDialogType.reducedAccuracy) {
      _lastReduced = true;
      _preciseNaggedDay = homNay;
      return;
    }
    final context = rootNavigatorKey.currentContext;
    // Hộp thoại vị trí khác (GPS tắt / thiếu quyền) đang hiện thì nó quan trọng hơn — lượt sau mới nhắc. KHÔNG ghi [_lastReduced] ở đây:
    // lần «vừa tắt» chưa nhắc được phải còn nguyên cho lượt sau (giới hạn: bật GPS từ thanh cài đặt nhanh không rời app thì lượt nhắc dời tới
    // lần quay lại app sau — không gọi từ `checkLocationStatus` vì nó chạy cả ngoài màn chính, vd màn đăng nhập).
    if (context == null || !context.mounted || LocationPermissionDialog.isShowing) return;
    _lastReduced = true;
    _preciseNaggedDay = homNay;
    _ownPreciseDialog = true;
    state = state.copyWith(isDialogVisible: true);
    unawaited(LocationPermissionDialog.show(
      context,
      type: LocationDialogType.reducedAccuracy,
      strings: ref.read(stringsProvider),
      onPrimaryAction: () => Geolocator.openAppSettings(),
      onDismiss: () {
        _ownPreciseDialog = false;
        state = state.copyWith(isDialogVisible: false);
      },
    ));
  }

  /// Request permission or prompt dialog to open settings
  Future<bool> requestLocationAccess() async {
    try {
      final isServiceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!isServiceEnabled) {
        showLocationDisabledDialog();
        return false;
      }

      var permission = await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        state = state.copyWith(permission: permission);

        if (permission == LocationPermission.denied) {
          showPermissionDeniedDialog();
          return false;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        showPermissionDeniedForeverDialog();
        return false;
      }

      state = state.copyWith(
        isServiceEnabled: true,
        permission: permission,
      );
      return true;
    } catch (_) {
      return true;
    }
  }

  void showLocationDisabledDialog() {
    final context = rootNavigatorKey.currentContext;
    if (context == null) return;
    final strings = ref.read(stringsProvider);

    state = state.copyWith(isDialogVisible: true);
    LocationPermissionDialog.show(
      context,
      type: LocationDialogType.serviceDisabled,
      strings: strings,
      onPrimaryAction: () async {
        await Geolocator.openLocationSettings();
      },
      onDismiss: () {
        state = state.copyWith(isDialogVisible: false);
      },
    );
  }

  void showPermissionDeniedDialog() {
    final context = rootNavigatorKey.currentContext;
    if (context == null) return;
    final strings = ref.read(stringsProvider);

    state = state.copyWith(isDialogVisible: true);
    LocationPermissionDialog.show(
      context,
      type: LocationDialogType.permissionDenied,
      strings: strings,
      onPrimaryAction: () async {
        final perm = await Geolocator.requestPermission();
        final hasPerm = perm == LocationPermission.whileInUse ||
            perm == LocationPermission.always;

        state = state.copyWith(permission: perm);

        if (hasPerm) {
          LocationPermissionDialog.dismiss();
          state = state.copyWith(isDialogVisible: false);
          showLocationRestoredToast();
        } else if (perm == LocationPermission.deniedForever) {
          showPermissionDeniedForeverDialog();
        } else {
          showPermissionDeniedDialog();
        }
      },
      onDismiss: () {
        state = state.copyWith(isDialogVisible: false);
      },
    );
  }

  void showPermissionDeniedForeverDialog() {
    final context = rootNavigatorKey.currentContext;
    if (context == null) return;
    final strings = ref.read(stringsProvider);

    state = state.copyWith(isDialogVisible: true);
    LocationPermissionDialog.show(
      context,
      type: LocationDialogType.permissionDeniedForever,
      strings: strings,
      onPrimaryAction: () async {
        await Geolocator.openAppSettings();
      },
      onDismiss: () {
        state = state.copyWith(isDialogVisible: false);
      },
    );
  }

  void showLocationRestoredToast() {
    final context = rootNavigatorKey.currentContext;
    if (context == null) return;
    final strings = ref.read(stringsProvider);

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

  /// Simulate GPS turned off for 3 seconds (Testing & Demo)
  void simulateLocationOff() {
    state = state.copyWith(isServiceEnabled: false);
    showLocationDisabledDialog();

    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) {
        state = state.copyWith(isServiceEnabled: true);
        LocationPermissionDialog.dismiss();
        state = state.copyWith(isDialogVisible: false);
        showLocationRestoredToast();
      }
    });
  }
}
