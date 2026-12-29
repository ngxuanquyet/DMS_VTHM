import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/router/app_router.dart' show rootNavigatorKey;
import '../../../../core/errors/app_exceptions.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/rules/mobile_rules_service.dart';
import '../../../../core/services/error_tracker_service.dart';
import '../../../../core/services/fcm_push_service.dart';
import '../../data/repositories/auth_repository_impl.dart';
import '../../data/models/user_model.dart';
import '../../data/services/auth_api_service.dart';
import '../../data/services/password_change_service.dart';
import '../../domain/entities/user_entity.dart';
import '../../domain/repositories/auth_repository.dart';
import '../../domain/usecases/auth_usecases.dart';
import '../../../route/presentation/viewmodels/route_view_model.dart';
import '../../../home/presentation/viewmodels/home_view_model.dart';
import '../../../route/presentation/viewmodels/open_visit.dart';
import '../../../profile/presentation/viewmodels/profile_view_model.dart';
import '../../../profile/presentation/viewmodels/personal_info_view_model.dart';
import '../../../travel/presentation/viewmodels/travel_view_model.dart';
import '../../../daily_report/presentation/viewmodels/visit_report_view_model.dart';
import '../../../position_declaration/presentation/viewmodels/position_declaration_view_model.dart';
import '../../../home/presentation/widgets/attendance_punch_reminder.dart';
import '../../../attendance/presentation/viewmodels/attendance_view_model.dart';
import '../../../../core/database/database_provider.dart';
import '../../../../core/services/local_history_retention.dart';
import '../../../../core/sync/sync_service.dart';
import '../../../customer/presentation/viewmodels/customer_view_model.dart';
import '../../../forms/presentation/viewmodels/forms_view_model.dart';
import '../../../product/presentation/providers/product_providers.dart';
import '../../../customer/presentation/viewmodels/rejected_read_status_notifier.dart';
import '../../../visit/data/repositories/visit_repository_impl.dart';
import '../../../employee_tracking/presentation/services/employee_tracking_service.dart';
import '../../../employee_tracking/data/datasources/employee_tracking_local_storage.dart';
import '../states/auth_state.dart';

final authApiServiceProvider = Provider<AuthApiService>((ref) {
  return AuthApiService(ref.read(apiClientProvider));
});

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepositoryImpl(ref.read(authApiServiceProvider));
});

final passwordChangeServiceProvider = Provider<PasswordChangeService>((ref) {
  return PasswordChangeService(ref.read(authApiServiceProvider), ref.read(authRepositoryProvider));
});

final loginUseCaseProvider = Provider<LoginUseCase>((ref) {
  return LoginUseCase(ref.read(authRepositoryProvider));
});

final checkAuthUseCaseProvider = Provider<CheckAuthUseCase>((ref) {
  return CheckAuthUseCase(ref.read(authRepositoryProvider));
});

final checkAppAccessUseCaseProvider = Provider<CheckAppAccessUseCase>((ref) {
  return CheckAppAccessUseCase(ref.read(authRepositoryProvider));
});

final logoutUseCaseProvider = Provider<LogoutUseCase>((ref) {
  return LogoutUseCase(ref.read(authRepositoryProvider));
});

final getSavedUsernameUseCaseProvider = Provider<GetSavedUsernameUseCase>((ref) {
  return GetSavedUsernameUseCase(ref.read(authRepositoryProvider));
});

final authViewModelProvider = StateNotifierProvider<AuthViewModel, AuthState>((ref) {
  return AuthViewModel(
    loginUseCase: ref.read(loginUseCaseProvider),
    checkAuthUseCase: ref.read(checkAuthUseCaseProvider),
    checkAppAccessUseCase: ref.read(checkAppAccessUseCaseProvider),
    logoutUseCase: ref.read(logoutUseCaseProvider),
    getSavedUsernameUseCase: ref.read(getSavedUsernameUseCaseProvider),
    ref: ref,
  );
});

class AuthViewModel extends StateNotifier<AuthState> {
  final LoginUseCase loginUseCase;
  final CheckAuthUseCase checkAuthUseCase;
  final CheckAppAccessUseCase checkAppAccessUseCase;
  final LogoutUseCase logoutUseCase;
  final GetSavedUsernameUseCase getSavedUsernameUseCase;
  final Ref? ref;

  AuthViewModel({
    required this.loginUseCase,
    required this.checkAuthUseCase,
    required this.checkAppAccessUseCase,
    required this.logoutUseCase,
    required this.getSavedUsernameUseCase,
    this.ref,
  }) : super(const AuthState()) {
    _init();
    if (ref != null) {
      AuthInterceptor.onSessionRejected = _onSessionRejected;
      AuthInterceptor.onPasswordChangeRequired = requirePasswordChange;
    }
  }

  void _onSessionRejected([String? forbiddenMessage]) {
    if (mounted) unawaited(forceLogoutSessionRejected(forbiddenMessage));
  }

  @override
  void dispose() {
    if (AuthInterceptor.onSessionRejected == _onSessionRejected) AuthInterceptor.onSessionRejected = null;
    if (AuthInterceptor.onPasswordChangeRequired == requirePasswordChange) AuthInterceptor.onPasswordChangeRequired = null;
    super.dispose();
  }

  /// Lượt đăng xuất đang chạy (tự chọn hoặc cưỡng bức) — [logout] xếp lượt sau đứng chờ nó; đăng xuất cưỡng bức chờ nó xong
  /// rồi mới quyết (#24698 vòng 3).
  Future<bool>? _logoutRun;

  Future<void> _init() async {
    final savedUser = await getSavedUsernameUseCase();
    if (savedUser != null && savedUser.isNotEmpty) {
      state = state.copyWith(savedUsername: savedUser, rememberMe: true);
    }
  }

  Future<bool> checkAuth() async {
    try {
      var user = await checkAuthUseCase();
      if (user != null) {
        // Kiểm tra quyền app-access (§2.3 spec 15/10/2026: GET /dms/app-access)
        try {
          final granted = await checkAppAccessUseCase();
          // Máy chủ trả lời ĐƯỢC CẤP QUYỀN ⇒ KHÔNG còn bị buộc đổi mật khẩu (đã đổi ở web / máy khác) — hạ cờ cũ lưu trên máy.
          // Trả lời khác (trang Wi-Fi đòi đăng nhập trả 200 HTML ⇒ false) không chứng minh gì — giữ cờ.
          if (granted && user.mustChangePassword) {
            user = _withMustChange(user, false);
            unawaited(PasswordChangeService.persistFlag(false));
          }
        } on DmsAppForbiddenException catch (e) {
          // Bị thu quyền -> Thu hồi phiên, đẩy về màn đăng nhập kèm thông báo
          await logout();
          state = state.copyWith(
            status: AuthStatus.error,
            errorMessage: e.message,
            errorCode: e.displayErrorCode ?? 'DMS_APP_FORBIDDEN (403)',
          );
          return false;
        } on ServerException catch (e) {
          // Đang bị buộc đổi mật khẩu (quản trị vừa đặt lại, #25831): phiên VẪN sống — KHÔNG đăng xuất / báo "chưa được cấp
          // quyền" (403 dưới đây); vào app, lớp phủ đổi mật khẩu bắt buộc che mọi màn.
          if (e.code == passwordChangeRequiredCode) {
            user = _withMustChange(user!, true);
            unawaited(PasswordChangeService.persistFlag(true));
          }
          // Phiên bị máy chủ từ chối (refresh hết hạn — interceptor đã xoá phiên) ⇒ về đăng nhập; coi như mất mạng thì app
          // "đã đăng nhập" mà mọi thao tác trực tuyến báo 401 (#24698 vòng 3).
          if (e.statusCode == 401 && await SyncService.sessionCleared()) {
            try {
              await logout();
            } catch (err) {
              debugPrint('[AuthViewModel] Đăng xuất khi phiên bị từ chối lỗi: $err');
            }
            state = state.copyWith(
              status: AuthStatus.error,
              errorMessage: 'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.',
            );
            return false;
          }
          // 403 trang của WAF / proxy (không phải JSON của API) KHÔNG phải bị thu quyền app — đừng đăng xuất (rà soát 24/11).
          if ((e.statusCode == 403 && e.code != nonApiResponseCode && e.code != passwordChangeRequiredCode) ||
              e.code == 'DMS_APP_FORBIDDEN') {
            await logout();
            state = state.copyWith(
              status: AuthStatus.error,
              errorMessage: 'Tài khoản chưa được cấp quyền dùng app VTHM Đồng hành. Vui lòng liên hệ quản lý.',
              errorCode: e.displayErrorCode ?? 'DMS_APP_FORBIDDEN (403)',
            );
            return false;
          }
        } catch (_) {
          // Mất mạng / ngoại tuyến: Không đẩy ra ngoài, giữ phiên để app chạy offline
        }

        await _setQueueOwner(user!.id);
        state = state.copyWith(
          status: AuthStatus.authenticated,
          user: user,
        );
        // Quyền chỉ được lưu lúc đăng nhập ⇒ mở app với phiên có sẵn thì đọc lại nền (quyền vừa cấp hiện ra không cần đăng nhập
        // lại, #26951); lỗi / mất mạng giữ quyền cũ.
        unawaited(_refreshPermissions(user.id));
        // Tải luật thị trường khi khởi động phiên đăng nhập (§1.3)
        ref?.read(mobileRulesProvider.notifier).fetchRules();
        try {
          ref?.read(routeApiServiceProvider).getMyRoutes(forceRefresh: true);
        } catch (_) {}
        // Đăng ký FCM device token cho tài khoản (§3.1 API-THONG-BAO-DAY-MOBILE-2026-10-19)
        try {
          ref?.read(fcmPushServiceProvider).setCurrentUserId(user.id.toString());
          ref?.read(fcmPushServiceProvider).registerDeviceToken();
        } catch (_) {}
        return true;
      } else {
        state = state.copyWith(status: AuthStatus.unauthenticated);
        return false;
      }
    } catch (_) {
      state = state.copyWith(status: AuthStatus.unauthenticated);
      return false;
    }
  }

  /// Đọc lại danh sách quyền (GET /auth/me) rồi cập nhật người dùng đang đăng nhập — chỉ khi vẫn đúng tài khoản [userId] (đăng
  /// xuất / đổi tài khoản trong lúc chờ thì bỏ). Không đọc được ⇒ giữ quyền cũ.
  Future<void> _refreshPermissions(String userId) async {
    final permissions = await ref?.read(authRepositoryProvider).refreshPermissions(userId);
    final current = state.user;
    if (permissions == null || !mounted || state.status != AuthStatus.authenticated || current == null || current.id != userId) return;
    state = state.copyWith(user: UserModel.fromEntity(current).copyWith(permissions: permissions).toEntity());
  }

  static UserEntity _withMustChange(UserEntity user, bool value) =>
      UserModel.fromEntity(user).copyWith(mustChangePassword: value).toEntity();

  /// Mốc đổi mật khẩu bắt buộc thành công gần nhất — yêu cầu gửi bằng token CŨ đang bay lúc đổi trả 403 về sau, không được
  /// bật lại cờ (người dùng phải đổi lần nữa với mật khẩu mới làm "hiện tại").
  DateTime? _passwordChangedAt;

  /// Khoảng sau khi đổi mật khẩu mà 403 PASSWORD_CHANGE_REQUIRED bị bỏ qua (yêu cầu cũ còn bay — trần chờ phản hồi).
  static const Duration _staleChangeRequiredWindow = Duration(minutes: 2);

  /// Máy chủ báo tài khoản đang bị BUỘC đổi mật khẩu (403 `PASSWORD_CHANGE_REQUIRED` ở bất kỳ lời gọi nào — quản trị đặt
  /// lại mật khẩu khi người dùng đang đăng nhập) ⇒ bật cờ: lớp phủ đổi mật khẩu bắt buộc che app (#25831). Chưa đăng nhập
  /// (đang khôi phục phiên — [checkAuth] tự xử lý) thì bỏ qua.
  void requirePasswordChange() {
    final user = state.user;
    if (!mounted || state.status != AuthStatus.authenticated || user == null || user.mustChangePassword) return;
    final changedAt = _passwordChangedAt;
    if (changedAt != null && DateTime.now().difference(changedAt) < _staleChangeRequiredWindow) return;
    state = state.copyWith(status: AuthStatus.authenticated, user: _withMustChange(user, true));
    unawaited(PasswordChangeService.persistFlag(true));
  }

  /// Đổi mật khẩu bắt buộc. Thành công ⇒ hạ cờ, tải lại dữ liệu của phiên (các lần tải trước đều bị 403) và gửi ngay hàng
  /// đợi đồng bộ đang chờ; trả null. Hỏng ⇒ trả câu lỗi để màn hình hiện (cờ giữ nguyên).
  Future<String?> changePassword({required String currentPassword, required String newPassword}) async {
    final r = ref;
    if (r == null) return 'Không đổi được mật khẩu.';
    try {
      await r.read(passwordChangeServiceProvider).change(currentPassword: currentPassword, newPassword: newPassword);
    } on AppException catch (e) {
      // Không có phản hồi (quá giờ / đứt mạng) hoặc cổng trả 5xx (504 trong khi PHP vẫn chạy xong): server CÓ THỂ đã đổi —
      // bấm lại sẽ 422 "mật khẩu hiện tại không đúng" và kẹt lớp phủ tới lần mở app sau. Hỏi lại /dms/app-access (bị chặn
      // khi còn buộc đổi) để biết. Chắc chắn chưa tới server thì khỏi dò (chỉ thêm một lần chờ quá giờ).
      final noAnswer = e.statusCode == null || e.statusCode! >= 500;
      final notSent = e is NetworkException && !e.mayHaveReachedServer;
      if (!noAnswer || notSent || !await _passwordChangeLanded()) return e.message;
    } catch (e) {
      if (!await _passwordChangeLanded()) return 'Không đổi được mật khẩu: $e';
    }
    _passwordChangedAt = DateTime.now();
    final user = state.user;
    if (mounted && user != null) {
      state = state.copyWith(status: state.status, user: _withMustChange(user, false));
    }
    // CÙNG người, cùng phiên ⇒ KHÔNG `_resetPerUserState()` (viết cho đổi người): nó huỷ theo dõi vị trí (không ai bật lại
    // khi đồng ý điều khoản không đổi) và màn check-in đang dở. Chỉ nạp lại các màn dữ liệu (lần tải trước đều bị 403).
    _reloadAfterPasswordChange();
    r.read(mobileRulesProvider.notifier).fetchRules();
    try {
      // Đăng ký FCM lúc đăng nhập bị 403 (đang buộc đổi) và lỗi bị nuốt ⇒ đăng ký lại.
      r.read(fcmPushServiceProvider).registerDeviceToken();
    } catch (_) {}
    ErrorTrackerService.instance.flushPending().ignore();
    try {
      r.read(routeApiServiceProvider).getMyRoutes(forceRefresh: true);
    } catch (_) {}
    try {
      unawaited(r.read(syncServiceProvider).syncQueue(force: true));
    } catch (_) {}
    return null;
  }

  void togglePasswordVisibility() {
    state = state.copyWith(isPasswordVisible: !state.isPasswordVisible);
  }

  void setRememberMe(bool value) {
    state = state.copyWith(rememberMe: value);
  }

  Future<bool> login(String username, String password) async {
    // Mốc đổi mật khẩu là của phiên trước — không được làm phiên mới (người khác) bỏ qua 403 PASSWORD_CHANGE_REQUIRED.
    _passwordChangedAt = null;
    if (username.trim().isEmpty || password.trim().isEmpty) {
      state = state.copyWith(
        status: AuthStatus.error,
        errorMessage: 'Vui lòng điền đầy đủ tài khoản và mật khẩu',
        errorCode: 'VALIDATION_ERROR',
      );
      return false;
    }

    state = state.copyWith(status: AuthStatus.authenticating, errorMessage: null, errorCode: null);

    try {
      final user = await loginUseCase(
        username: username.trim(),
        password: password.trim(),
        rememberMe: state.rememberMe,
      );

      await _setQueueOwner(user.id);
      state = state.copyWith(
        status: AuthStatus.authenticated,
        user: user,
      );
      _resetPerUserState();
      // Gọi GET /dms/mobile-rules lúc đăng nhập, lưu bản sao trong máy (§1.3)
      ref?.read(mobileRulesProvider.notifier).fetchRules();
      // Gửi bù lỗi app gặp trước khi đăng nhập (máy chủ chỉ nhận lỗi của người đã đăng nhập).
      ErrorTrackerService.instance.flushPending().ignore();
      try {
        ref?.read(routeApiServiceProvider).getMyRoutes(forceRefresh: true);
      } catch (_) {}
      // Đăng ký FCM device token cho tài khoản (§3.1 API-THONG-BAO-DAY-MOBILE-2026-10-19)
      try {
        ref?.read(fcmPushServiceProvider).setCurrentUserId(user.id.toString());
        ref?.read(fcmPushServiceProvider).registerDeviceToken();
      } catch (_) {}
      return true;
    } catch (e) {
      String msg;
      String? errCode;
      if (e is AppException) {
        msg = e.message;
        errCode = e.displayErrorCode;
      } else {
        msg = e.toString()
            .replaceAll('AppException: ', '')
            .replaceAll('ServerException: ', '')
            .replaceAll('DmsAppForbiddenException: ', '');
      }
      state = state.copyWith(
        status: AuthStatus.error,
        errorMessage: msg,
        errorCode: errCode,
      );
      return false;
    }
  }

  /// [requireCleared] (đăng xuất chủ động từ màn Hồ sơ, người dùng đã được cảnh báo mục lỗi sẽ mất): còn lượt viếng
  /// thăm chưa đóng hoặc mục chờ gửi (vừa phát sinh sau lúc màn hình kiểm) thì KHÔNG đăng xuất, trả false; không thì
  /// xoá hàng đợi + điểm bán + ảnh offline TRƯỚC rồi mới đăng xuất.
  /// Đăng xuất cưỡng bức (bị thu quyền app) KHÔNG đụng hàng đợi — không ai được hỏi, không xoá mất dữ liệu.
  /// [clearDrafts]: xoá nháp theo tài khoản dù không [requireCleared] — người dùng TỰ chọn rời đi (từ chối ở màn đồng ý quyền
  /// riêng tư): không để thông tin điểm bán + ảnh nháp nằm lại máy (review 1135353).
  Future<bool> logout({bool requireCleared = false, bool clearDrafts = false}) {
    // Một lượt đăng xuất một lúc (tự chọn / cưỡng bức / checkAuth): lượt sau CHỜ lượt đang chạy rồi mới chạy phần của
    // mình (yêu cầu dọn dữ liệu khác nhau — dùng chung kết quả là sai). Gắn [_logoutRun] NGAY (không qua await) để hai lời
    // gọi sát nhau không cùng thấy "rảnh" (#24698 vòng 3).
    final prev = _logoutRun;
    final run = () async {
      if (prev != null) {
        try {
          await prev;
        } catch (_) {}
        // Lượt trước đã đưa ra khỏi phiên ⇒ xong; chạy lại chỉ gọi máy chủ lần nữa và đè trạng thái/câu báo của lượt đó.
        // Trừ lượt đòi XOÁ dữ liệu (tự đăng xuất) — lượt trước (cưỡng bức) không xoá, báo "xong" là sai.
        if (state.status != AuthStatus.authenticated && !requireCleared) return true;
      }
      return _logout(requireCleared: requireCleared, clearDrafts: clearDrafts);
    }();
    _logoutRun = run;
    return run.whenComplete(() {
      if (identical(_logoutRun, run)) _logoutRun = null;
    });
  }

  Future<bool> _logout({required bool requireCleared, bool clearDrafts = false}) async {
    // Lỗi DB thì ném lên cho màn hình báo — đừng nuốt thành "còn mục chờ gửi" (người dùng đồng bộ lại mãi vô ích).
    // Hàng đợi của người này đã được kiểm trống (clearUserData) ⇒ mới được xoá bộ đệm lượt của họ (#24728).
    var queueCleared = false;
    if (requireCleared) {
      final db = ref?.read(appDatabaseProvider);
      if (db == null) return false;
      if (await findOpenVisit(ref!.read) != null) return false;
      // Chưa có chủ hàng đợi (không đặt được lúc đăng nhập) ⇒ không có dòng nào "của mình" để dọn — đừng chặn đăng xuất.
      if (db.ownerUserId != null) {
        if (!await db.clearUserData()) return false;
        queueCleared = true;
      }
      // TỰ đăng xuất (máy có thể trao người khác): toạ độ chưa gửi của chính mình không nằm lại trên máy (dữ liệu vị trí —
      // Luật 91/2025). Đăng xuất cưỡng bức giữ lại: đúng người đăng nhập lại là gửi tiếp.
      await EmployeeTrackingLocalStorage().clearQueue();
    }

    // Nhả máy push (POST /notification/device-token/release) trước khi xóa access token (§3.2)
    try {
      ref?.read(fcmPushServiceProvider).setCurrentUserId(null);
      await ref?.read(fcmPushServiceProvider).unregisterDeviceToken();
    } catch (_) {}

    // Bỏ chủ hàng đợi TRƯỚC khi xoá token: lô đồng bộ đang chạy dừng ở mục KẾ TIẾP (SyncService so chủ từng mục) thay
    // vì gửi tiếp không token (mục đang gửi dở thì không chặn được). Xoá token lỗi ⇒ vẫn đăng nhập ⇒ trả lại chủ.
    final owner = ref?.read(appDatabaseProvider).ownerUserId;
    await _setQueueOwner(null);
    try {
      // Nháp phiếu thu thập / Thêm mới điểm bán theo tài khoản: chỉ TỰ đăng xuất ([requireCleared]) mới xoá — đăng xuất
      // cưỡng bức (hết phiên, bị thu quyền) giữ như giữ hàng đợi, đúng người đăng nhập lại là điền tiếp (rà soát 24/11/2026).
      await logoutUseCase(keepAccountDrafts: !requireCleared && !clearDrafts);
    } catch (_) {
      await _setQueueOwner(owner?.toString());
      rethrow;
    }
    // TỰ đăng xuất: lịch sử lượt viếng thăm (có toạ độ check-out) của chính người này không nằm lại máy (#24728). Chỉ khi đã
    // kiểm không còn lượt đang mở và hàng đợi trống ở trên ⇒ không mất gì chưa gửi (chưa có chủ hàng đợi thì không kiểm được ⇒
    // giữ). Làm SAU khi đăng xuất chắc chắn xong —
    // đăng xuất hỏng thì người dùng vẫn ở trong phiên, mốc chủ bộ đệm phải còn nguyên.
    if (queueCleared) {
      try {
        await VisitLocalStore.clearCurrentOwner();
      } catch (e) {
        debugPrint('[AuthViewModel] Không dọn được bộ đệm lượt viếng thăm: $e');
      }
    }

    ref?.read(syncServiceProvider).clearRecentDeadErrors();
    AttendancePunchReminder.reset();
    // Dừng theo dõi vị trí nền của người vừa đăng xuất (provider không tự huỷ ⇒ timer + stream GPS chạy tiếp, thu vị trí sau
    // khi đã đăng xuất — rà soát 24/11/2026). Huỷ ⇒ dispose dừng timer / stream.
    ref?.invalidate(employeeTrackingProvider);

    state = state.copyWith(
      status: AuthStatus.unauthenticated,
      user: null,
    );
    return true;
  }

  /// Đăng xuất CƯỠNG BỨC khi lô đồng bộ thấy phiên đã chết (401 sau khi làm mới thất bại / bị thu quyền app) — GIỮ
  /// nguyên hàng đợi (không `requireCleared`): đúng người đăng nhập lại là gửi tiếp. Đưa về màn đăng nhập kèm câu báo.
  /// [forbiddenMessage] = câu "bị thu quyền app" (null ⇒ phiên hết hạn). Nhiều nơi báo cùng lúc dùng chung một lượt — câu
  /// thu quyền tới sau vẫn được dùng (không để câu "hết phiên" của lời báo đầu che mất).
  Future<void> forceLogoutSessionRejected([String? forbiddenMessage]) {
    _forbiddenMessage ??= forbiddenMessage;
    // Một lượt cưỡng bức một lúc: hook của interceptor + lô đồng bộ cùng báo một sự kiện; lời gọi đăng xuất lên máy chủ
    // nhận 401 cũng gọi hook lần nữa — tất cả dùng chung lượt đang chạy.
    return _forceRun ??= _forceLogout().whenComplete(() {
      _forceRun = null;
      _forbiddenMessage = null;
    });
  }

  Future<void>? _forceRun;
  String? _forbiddenMessage;

  Future<void> _forceLogout() async {
    // Đang có lượt đăng xuất (vd người dùng tự đăng xuất) ⇒ chờ nó; xong mà đã ra khỏi phiên thì thôi — không chồng câu
    // "hết phiên" lên lượt tự đăng xuất.
    final running = _logoutRun;
    if (running != null) {
      try {
        await running;
      } catch (_) {}
    }
    if (state.status != AuthStatus.authenticated) return;
    try {
      await logout();
    } catch (e) {
      // Gọi từ hook (không ai chờ) — lỗi không được thành lỗi không bắt; đăng xuất không xong thì giữ nguyên trạng thái.
      debugPrint('[AuthViewModel] Đăng xuất cưỡng bức lỗi: $e');
      return;
    }
    state = state.copyWith(
      status: AuthStatus.error,
      errorMessage:
          _forbiddenMessage ?? 'Phiên đăng nhập đã hết hạn. Đăng nhập lại để gửi tiếp dữ liệu đang chờ đồng bộ.',
      errorCode: _forbiddenMessage != null ? 'DMS_APP_FORBIDDEN (403)' : null,
    );
    // Router không tự chuyển theo trạng thái đăng nhập (chỉ màn Hồ sơ / Splash tự `go('/login')`) ⇒ tự đưa về màn đăng
    // nhập — màn đó hiện câu báo ở trên.
    final ctx = rootNavigatorKey.currentContext;
    if (ctx != null && ctx.mounted) GoRouter.of(ctx).go('/login');
  }

  /// ViewModel giữ state suốt vòng đời app mang dữ liệu của người đăng nhập trước — lời chào, chấm công, hồ sơ,
  /// công tác, báo cáo, check-in, khai báo vị trí, điểm bán + nhãn đã đọc điểm bán bị từ chối. Bỏ hết khi có người đăng nhập; gọi SAU khi state
  /// đã authenticated để bản dựng lại tải bằng token mới.
  /// Chủ hàng đợi đồng bộ = người đang đăng nhập (#24400): mục người khác để lại không bị gửi dưới tên người này.
  /// Đặt TRƯỚC khi state thành authenticated — lượt đồng bộ đầu tiên với token mới đã lọc đúng chủ.
  Future<void> _setQueueOwner(String? userId) async {
    final r = ref;
    if (r == null) return;
    try {
      await r.read(appDatabaseProvider).setOwner(userId == null ? null : int.tryParse(userId));
    } catch (e) {
      debugPrint('[AuthViewModel] Không đặt được chủ hàng đợi: $e');
    }
    // Có người đăng nhập ⇒ dọn lịch sử lưu trong máy quá 60 ngày (một lần mỗi lần mở app). CHỜ xong — chạy trước khi
    // state thành authenticated tức trước lần tải dữ liệu đầu, không bị repository ghi đè; chỉ là xử lý JSON, nhanh.
    if (userId != null) {
      final id = int.tryParse(userId);
      if (id != null) {
        try {
          await VisitRepositoryImpl.switchLocalOwner(id);
        } catch (e) {
          debugPrint('[AuthViewModel] Không đổi được chủ bộ đệm lượt viếng thăm: $e');
        }
      }
      try {
        await LocalHistoryRetention.runOnce();
      } catch (e) {
        debugPrint('[AuthViewModel] Lỗi dọn lịch sử trong máy: $e');
      }
      // Ảnh tạm quá hạn (tệp trên đĩa, có thể nhiều) — chạy nền.
      unawaited(LocalHistoryRetention.sweepPhotoFiles(r.read(appDatabaseProvider)).catchError((Object e) {
        debugPrint('[AuthViewModel] Lỗi dọn ảnh tạm: $e');
        return 0;
      }));
    }
    // Stream hàng đợi lọc theo chủ lúc đăng ký — dựng lại mỗi lần đổi chủ (đăng nhập, khôi phục phiên, đăng xuất).
    r.invalidate(pendingSyncCountProvider);
    r.invalidate(deadSyncCountProvider);
    r.invalidate(formSubmissionEntriesProvider);
    r.invalidate(allPendingQueueEntriesProvider);
    r.invalidate(deadQueueEntriesProvider);
  }

  /// Lần đổi mật khẩu không nhận được phản hồi: /dms/app-access trả "được cấp" ⇒ máy chủ đã thôi buộc đổi (endpoint này bị
  /// chặn 403 khi còn buộc đổi) ⇒ lần đổi đã thành công.
  Future<bool> _passwordChangeLanded() async {
    try {
      if (!await checkAppAccessUseCase()) return false;
    } catch (_) {
      return false;
    }
    await PasswordChangeService.persistFlag(false);
    return true;
  }

  /// Sau khi đổi mật khẩu bắt buộc: nạp lại dữ liệu các màn (đều bị 403 lúc còn buộc đổi). KHÔNG đụng màn check-in, theo
  /// dõi vị trí (đang chạy với đúng người này); Tuyến đang mở thì nạp lại tại chỗ, không huỷ (giữ lượt đang mở).
  void _reloadAfterPasswordChange() {
    final r = ref;
    if (r == null) return;
    r.invalidate(homeViewModelProvider);
    r.invalidate(profileViewModelProvider);
    r.invalidate(personalInfoViewModelProvider);
    r.invalidate(travelViewModelProvider);
    r.invalidate(visitReportViewModelProvider);
    r.invalidate(positionDeclarationViewModelProvider);
    r.invalidate(attendanceViewModelProvider);
    r.invalidate(customerViewModelProvider);
    // Trang chủ giữ sống danh sách biểu mẫu (lối tắt #27819) — lượt tải trước khi đổi mật khẩu đã bị 403.
    r.invalidate(formsViewModelProvider);
    if (r.exists(routeViewModelProvider)) {
      unawaited(r.read(routeViewModelProvider.notifier).loadRouteDetail(isRefresh: true, silent: true));
    }
  }

  void _resetPerUserState() {
    final r = ref;
    if (r == null) return;
    r.invalidate(homeViewModelProvider);
    r.invalidate(profileViewModelProvider);
    r.invalidate(personalInfoViewModelProvider);
    r.invalidate(travelViewModelProvider);
    r.invalidate(visitReportViewModelProvider);
    r.invalidate(checkInViewModelProvider);
    // Lượt đang mở / danh sách lượt hôm nay của người trước (#24698 vòng 8).
    r.invalidate(routeViewModelProvider);
    r.invalidate(positionDeclarationViewModelProvider);
    // Lịch sử / giờ vào hôm nay của người đăng nhập trước.
    r.invalidate(attendanceViewModelProvider);
    // autoDispose nhưng bị unreadRejectedCountProvider (không autoDispose) giữ sống mãi.
    r.invalidate(customerViewModelProvider);
    r.invalidate(rejectedReadStatusProvider);
    // Theo dõi vị trí của phiên trước (nếu còn sống) — người mới khởi động lại sau khi qua cổng đồng ý.
    r.invalidate(employeeTrackingProvider);
    // Tab «Sản phẩm» (#26951): bộ lọc / kiểu xem / danh sách / giá trị lọc của người trước.
    r.invalidate(productFilterProvider);
    r.invalidate(productListProvider);
    r.invalidate(productGridModeProvider);
    r.invalidate(productFilterOptionsProvider);
  }
}
