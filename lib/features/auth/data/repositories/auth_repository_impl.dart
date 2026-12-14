import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/errors/app_exceptions.dart';
import '../../../../core/utils/account_key.dart';
import '../../domain/entities/user_entity.dart';
import '../../domain/repositories/auth_repository.dart';
import '../models/user_model.dart';
import '../services/auth_api_service.dart';
import '../../../../core/utils/rich_image_cache.dart';
import '../../../forms/data/services/form_draft_store.dart';
import '../../../product/data/product_share_files.dart';

class AuthRepositoryImpl implements AuthRepository {
  final AuthApiService _apiService;

  AuthRepositoryImpl(this._apiService);

  @override
  Future<UserEntity> login({
    required String username,
    required String password,
    required bool rememberMe,
  }) async {
    final response = await _apiService.login(
      username: username,
      password: password,
    );

    if (response['success'] == true && response['data'] != null) {
      final data = response['data'] as Map<String, dynamic>;
      final userMap = data['user'] as Map<String, dynamic>? ?? {};
      final permissions = (data['permissions'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          [];

      final userModel = UserModel.fromJson(userMap, permissions: permissions);
      final accessToken = data['access_token'] as String?;
      final refreshToken = data['refresh_token'] as String?;

      final prefs = await SharedPreferences.getInstance();
      if (accessToken != null) {
        await prefs.setString(AppConstants.keyAccessToken, accessToken);
        await prefs.setString(AppConstants.keyAuthToken, accessToken);
      }
      if (refreshToken != null) {
        await prefs.setString(AppConstants.keyRefreshToken, refreshToken);
      }
      await prefs.setString(
          AppConstants.keyUserData, jsonEncode(userModel.toJson()));
      await prefs.setBool(AppConstants.keyRememberLogin, rememberMe);

      if (rememberMe) {
        await prefs.setString(AppConstants.keySavedUsername, username);
      } else {
        await prefs.remove(AppConstants.keySavedUsername);
      }

      return userModel.toEntity();
    } else {
      throw ServerException(
          response['message']?.toString() ?? 'Đăng nhập không thành công');
    }
  }

  @override
  Future<UserEntity?> checkAuthStatus() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(AppConstants.keyAccessToken) ??
        prefs.getString(AppConstants.keyAuthToken);
    final userJson = prefs.getString(AppConstants.keyUserData);

    if (token != null && userJson != null) {
      try {
        final map = jsonDecode(userJson) as Map<String, dynamic>;
        return UserModel.fromJson(map).toEntity();
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  @override
  Future<String?> refreshToken() async {
    final prefs = await SharedPreferences.getInstance();
    final currentRefreshToken = prefs.getString(AppConstants.keyRefreshToken);
    if (currentRefreshToken == null || currentRefreshToken.isEmpty) {
      return null;
    }

    try {
      final response = await _apiService.refreshToken(
        refreshToken: currentRefreshToken,
      );

      if (response['success'] == true && response['data'] != null) {
        final data = response['data'] as Map<String, dynamic>;
        final newAccessToken = data['access_token'] as String?;
        final newRefreshToken = data['refresh_token'] as String?;

        if (newAccessToken != null) {
          await prefs.setString(AppConstants.keyAccessToken, newAccessToken);
          await prefs.setString(AppConstants.keyAuthToken, newAccessToken);
        }
        if (newRefreshToken != null) {
          await prefs.setString(AppConstants.keyRefreshToken, newRefreshToken);
        }
        return newAccessToken;
      }
    } catch (_) {
      // Refresh token failed or expired
    }
    return null;
  }

  @override
  Future<void> logout({bool keepAccountDrafts = false}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(AppConstants.keyAccessToken);
    await prefs.remove(AppConstants.keyAuthToken);
    await prefs.remove(AppConstants.keyRefreshToken);
    await prefs.remove(AppConstants.keyUserData);

    // Nháp phiếu thu thập theo tài khoản: xoá cả ảnh nháp TRƯỚC khi khoá ngăn bị xoá theo tiền tố dưới (mất khoá là mất dấu tệp).
    // Đăng xuất CƯỠNG BỨC (hết phiên / bị thu quyền — người dùng không chọn rời máy) GIỮ nháp: ngăn nháp khoá theo tài khoản
    // nên người khác đăng nhập không đọc được, đúng người đăng nhập lại là điền tiếp; xoá thì mất phiếu đang điền dở chỉ vì
    // token hết hạn (rà soát 24/11/2026). Chỉ TỰ đăng xuất mới xoá.
    if (!keepAccountDrafts) await FormDraftStore.clearAccountDrafts();

    // Xoá cache cấu hình + lịch sử chấm công để tránh dùng nhầm giữa các tài khoản (§3.2 & §5)
    // Cùng lý do: biểu mẫu điểm bán / thị trường mang giá trị "tự điền theo phòng ban" tính riêng cho người này
    // (cả khoá cũ dùng chung lẫn khoá theo tài khoản).
    final keys = prefs
        .getKeys()
        .where((k) =>
            k.startsWith('dms_attendance_config_cache') ||
            k.startsWith(attendanceHistoryCachePrefix) ||
            k.startsWith(declarationsListPrefix) ||
            k.startsWith('cached_customer_form_schema') ||
            k.startsWith('cached_customer_meta') ||
            k.startsWith('dms_route_customers_cache') ||
            (k.startsWith('dms_market_forms_') && !(keepAccountDrafts && _isAccountDraftSlot(k))) ||
            // Bản sao thông báo đẩy + danh sách đã đọc, bộ đệm "Quãng đường của tôi": khoá chung mọi tài khoản ⇒ người sau
            // thấy thông báo / số km của người trước (rà soát 24/11/2026).
            k.startsWith('local_notifications_') ||
            k.startsWith('dms_travel_') ||
            // Bộ lọc / kiểu xem tab «Sản phẩm» của người trước (#26951).
            k.startsWith('dms_product_catalog_'))
        .toList();
    for (final k in keys) {
      await prefs.remove(k);
    }
    // Ảnh của ô "Tài liệu hướng dẫn" (rich-image) tải về khi điền phiếu — máy dùng chung không giữ lại cho người sau.
    await RichImageCache.clear();
    // Ảnh tải về để chia sẻ ở tab «Sản phẩm» (#26951).
    await ProductShareFiles.clearAll();
  }

  /// Ngăn nháp theo tài khoản của [FormDraftStore] — cùng tiền tố `dms_market_forms_` với bộ đệm biểu mẫu nên phải tách ra
  /// khi đăng xuất cưỡng bức giữ nháp.
  static bool _isAccountDraftSlot(String k) =>
      k.startsWith(FormDraftStore.collectSlot('')) || k.startsWith(FormDraftStore.customerSlot(''));

  @override
  Future<String?> getSavedUsername() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(AppConstants.keySavedUsername);
  }

  @override
  Future<bool> checkAppAccess() async {
    return await _apiService.checkAppAccess();
  }

  @override
  Future<List<String>?> refreshPermissions(String userId) async {
    try {
      final res = await _apiService.me();
      final data = res['data'];
      final raw = res['success'] == true && data is Map ? data['permissions'] : null;
      if (raw is! List) return null;
      // /auth/me trả hồ sơ của token đang gắn — khác [userId] (token của tài khoản khác còn sót) thì KHÔNG nhận.
      final meUser = data is Map ? data['user'] : null;
      if (meUser is Map && meUser['id'] != null && meUser['id'].toString() != userId) return null;
      final permissions = raw.map((e) => e.toString()).toList();
      final prefs = await SharedPreferences.getInstance();
      final userJson = prefs.getString(AppConstants.keyUserData);
      if (userJson == null) return null;
      final map = jsonDecode(userJson);
      // Hồ sơ đã lưu phải đúng tài khoản [userId] (đăng xuất / đổi tài khoản trong lúc chờ ⇒ bỏ, không ghi nhầm người).
      if (map is! Map<String, dynamic> || map['id']?.toString() != userId) return null;
      map['permissions'] = permissions;
      await prefs.setString(AppConstants.keyUserData, jsonEncode(map));
      return permissions;
    } catch (_) {
      return null;
    }
  }
}
