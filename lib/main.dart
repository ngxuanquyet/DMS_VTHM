import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/constants/app_constants.dart';
import 'core/localization/language_provider.dart';
import 'core/network/connectivity_provider.dart';
import 'core/router/app_router.dart';
import 'core/rules/mobile_rules_service.dart';
import 'core/services/app_notification_service.dart';
import 'core/services/error_tracker_service.dart';
import 'core/services/fcm_push_service.dart';
import 'core/theme/app_theme.dart';
import 'core/update/app_update_overlay.dart';
import 'core/utils/account_key.dart';
import 'core/errors/app_exceptions.dart';
import 'core/utils/system_clock.dart';
import 'features/profile/presentation/viewmodels/profile_view_model.dart';
import 'features/consent/presentation/privacy_consent_overlay.dart';
import 'features/auth/presentation/widgets/forced_password_change_overlay.dart';

/// Lỗi mạng (mất sóng, bắt tay TLS hỏng) — chỉ giữ trên máy như mọi lỗi 'NET' không mã ([ErrorTrackerService.shouldUpload]).
bool _isRawNetworkError(Object e) =>
    e is NetworkException ||
    // Dio riêng ngoài ApiClient (FCM, cập nhật app, bản đồ): chỉ lỗi KẾT NỐI là lỗi mạng; lỗi khác vẫn là lỗi thật.
    (e is DioException &&
        (e.type == DioExceptionType.connectionError ||
            e.type == DioExceptionType.connectionTimeout ||
            e.error is SocketException ||
            e.error is HandshakeException)) ||
    e is SocketException ||
    e is HttpException ||
    e is HandshakeException;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Trước runApp: phải đứng trước Router trong danh sách nhận nút Back (xem ConsentBackGuard).
  ConsentBackGuard.install();

  // Đồng hồ hàng đợi ngoại tuyến theo đồng hồ MÁY (#24618) — TRƯỚC mọi thứ có thể ghi vào hàng đợi.
  await SystemClock.init();

  // Số phiên bản hiện ở màn đăng nhập/hồ sơ và gửi kèm chấm công/định vị/báo lỗi.
  await AppConstants.loadVersion();

  // Khởi tạo dịch vụ theo dõi lỗi và nhật ký hệ thống
  await ErrorTrackerService.instance.initialize();

  // Lỗi bất đồng bộ ngoài khung Flutter (Future không ai bắt, kênh plugin) — trước đây không lên màn «Lỗi app DMS» (#26665).
  // Đặt SAU khi dịch vụ lỗi nạp xong: ghi lỗi trước đó là ghi đè nhật ký lỗi phiên trước chưa gửi.
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    if (kDebugMode) debugPrint('[ASYNC] $error\n$stack');
    // Lỗi API đã ghi lúc gọi (trackDioError gắn mã lỗi) — ghi lại ở đây là trùng.
    if (error is AppException && error.errorId != null) return true;
    try {
      ErrorTrackerService.instance.trackCustomError(
        message: error.toString(),
        module: _isRawNetworkError(error) ? 'NET' : 'ASYNC',
        stackTrace: stack,
      );
    } catch (_) {}
    return true;
  };

  // Bắt các ngoại lệ Flutter không bắt được
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    ErrorTrackerService.instance.trackCustomError(
      message: details.exceptionAsString(),
      module: 'FLUTTER',
      stackTrace: details.stack,
    );
  };

  // Khởi tạo dịch vụ thông báo cục bộ + huỷ lịch nhắc chấm công cục bộ của bản cũ (nhắc ca nay chỉ qua push server)
  try {
    final notifService = AppNotificationService();
    await notifService.init();
    await notifService.cancelLegacyAttendanceReminders();
    await notifService.cancelRetiredRouteProgressAlerts();
  } catch (e) {
    debugPrint('[Main] Khởi tạo AppNotificationService lỗi: $e');
  }

  // Dọn bộ nhớ đệm dùng chung kiểu cũ (trước khi tách theo tài khoản) — try RIÊNG: thông báo lỗi không được chặn việc dọn.
  try {
    await removeLegacySharedCaches(await SharedPreferences.getInstance());
  } catch (e) {
    debugPrint('[Main] Dọn bộ nhớ đệm dùng chung kiểu cũ lỗi: $e');
  }

  // Khởi tạo dịch vụ thông báo đẩy Firebase Cloud Messaging (§1, §5.2 API-THONG-BAO-DAY-MOBILE-2026-10-19)
  try {
    final fcmService = FcmPushService();
    await fcmService.init();
  } catch (e) {
    debugPrint('[Main] Khởi tạo FcmPushService lỗi: $e');
  }

  MobileRulesNotifier.preloaded = await MobileRulesNotifier.getCachedRules();

  // Set system UI overlay style
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
    ),
  );

  runApp(
    const ProviderScope(
      child: VthmApp(),
    ),
  );
}

class VthmApp extends ConsumerWidget {
  const VthmApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    // Chỉ theo dõi chế độ tối — theo dõi trọn hồ sơ thì mỗi lần hồ sơ tải/đổi là dựng lại cả MaterialApp.
    final isDarkMode = ref.watch(profileViewModelProvider.select((s) => s.isDarkMode));
    // Watch current language to rebuild the app on language change
    ref.watch(languageProvider);
    // Initialize real-time connectivity monitor — giữ provider sống nhưng KHÔNG dựng lại cả app mỗi lần mạng đổi
    // (màn nào cần trạng thái mạng tự theo dõi).
    ref.watch(connectivityProvider.select((_) => true));
    // Connect ref to FCM Push Service
    ref.watch(fcmPushServiceProvider);

    return MaterialApp.router(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: rootScaffoldMessengerKey,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: isDarkMode ? ThemeMode.dark : ThemeMode.light,
      routerConfig: router,
      builder: (context, child) {
        if (child == null) return const SizedBox.shrink();
        // Đồng ý điều khoản (Luật 91/2025) — lớp phủ bọc TRÊN Navigator nên che mọi màn, kể cả màn mở từ thông báo.
        // Đổi mật khẩu bắt buộc (#25831) nằm trên cùng: lúc đó máy chủ chặn cả API đồng ý điều khoản.
        // Báo bản app mới (25/11/2026) nằm trên cùng: bản bắt buộc phải che cả màn đổi mật khẩu / đồng ý điều khoản.
        return AppUpdateOverlay(
          child: ForcedPasswordChangeOverlay(
            child: PrivacyConsentOverlay(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () {
                  FocusManager.instance.primaryFocus?.unfocus();
                },
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}
